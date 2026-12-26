#!/usr/bin/env python3
"""生成 Toolbox 升级包（.toolboxupdate.zip）。

用法示例：
  python3 tools/make_update_package.py \
    --version 4.2.0-beta.01 --name "Toolbox 4.2.0 Beta 1" --notes "测试版更新" \
    --payload /path/to/payload \
    --plugin /path/to/new.toolboxplugin.zip \
    --migration '{"target":"defaults","op":"set","key":"update.demo","value":"4.2.0-beta.01"}' \
    --out ~/Desktop/Toolbox-4.2.0-beta.01.toolboxupdate.zip

版本号支持正式版 x.y.z 与测试版 x.y.z-beta.xx（xx 为 01–99 两位数字）。

payload 目录内的相对路径必须位于 Contents/ 下，例如：
  payload/Contents/Resources/foo.txt
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import sys
import tempfile
import zipfile
from datetime import datetime, timezone
from pathlib import Path

# 只接受 ASCII 数字的 x.y.z 或 x.y.z-beta.xx（Python 的 str.isdigit() 会接受全角数字 / 上标，Swift SemVer 解析不了）。
VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+(-beta\.(0[1-9]|[1-9][0-9]))?$")
# 与 UpdatePackage.validate 中 removePlugins 的规则保持一致。
PLUGIN_ID_RE = re.compile(r"^[a-z0-9]+(\.[a-z0-9_-]+)+$")


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def validate_version(raw: str, label: str) -> str:
    if not VERSION_RE.fullmatch(raw):
        print(f"{label} 必须是 ASCII 的 x.y.z 或 x.y.z-beta.xx（Beta 序号 01–99）：{raw!r}", file=sys.stderr)
        raise SystemExit(2)
    return raw


def is_ignored_payload_entry(path: Path) -> bool:
    """忽略 Finder / 归档工具产生的元数据（不把 __MACOSX 当 payload 文件）。"""
    if path.name == ".DS_Store":
        return True
    if "__MACOSX" in path.parts:
        return True
    return False


def main() -> int:
    parser = argparse.ArgumentParser(description="生成 Toolbox 升级包")
    parser.add_argument("--version", required=True, help="x.y.z 或 x.y.z-beta.xx，必须大于当前版本")
    parser.add_argument("--name", required=True)
    parser.add_argument("--notes", default="")
    parser.add_argument("--payload", action="append", default=[], help="payload 目录（可重复），内容路径需以 Contents/ 开头")
    parser.add_argument("--plugin", action="append", default=[], help="要安装/更新的插件 zip（可重复）")
    parser.add_argument("--remove-plugin", action="append", default=[], help="要移除的插件 id（可重复）")
    parser.add_argument("--migration", action="append", default=[], help="数据迁移 JSON（可重复）")
    parser.add_argument("--migrations-file", help="包含迁移数组的 JSON 文件")
    parser.add_argument("--min-version", default=None)
    parser.add_argument(
        "--build",
        type=int,
        default=None,
        help="历史元数据（可选，正整数）；写入 update.json，但不决定 CFBundleVersion（构建号统一取 VERSION 的点分版本）",
    )
    parser.add_argument("--out", required=True)
    args = parser.parse_args()

    validate_version(args.version, "version")
    if args.min_version is not None:
        validate_version(args.min_version, "min-version")
    if args.build is not None and args.build <= 0:
        print(f"build 必须为正整数：{args.build}", file=sys.stderr)
        return 2
    for plugin_id in args.remove_plugin:
        if not PLUGIN_ID_RE.fullmatch(plugin_id):
            print(f"remove-plugin id 无效：{plugin_id}", file=sys.stderr)
            return 2

    migrations = []
    for raw in args.migration:
        migrations.append(json.loads(raw))
    if args.migrations_file:
        loaded = json.loads(Path(args.migrations_file).read_text(encoding="utf-8"))
        if not isinstance(loaded, list):
            print("migrations-file 必须是 JSON 数组", file=sys.stderr)
            return 2
        migrations.extend(loaded)

    with tempfile.TemporaryDirectory(prefix="toolbox-update-build-") as tmp:
        root = Path(tmp) / "update"
        root.mkdir(parents=True)
        files = []
        seen_targets: dict[str, str] = {}

        for payload_arg in args.payload:
            payload = Path(payload_arg).expanduser().resolve()
            if not payload.is_dir():
                print(f"payload 不是目录：{payload}", file=sys.stderr)
                return 2
            for source in sorted(payload.rglob("*")):
                # 符号链接会跟随到目录外（例如把私钥复制进升级包）；直接拒绝。
                if source.is_symlink():
                    print(f"payload 不允许符号链接：{source}", file=sys.stderr)
                    return 2
                if is_ignored_payload_entry(source):
                    continue
                if not source.is_file():
                    continue
                try:
                    resolved = source.resolve()
                except OSError as error:
                    print(f"payload 路径无法解析：{source}（{error}）", file=sys.stderr)
                    return 2
                if not resolved.is_relative_to(payload):
                    print(f"payload 路径越界：{source}", file=sys.stderr)
                    return 2
                relative = source.relative_to(payload).as_posix()
                if not relative.startswith("Contents/"):
                    print(f"payload 路径必须位于 Contents/ 下：{relative}", file=sys.stderr)
                    return 2
                # 多个 --payload 出现同一 target 时明确报错，不再静默覆盖并生成重复条目（UpdatePackage 会拒绝这种包）。
                if relative in seen_targets:
                    print(
                        f"重复的 payload 目标：{relative}（已由 {seen_targets[relative]} 提供，"
                        f"又出现在 {payload}）",
                        file=sys.stderr,
                    )
                    return 2
                seen_targets[relative] = str(payload)
                destination = root / "payload" / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, destination)
                executable = "/Contents/MacOS/" in f"/{relative}" or relative.endswith(".dylib")
                files.append({
                    "source": f"payload/{relative}",
                    "target": relative,
                    "sha256": sha256(destination),
                    **({"executable": True} if executable else {}),
                })

        plugins = []
        for index, plugin_arg in enumerate(args.plugin):
            plugin = Path(plugin_arg).expanduser().resolve()
            if not plugin.is_file():
                print(f"插件包不存在：{plugin}", file=sys.stderr)
                return 2
            destination = root / "plugins" / f"{index}-{plugin.name}"
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(plugin, destination)
            plugins.append({"source": f"plugins/{destination.name}", "sha256": sha256(destination)})

        manifest = {
            "format": "toolbox-update",
            "formatVersion": 1,
            "version": args.version,
            "name": args.name,
            "notes": args.notes,
            "createdAt": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "files": files,
        }
        if args.build is not None:
            manifest["build"] = args.build
        if args.min_version:
            manifest["minVersion"] = args.min_version
        if plugins:
            manifest["plugins"] = plugins
        if args.remove_plugin:
            manifest["removePlugins"] = args.remove_plugin
        if migrations:
            manifest["migrations"] = migrations

        manifest_path = root / "update.json"
        manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

        out = Path(args.out).expanduser().resolve()
        out.parent.mkdir(parents=True, exist_ok=True)
        # 先写到同目录临时文件，成功后再 os.replace 原子覆盖；写失败不会破坏已存在的旧包。
        fd, temp_name = tempfile.mkstemp(dir=str(out.parent), prefix=f".{out.name}.", suffix=".tmp")
        os.close(fd)
        temp_out = Path(temp_name)
        try:
            with zipfile.ZipFile(temp_out, "w", zipfile.ZIP_DEFLATED) as z:
                for path in sorted(root.rglob("*")):
                    if path.is_file() and not path.is_symlink():
                        z.write(path, path.relative_to(root).as_posix())
            os.replace(temp_out, out)
        except BaseException:
            try:
                temp_out.unlink()
            except OSError:
                pass
            raise
        print(f"written {out} ({out.stat().st_size} bytes)")
        print(f"version={args.version} files={len(files)} plugins={len(plugins)} migrations={len(migrations)}")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())

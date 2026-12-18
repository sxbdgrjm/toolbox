#!/usr/bin/env python3
"""生成 Toolbox 升级包（.toolboxupdate.zip）。

用法示例：
  python3 tools/make_update_package.py \
    --version 4.0.1 --name "Toolbox 4.0.1" --notes "修复与更新" \
    --payload /path/to/payload \
    --plugin /path/to/new.toolboxplugin.zip \
    --migration '{"target":"defaults","op":"set","key":"update.demo","value":"4.0.1"}' \
    --out ~/Desktop/Toolbox-4.0.1.toolboxupdate.zip

payload 目录内的相对路径必须位于 Contents/ 下，例如：
  payload/Contents/Resources/foo.txt
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import sys
import tempfile
import zipfile
from datetime import datetime, timezone
from pathlib import Path


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description="生成 Toolbox 升级包")
    parser.add_argument("--version", required=True, help="x.y.z，必须大于当前版本")
    parser.add_argument("--name", required=True)
    parser.add_argument("--notes", default="")
    parser.add_argument("--payload", action="append", default=[], help="payload 目录（可重复），内容路径需以 Contents/ 开头")
    parser.add_argument("--plugin", action="append", default=[], help="要安装/更新的插件 zip（可重复）")
    parser.add_argument("--remove-plugin", action="append", default=[], help="要移除的插件 id（可重复）")
    parser.add_argument("--migration", action="append", default=[], help="数据迁移 JSON（可重复）")
    parser.add_argument("--migrations-file", help="包含迁移数组的 JSON 文件")
    parser.add_argument("--min-version", default=None)
    parser.add_argument("--build", type=int, default=None)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()

    parts = args.version.split(".")
    if len(parts) != 3 or not all(p.isdigit() for p in parts):
        print("version 必须是 x.y.z", file=sys.stderr)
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

        for payload_arg in args.payload:
            payload = Path(payload_arg).expanduser().resolve()
            if not payload.is_dir():
                print(f"payload 不是目录：{payload}", file=sys.stderr)
                return 2
            for source in sorted(payload.rglob("*")):
                if not source.is_file() or source.name == ".DS_Store":
                    continue
                relative = source.relative_to(payload).as_posix()
                if not relative.startswith("Contents/"):
                    print(f"payload 路径必须位于 Contents/ 下：{relative}", file=sys.stderr)
                    return 2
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
        if out.exists():
            out.unlink()
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
            for path in sorted(root.rglob("*")):
                if path.is_file():
                    z.write(path, path.relative_to(root).as_posix())
        print(f"written {out} ({out.stat().st_size} bytes)")
        print(f"version={args.version} files={len(files)} plugins={len(plugins)} migrations={len(migrations)}")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())

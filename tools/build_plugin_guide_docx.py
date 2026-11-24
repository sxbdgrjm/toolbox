from docx import Document
from docx.shared import Pt, Inches, RGBColor, Mm
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_LINE_SPACING
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.section import WD_SECTION
from docx.oxml.ns import qn
from docx.oxml import OxmlElement
import os
import sys

ROOT = "/path/to/toolbox"
OUT = os.path.join(ROOT, "docs/PLUGIN-AUTHORING-GUIDE.docx")
DESK = os.path.expanduser("~/Desktop/工具箱插件作者指南.docx")

CJK = "PingFang SC"
LATIN = "Helvetica Neue"
MONO = "Menlo"
ACCENT = RGBColor(0xD9, 0x77, 0x06)   # amber-600
INK = RGBColor(0x1F, 0x29, 0x37)
MUTED = RGBColor(0x6B, 0x72, 0x80)
CODE_BG = "F5F5F7"
HEAD_BG = "FFF4E5"


def set_run(run, size=10.5, bold=False, color=None, mono=False, name=None):
    run.font.name = name or (MONO if mono else LATIN)
    run.font.size = Pt(size)
    run.font.bold = bold
    if color is not None:
        run.font.color.rgb = color
    rPr = run._element.get_or_add_rPr()
    rFonts = rPr.find(qn("w:rFonts"))
    if rFonts is None:
        rFonts = OxmlElement("w:rFonts")
        rPr.append(rFonts)
    rFonts.set(qn("w:eastAsia"), CJK)
    if mono:
        rFonts.set(qn("w:ascii"), MONO)
        rFonts.set(qn("w:hAnsi"), MONO)


def body(doc, text, size=10.5, color=None, space_after=6, bold=False):
    p = doc.add_paragraph()
    p.paragraph_format.space_after = Pt(space_after)
    p.paragraph_format.line_spacing = 1.45
    set_run(p.add_run(text), size=size, color=color, bold=bold)
    return p


def bullet(doc, text, size=10.5):
    p = doc.add_paragraph(style="List Bullet")
    p.paragraph_format.space_after = Pt(3)
    set_run(p.add_run(text), size=size)
    return p


def heading(doc, text, level=1):
    p = doc.add_paragraph(style=f"Heading {level}")
    set_run(
        p.add_run(text),
        size=16 if level == 1 else 12.5,
        bold=True,
        color=INK if level == 1 else ACCENT,
    )
    p.paragraph_format.space_before = Pt(14 if level == 1 else 10)
    p.paragraph_format.space_after = Pt(6)
    return p


def shade(paragraph, fill):
    pPr = paragraph._p.get_or_add_pPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), fill)
    pPr.append(shd)


def code_block(doc, text):
    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(4)
    p.paragraph_format.space_after = Pt(8)
    p.paragraph_format.left_indent = Inches(0.08)
    p.paragraph_format.right_indent = Inches(0.08)
    p.paragraph_format.line_spacing = 1.15
    shade(p, CODE_BG)
    lines = text.strip("\n").split("\n")
    for index, line in enumerate(lines):
        run = p.add_run(line if line else " ")
        set_run(run, size=8.6, mono=True, color=RGBColor(0x37, 0x41, 0x51))
        if index != len(lines) - 1:
            run.add_break()
    return p


def set_cell_bg(cell, fill):
    tcPr = cell._tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), fill)
    tcPr.append(shd)


def table(doc, headers, rows, widths=None):
    t = doc.add_table(rows=1, cols=len(headers))
    t.alignment = WD_TABLE_ALIGNMENT.CENTER
    t.style = "Table Grid"
    hdr = t.rows[0].cells
    for i, h in enumerate(headers):
        set_cell_bg(hdr[i], HEAD_BG)
        para = hdr[i].paragraphs[0]
        para.paragraph_format.space_after = Pt(2)
        set_run(para.add_run(h), size=9.5, bold=True, color=INK)
    for row in rows:
        cells = t.add_row().cells
        for i, value in enumerate(row):
            para = cells[i].paragraphs[0]
            para.paragraph_format.space_after = Pt(2)
            set_run(para.add_run(str(value)), size=9.5, color=RGBColor(0x37, 0x41, 0x51))
    if widths:
        for row in t.rows:
            for i, w in enumerate(widths):
                row.cells[i].width = Inches(w)
    doc.add_paragraph().paragraph_format.space_after = Pt(2)
    return t


def image(doc, path, width=6.0, caption=None):
    if not os.path.exists(path):
        return
    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.paragraph_format.space_before = Pt(6)
    p.paragraph_format.space_after = Pt(4)
    p.add_run().add_picture(path, width=Inches(width))
    if caption:
        c = doc.add_paragraph()
        c.alignment = WD_ALIGN_PARAGRAPH.CENTER
        c.paragraph_format.space_after = Pt(10)
        set_run(c.add_run(caption), size=9, color=MUTED)


def page_field(paragraph):
    run = paragraph.add_run()
    fld_begin = OxmlElement("w:fldChar")
    fld_begin.set(qn("w:fldCharType"), "begin")
    instr = OxmlElement("w:instrText")
    instr.set(qn("xml:space"), "preserve")
    instr.text = "PAGE"
    fld_end = OxmlElement("w:fldChar")
    fld_end.set(qn("w:fldCharType"), "end")
    run._r.append(fld_begin)
    run._r.append(instr)
    run._r.append(fld_end)


doc = Document()

# 页面与默认样式
section = doc.sections[0]
section.page_width = Mm(210)
section.page_height = Mm(297)
section.top_margin = Mm(22)
section.bottom_margin = Mm(20)
section.left_margin = Mm(22)
section.right_margin = Mm(22)

normal = doc.styles["Normal"]
normal.font.name = LATIN
normal.font.size = Pt(10.5)
normal.element.rPr.rFonts.set(qn("w:eastAsia"), CJK)

# 页脚
footer = section.footer.paragraphs[0]
footer.alignment = WD_ALIGN_PARAGRAPH.CENTER
set_run(footer.add_run("工具箱插件作者指南 · 第 "), size=8.5, color=MUTED)
page_field(footer)
set_run(footer.add_run(" 页"), size=8.5, color=MUTED)

# 封面
cover = doc.add_paragraph()
cover.paragraph_format.space_before = Pt(40)
cover.paragraph_format.space_after = Pt(2)
set_run(cover.add_run("工具箱插件作者指南"), size=28, bold=True, color=INK)

sub = doc.add_paragraph()
sub.paragraph_format.space_after = Pt(2)
set_run(sub.add_run("写一个 .toolboxplugin，导入工具箱，分享给任何人"), size=13, color=ACCENT)

meta = doc.add_paragraph()
meta.paragraph_format.space_after = Pt(16)
set_run(meta.add_run("版本 1.0 · 2026-11-22 · 适用于工具箱 v0.4+"), size=9.5, color=MUTED)

rule = doc.add_paragraph()
rule.paragraph_format.space_after = Pt(12)
pPr = rule._p.get_or_add_pPr()
pBdr = OxmlElement("w:pBdr")
bottom = OxmlElement("w:bottom")
bottom.set(qn("w:val"), "single")
bottom.set(qn("w:sz"), "8")
bottom.set(qn("w:space"), "1")
bottom.set(qn("w:color"), "F59E0B")
pBdr.append(bottom)
pPr.append(pBdr)

body(
    doc,
    "这份指南写给做插件的人：不需要懂 Swift，不需要改工具箱源代码。你只需要写一个 JSON 文件，"
    "就能得到一张模块卡片；把它发给别人，对方导入即可使用。",
    size=11,
)

heading(doc, "0. 先看三句话")
body(doc, "你可能想问：我不会编程，也能写插件吗？能。", size=11)
bullet(doc, "插件就是一个普通文本文件，里面写几行“名称、按钮、按钮做什么”。")
bullet(doc, "最快的做法不是从空白写，而是复制一个现成插件，改几个字。")
bullet(doc, "分享就是把这一个文件发给对方，对方导入就能用。")

heading(doc, "1. 插件是什么")
bullet(doc, "一个后缀为 .toolboxplugin 的 JSON 文件，里面声明名称、图标、输入字段和按钮动作。")
bullet(doc, "工具箱负责渲染界面和执行动作，不会运行你写的任意代码。")
bullet(doc, "内置的文本模板、快速启动、计算器、计时器、闹钟、AI 是基础功能，不属于插件。")
bullet(doc, "插件可以联网、读写剪贴板、打开文件或执行命令，但必须在 permissions 里显式声明。")

heading(doc, "JSON 只要记住 5 条", 2)
bullet(doc, "只用英文双引号 \"，不能用中文引号“”。")
bullet(doc, "每一项后面用英文逗号 ,，但最后一项后面不要加逗号。")
bullet(doc, "大括号 { } 和中括号 [ ] 必须成对。")
bullet(doc, "冒号 : 左边是名字，右边是内容。")
bullet(doc, "JSON 里不能写注释，也不能有多余的文字。")
body(doc, "错误写法（中文引号 + 最后一项多逗号）：")
code_block(doc, """
{
  “name”: “我的插件”,
  “actions”: [ ],
}
""")
body(doc, "正确写法：")
code_block(doc, """
{
  "name": "我的插件",
  "actions": [ ]
}
""")
body(doc, "注意：上面只是语法示例，真正能用的插件还需要 id、version、permissions 等字段，请用第 2 步的完整模板。", size=9.5, color=MUTED)

image(doc, os.path.join(ROOT, "docs/assets/preview-plugin-home.png"), 5.6, "导入后，插件会作为一张卡片出现在首页")

heading(doc, "2. 五分钟写第一个插件")

heading(doc, "第 1 步：新建文本文件", 2)
body(doc, "用 VS Code、Sublime 或系统「文本编辑」都可以，保存为纯文本。把下面内容粘进去：")
code_block(doc, """
{
  "schemaVersion": 1,
  "id": "com.yourname.hello",
  "name": "问候卡片",
  "version": "1.0.0",
  "author": "你的名字",
  "description": "输入名字，生成问候语。",
  "icon": "hand.wave",
  "tint": "F59E0B",
  "permissions": ["clipboard"],
  "fields": [
    {
      "id": "name",
      "label": "名字",
      "kind": "text",
      "placeholder": "输入名字",
      "defaultValue": "世界"
    }
  ],
  "actions": [
    {
      "id": "preview",
      "title": "预览问候",
      "kind": "show_text",
      "text": "你好，{{name}}！今天是 {{date}}。"
    },
    {
      "id": "copy",
      "title": "复制问候",
      "kind": "copy",
      "text": "你好，{{name}}！"
    }
  ]
}
""")

heading(doc, "第 2 步：保存为 .toolboxplugin", 2)
body(doc, "把文件名改成 com.yourname.hello.toolboxplugin。内容仍然是 JSON。id 必须是小写反向域名。")

heading(doc, "第 3 步：导入", 2)
body(doc, "打开「工具箱设置 → 插件 → 导入插件…」，选中文件。成功后首页多出一张卡片，设置页可启用、停用、导出、删除。")
image(doc, os.path.join(ROOT, "docs/assets/preview-plugin-settings.png"), 5.8, "设置页的「插件」区：导入插件… / 打开目录")

heading(doc, "第 4 步：分享", 2)
body(doc, "把 .toolboxplugin 文件直接发给别人，对方同样导入即可。对方需要工具箱 v0.4 或更高版本。")

heading(doc, "2.5 看不懂代码？先改一个现成的", 2)
body(doc, "这是最容易成功的方式：不要从空白开始，直接改示例。")
for step in [
    "在工具箱文件夹里找到 docs/plugins/com.example.hello.toolboxplugin，复制到桌面。",
    "右键 →「打开方式」→「文本编辑」。如果显示成一整段，点菜单「格式 → 制作纯文本」。",
    "只改引号里的中文：name（插件名）、description（说明）、text（按钮生成的内容）。",
    "文件 → 存储；文件名改成 你的名字.toolboxplugin，弹窗里点「使用 .toolboxplugin」。",
    "按第 3 步导入，测试卡片、预览、复制三个动作。",
]:
    bullet(doc, step)

body(doc, "改哪几个字：")
table(
    doc,
    ["位置", "改成什么"],
    [
        ["name", "插件显示名，例如「今日待办」"],
        ["description", "一句话说明，例如「复制今天的待办模板」"],
        ["text", "按钮生成的内容，例如「{{date}} 待办：」"],
        ["id", "建议改成 com.你的拼音.插件名，全小写、用点分隔"],
    ],
    widths=[1.6, 4.5],
)
body(doc, "其他字段（version、permissions、actions 结构）先不要动；改坏了就重新复制一份示例。", size=9.5, color=MUTED)

heading(doc, "3. 插件由哪些部分组成")
table(
    doc,
    ["部分", "作用"],
    [
        ["id / name / version", "唯一标识、显示名、版本号"],
        ["icon / tint", "SF Symbol 图标名 + 十六进制颜色"],
        ["permissions", "声明要使用的能力（网络 / 剪贴板 / 文件 / Shell）"],
        ["fields", "用户能填写的输入框"],
        ["actions", "用户可以点击的按钮，每个动作做一件事"],
    ],
    widths=[1.8, 4.3],
)

heading(doc, "字段类型", 2)
table(
    doc,
    ["kind", "效果"],
    [
        ["text", "单行输入（默认）"],
        ["textarea", "多行输入"],
        ["number", "数字输入"],
        ["secret", "密码样式输入"],
        ["select", "下拉选择，需要 options: [\"A\", \"B\"]"],
        ["toggle", "开关，值 true / false，适合“是否追加/是否通知”"],
    ],
    widths=[1.6, 4.5],
)

body(doc, "字段 id 不能使用保留字：output / date / time / datetime / clipboard / uuid / home / username / os / app_version。", size=9.5, color=MUTED)

heading(doc, "常用动作", 2)
table(
    doc,
    ["kind", "做什么", "必填", "权限"],
    [
        ["open_url", "用浏览器打开链接", "url", "无"],
        ["open_path", "打开文件或文件夹", "path", "files"],
        ["open_app", "打开应用", "bundleId，如 com.apple.Safari", "apps"],
        ["copy", "复制文本到剪贴板", "text", "clipboard"],
        ["paste", "粘贴到当前输入框", "text", "clipboard"],
        ["read_clipboard", "读取当前剪贴板", "无", "clipboard"],
        ["show_text", "在插件页显示结果", "text", "无"],
        ["http", "发送 HTTP 请求并显示响应", "url（可选 method / headers / body / output）", "network"],
        ["transform", "文本转换：base64 / url / JSON 美化 / 大小写", "text + mode", "无"],
    ],
    widths=[1.2, 2.8, 1.6, 1.2],
)

heading(doc, "更多动作（进阶）", 2)
table(
    doc,
    ["kind", "做什么", "必填", "权限"],
    [
        ["read_file", "让用户选文件并显示", "无（弹选择器）", "files"],
        ["write_file", "写入插件 output/（相对路径）", "path（相对），可选 text / append", "files"],
        ["choose_file", "文件选择器，输出路径", "无，可选 extensions", "files"],
        ["notify", "系统通知，可延迟", "text，可选 notifyTitle / delayMinutes", "notifications"],
        ["speak", "朗读文本", "text，可选 rate", "speech"],
        ["save_file", "保存面板写文本", "可选 filename / text", "files"],
        ["script", "文本脚本链：trim/替换/JSON/Base64…", "input + ops", "无"],
        ["sequence", "顺序执行多个动作", "steps", "子动作各自权限"],
        ["branch", "按字段条件走 then / else", "condition + then / else", "子动作各自权限"],
        ["open_settings", "打开系统设置", "可选 pane", "无"],
        ["run_shortcut", "运行快捷指令", "shortcut", "无"],
        ["shell", "执行本机命令（30s 超时 / 1MB 上限）", "command", "shell（每次确认）"],
        ["run_script", "运行包内 Swift/Python/Shell 脚本", "script，可选 interpreter / arguments", "shell + 完全信任"],
    ],
    widths=[1.2, 2.8, 1.6, 1.2],
)

heading(doc, "模板变量", 2)
table(
    doc,
    ["写法", "结果"],
    [
        ["{{字段id}}", "用户填写的对应内容"],
        ["{{date}}", "2026-11-22"],
        ["{{time}}", "14:30"],
        ["{{datetime}}", "日期 + 时间"],
        ["{{clipboard}}", "当前剪贴板文字（需 clipboard 权限，否则为空）"],
        ["{{uuid}}", "新 UUID"],
        ["{{home}} / {{username}}", "主目录 / 当前用户名"],
        ["{{os}} / {{app_version}}", "系统版本 / 工具箱版本"],
        ["{{plugin_dir}} / {{plugin_output}}", "zip 包目录 / output 目录"],
        ["{{output}}", "上一步动作的输出（script / 条件可用）"],
    ],
    widths=[1.8, 4.3],
)
body(doc, "没写对的变量会原样保留，例如 {{unknown}}。")

image(doc, os.path.join(ROOT, "docs/assets/preview-plugin-runner.png"), 5.6, "插件页由 manifest 自动生成：字段 + 动作 + 输出区")

heading(doc, "自由布局（可选）", 2)
body(doc, "不加 layout 时宿主自动竖排；加了就按你的树渲染：")
code_block(doc, """
"layout": {
  "type": "vstack",
  "spacing": 10,
  "children": [
    { "type": "text", "text": "标题", "style": "title" },
    { "type": "grid", "columns": 2, "children": [
      { "type": "field", "field": "text" },
      { "type": "field", "field": "mode" }
    ] },
    { "type": "hstack", "children": [
      { "type": "button", "action": "preview" },
      { "type": "button", "action": "copy" }
    ] },
    { "type": "output" }
  ]
}
""")
body(doc, "容器：vstack / hstack / grid；叶子：field / button / text / divider / spacer / output / image。最多 8 层，引用不存在的字段或动作会导入失败；新导入时所有字段都必须放进去（旧插件加载会放宽并自动补显示）。", size=9.5, color=MUTED)

heading(doc, "脚本与流程", 2)
body(doc, "script 对文本做内置处理（不执行代码），sequence 会等 http / shell 完成后再继续、任一步失败即停止，branch 按字段条件分支。input 留空或写 {{output}} 可接上一步结果：")
code_block(doc, """
{
  "id": "upper", "title": "转大写", "kind": "script",
  "input": "{{text}}",
  "ops": [{ "op": "trim" }, { "op": "uppercase" }]
}
""")
code_block(doc, """
{
  "id": "maybe", "title": "按开关提醒", "kind": "branch",
  "condition": { "field": "remind", "op": "equals", "value": "true" },
  "then": [{ "id": "n", "title": "提醒", "kind": "notify", "text": "到点了", "delayMinutes": 10 }],
  "else": [{ "id": "s", "title": "提示", "kind": "show_text", "text": "未开启提醒" }]
}
""")

heading(doc, "4. 常见插件例子")
body(doc, "仓库 docs/plugins/ 里还有可直接导入的实用示例：JSON 格式化、工作网址、稍后提醒、记一条、翻译，以及自由布局 / 多动作 / 脚本链演示。")

heading(doc, "4.1 打开带搜索词的网页", 2)
code_block(doc, """
{
  "id": "search",
  "title": "搜索",
  "kind": "open_url",
  "url": "https://www.google.com/search?q={{query}}"
}
""")

heading(doc, "4.2 请求接口并格式化 JSON", 2)
code_block(doc, """
{
  "id": "weather",
  "title": "查询天气",
  "kind": "http",
  "url": "https://api.example.com/weather?city={{city}}",
  "method": "GET",
  "headers": { "Accept": "application/json" },
  "output": "json"
}
""")

heading(doc, "4.3 复制一段带日期的话", 2)
code_block(doc, """
{
  "id": "note",
  "title": "复制今日记录",
  "kind": "copy",
  "text": "{{date}}：{{content}}"
}
""")

heading(doc, "4.4 执行命令（谨慎）", 2)
code_block(doc, """
{
  "id": "shell",
  "title": "查看磁盘占用",
  "kind": "shell",
  "command": "df -h"
}
""")
body(doc, "shell 等同于让插件执行本机命令，只给你信任的插件声明这个权限。", color=RGBColor(0xB9, 0x1C, 0x1C))

heading(doc, "4.5 读取剪贴板并转大写", 2)
code_block(doc, """
{
  "id": "toUpper",
  "title": "转大写",
  "kind": "transform",
  "mode": "uppercase",
  "text": "{{clipboard}}"
}
""")

heading(doc, "4.6 延迟提醒", 2)
code_block(doc, """
{
  "id": "remind",
  "title": "10 分钟后提醒",
  "kind": "notify",
  "notifyTitle": "喝水",
  "text": "起来活动一下",
  "delayMinutes": 10
}
""")

heading(doc, "4.7 追加到笔记文件", 2)
code_block(doc, """
{
  "id": "append",
  "title": "记一条",
  "kind": "write_file",
  "path": "~/Notes/inbox.md",
  "append": true,
  "text": "- [ ] {{text}}\\n"
}
""")

heading(doc, "zip 插件包（进阶）", 2)
body(doc, "需要自带 Swift 脚本、Python 脚本、图片或模板时，可以把 plugin.json 和任意文件打成一个 zip：")
code_block(doc, """
my-plugin.zip
├── plugin.json          # 必须在根目录
├── scripts/hello.swift
├── resources/notes.txt
└── install.sh           # 可选，postInstall
""")
body(doc, "plugin.json 里声明安装脚本和 run_script 动作：")
code_block(doc, """
{
  "postInstall": "install.sh",
  "permissions": ["shell"],
  "actions": [{
    "id": "run", "title": "运行", "kind": "run_script",
    "script": "scripts/hello.swift", "interpreter": "swift",
    "arguments": ["{{name}}"]
  }]
}
""")
for item in [
    "包内文件解压到插件目录，可用 {{plugin_dir}} 访问；",
    "run_script 支持 sh / bash / zsh / python3 / node / swift / ruby / osascript，需要 shell 权限并开启完全信任；超时 120 秒、输出上限 1MB；",
    "postInstall 只在导入时勾选完全信任才执行，且需要声明 shell 权限；按扩展名选择解释器（.py/.js/.swift/.rb，其他按 sh），可编译 Swift、复制资源或修改宿主；",
    "限制：zip ≤50MB、解压 ≤100MB、≤2000 文件；不允许 ..、绝对路径、符号链接；",
    "修改 Toolbox.app 时在 plugin.json 加 \"resignHost\": true，脚本成功后自动重新签名；不加则不签。",
]:
    bullet(doc, item)

heading(doc, "5. 导入、升级、分享")
heading(doc, "导入", 2)
body(doc, "设置 → 插件 →「导入插件…」→ 选择 .toolboxplugin，或选择 .zip / .toolboxplugin.zip 插件包。导入前会确认权限、动作与将访问的域名/快捷指令；校验不通过会提示原因。新插件导入后默认停用，需要在列表里手动开启。")

heading(doc, "升级", 2)
bullet(doc, "保持 id 不变，改 version；")
bullet(doc, "重新导入会覆盖旧版本，旧文件自动备份为 plugin.json.bak-<时间戳>；")
bullet(doc, "别人的旧版本不会自动更新，需要你重新发文件。")

heading(doc, "分享", 2)
bullet(doc, "只发 .toolboxplugin 文件；")
bullet(doc, "不要包含 API Key、账号、本机路径等隐私信息；")
bullet(doc, "对方需要工具箱 v0.4 或更高版本。")

heading(doc, "6. 权限与安全")
table(
    doc,
    ["权限", "意味着"],
    [
        ["network", "发起公网 http(s) 请求（拦本机/内网，不能完全防 DNS rebinding）"],
        ["clipboard", "读写剪贴板"],
        ["files", "打开 / 读取 / 写入本机文件"],
        ["apps", "打开其他应用"],
        ["notifications", "发系统通知（首次会请求授权）"],
        ["speech", "朗读文字"],
        ["shortcuts", "运行快捷指令"],
        ["shell", "执行本机命令（每次弹确认）"],
    ],
    widths=[1.8, 4.3],
)
body(doc, "插件不能加载动态库，也不能执行 Swift 代码。工具箱不会把 API Key 交给插件。导入陌生插件前，先看 permissions 和 actions。")

heading(doc, "完全信任模式（用户决定）", 2)
body(doc, "标准模式会限制：read_file 必须让用户选文件、write_file 只能写插件自己的 output/、http 只能访问公网、shell 每次弹确认。")
body(doc, "如果插件确实需要任意路径文件、本机/内网接口或无确认的 shell，用户可以在导入时勾选「完全信任」，或在设置页给单个插件授权。开启后：")
for item in [
    "read_file 按 path 直接读（仍限 5MB）；",
    "write_file 可写任意路径（相对路径仍锚定 output/，绝对路径/~/ 才放开）；",
    "http 可访问本机/内网并跟随重定向（仍限 5MB）；",
    "shell 不再逐次确认；",
    "open_url 可打开任意 URL scheme。",
]:
    bullet(doc, item)
body(doc, "注意：信任是用户本地授权，不是 manifest 字段；重新导入同一插件会清除信任；只对可信插件开启，风险由用户承担。", color=RGBColor(0xB9, 0x1C, 0x1C))

heading(doc, "7. 排错")
table(
    doc,
    ["现象", "原因 / 解决"],
    [
        ["导入失败：schemaVersion 过高", "使用当前工具箱支持的 schemaVersion: 1"],
        ["导入失败：id 不合法", "必须是小写反向域名，如 com.name.plugin"],
        ["导入失败：缺少权限", "在 permissions 补上 network / clipboard / files / shell"],
        ["点动作没反应", "看插件页底部错误提示；确认字段 id 与 {{变量}} 一致"],
        ["网络请求失败", "检查 URL 是否可访问、https 证书、接口是否需要 header"],
        ["图标不显示", "icon 用 SF Symbol 名称，如 hand.wave、globe、terminal"],
        ["颜色不对", "tint 是 6 位十六进制，不带 #，如 0EA5E9"],
        ["卡片没出现", "设置页插件开关是否启用；首页是否需要滚动"],
    ],
    widths=[2.3, 3.8],
)

heading(doc, "8. 发布清单")
for item in [
    "id 唯一、反向域名、保持稳定；",
    "name / description / version 填好；",
    "permissions 只声明真正需要的；",
    "每个动作的必填字段齐全；",
    "自己导入测试过（预览、复制、联网等）；",
    "没有把个人 Key 或隐私写进 JSON；",
    "附一句使用说明发给对方。",
]:
    bullet(doc, "[ ] " + item)

heading(doc, "9. 常见问题")
faqs = [
    (
        "插件会不会弄坏我的电脑？",
        "插件不能运行任意代码，只能组合声明式动作。唯一有风险的是 shell（执行本机命令），"
        "需要作者声明 shell 权限；标准模式每次执行都会弹确认框，完全信任模式由用户显式授权后才会跳过。",
    ),
    (
        "不联网能用吗？",
        "能。只有 http 动作需要网络权限；复制、打开文件、显示文字都不需要联网。",
    ),
    (
        "能改图标和颜色吗？",
        "能。icon 用 SF Symbols 的图标名，tint 用 6 位十六进制颜色，例如 F59E0B。",
    ),
    (
        "别人能改我的插件吗？",
        "能。插件是明文 JSON；如果不希望被改，约定署名或只发给信任的人。",
    ),
    (
        "导入后首页没看到？",
        "先看设置页插件开关是否启用；首页卡片多时需要滚动；确认导入时提示成功。",
    ),
    (
        "能让工具箱多出全新界面吗？",
        "不能。插件只能使用现有字段和动作；需要新控件要找工具箱作者扩展协议。",
    ),
    (
        "需要给插件签名或公证吗？",
        "不需要。插件只是数据文件，工具箱导入时做格式和权限校验。",
    ),
]
for question, answer in faqs:
    body(doc, "Q：" + question, bold=True, space_after=2)
    body(doc, "A：" + answer, space_after=8)

heading(doc, "10. 进阶")
bullet(doc, "需要更多字段类型、动作类型（例如上传文件、定时任务）时，向工具箱提交需求；")
bullet(doc, "想修改工具箱本身，请看《开发手册》（面向源代码开发者）；")
bullet(doc, "完整协议字段、错误码、版本策略见《插件协议 v1》。")

body(doc, "完整协议参考：docs/PLUGIN-SPEC.md    源代码开发手册：docs/DEVELOPER-HANDBOOK.md", size=9, color=MUTED)

doc.save(OUT)
print("saved", OUT)

# 桌面副本，方便直接发人
import shutil
shutil.copyfile(OUT, DESK)
print("copied", DESK)

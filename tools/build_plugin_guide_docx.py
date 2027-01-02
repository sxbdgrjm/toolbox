"""从 docs/PLUGIN-AUTHORING-GUIDE.md 生成 Word 版插件开发手册。

Markdown 是唯一内容源；这个脚本只负责排版（标题、表格、代码块、图片）。
"""
from pathlib import Path
import re

from docx import Document
from docx.enum.section import WD_SECTION
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Mm, Pt, RGBColor

ROOT = str(Path(__file__).resolve().parent.parent)
SOURCE = Path(ROOT) / "docs/PLUGIN-AUTHORING-GUIDE.md"
OUT = Path(ROOT) / "docs/PLUGIN-AUTHORING-GUIDE.docx"
DESK = Path.home() / "Desktop" / "工具箱插件开发手册.docx"

CJK = "PingFang SC"
LATIN = "Helvetica Neue"
MONO = "Menlo"
ACCENT = RGBColor(0xD9, 0x77, 0x06)
INK = RGBColor(0x1F, 0x29, 0x37)
MUTED = RGBColor(0x6B, 0x72, 0x80)
CODE_BG = "F5F5F7"
HEAD_BG = "FFF4E5"


def set_run(run, size=10.5, bold=False, color=None, mono=False):
    run.font.name = MONO if mono else LATIN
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
    p.paragraph_format.line_spacing = 1.42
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
    p.paragraph_format.keep_with_next = True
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
    p.paragraph_format.keep_together = True
    p.paragraph_format.line_spacing = 1.12
    shade(p, CODE_BG)
    lines = text.rstrip("\n").split("\n")
    for index, line in enumerate(lines):
        run = p.add_run(line if line else " ")
        set_run(run, size=8.4, mono=True, color=RGBColor(0x37, 0x41, 0x51))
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


def table(doc, headers, rows):
    t = doc.add_table(rows=1, cols=len(headers))
    t.alignment = WD_TABLE_ALIGNMENT.CENTER
    t.style = "Table Grid"
    t.rows[0]._tr.get_or_add_trPr().append(OxmlElement("w:tblHeader"))
    hdr = t.rows[0].cells
    for i, h in enumerate(headers):
        set_cell_bg(hdr[i], HEAD_BG)
        para = hdr[i].paragraphs[0]
        para.paragraph_format.space_after = Pt(2)
        set_run(para.add_run(h), size=9.2, bold=True, color=INK)
    for row in rows:
        row_obj = t.add_row()
        row_obj._tr.get_or_add_trPr().append(OxmlElement("w:cantSplit"))
        cells = row_obj.cells
        for i, value in enumerate(row[: len(headers)]):
            para = cells[i].paragraphs[0]
            para.paragraph_format.space_after = Pt(2)
            set_run(para.add_run(value), size=9.2, color=RGBColor(0x37, 0x41, 0x51))
    doc.add_paragraph().paragraph_format.space_after = Pt(2)
    return t


def image(doc, relative_path, width=6.0, caption=None):
    path = Path(ROOT) / relative_path
    if not path.exists():
        return
    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.paragraph_format.space_before = Pt(6)
    p.paragraph_format.space_after = Pt(4)
    p.paragraph_format.keep_with_next = bool(caption)
    p.add_run().add_picture(str(path), width=Inches(width))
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


def clean_inline(text):
    text = text.replace("**", "").replace("`", "")
    text = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", text)
    return text


def main():
    md = SOURCE.read_text(encoding="utf-8")
    lines = md.splitlines()

    doc = Document()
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

    footer = section.footer.paragraphs[0]
    footer.alignment = WD_ALIGN_PARAGRAPH.CENTER
    set_run(footer.add_run("工具箱插件开发手册 · 第 "), size=8.5, color=MUTED)
    page_field(footer)
    set_run(footer.add_run(" 页"), size=8.5, color=MUTED)

    cover = doc.add_paragraph()
    cover.paragraph_format.space_before = Pt(38)
    cover.paragraph_format.space_after = Pt(2)
    set_run(cover.add_run("工具箱插件开发手册"), size=28, bold=True, color=INK)

    sub = doc.add_paragraph()
    sub.paragraph_format.space_after = Pt(2)
    set_run(sub.add_run("插件清单 · Swift 示例 · 权限与信任 · 排错"), size=13, color=ACCENT)

    meta = doc.add_paragraph()
    meta.paragraph_format.space_after = Pt(14)
    set_run(meta.add_run("第 2.6 版　2027 年 1 月 2 日　适用于 Toolbox v4.2.0 正式版"), size=9.5, color=MUTED)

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
        "插件以 ZIP 文件分发，必须包含 plugin.json。脚本、动态库和资源文件按需添加。"
        "本手册以一个生成问候语的 Swift 插件为例，介绍从创建到分享的完整过程。",
        size=11,
    )
    i = 0
    seen_heading = False
    while i < len(lines):
        raw = lines[i]
        stripped = raw.strip()

        if stripped.startswith("```"):
            i += 1
            code_lines = []
            while i < len(lines) and not lines[i].strip().startswith("```"):
                code_lines.append(lines[i])
                i += 1
            i += 1
            code_block(doc, "\n".join(code_lines))
            continue

        if stripped.startswith("|") and stripped.endswith("|"):
            table_lines = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                table_lines.append(lines[i].strip())
                i += 1
            rows = []
            for line in table_lines:
                cells = [c.strip() for c in line.strip("|").split("|")]
                if all(set(c) <= {"-", ":", " "} for c in cells):
                    continue
                rows.append([clean_inline(c) for c in cells])
            if rows:
                table(doc, rows[0], rows[1:])
            continue

        if stripped.startswith("# "):
            # 封面使用自定义标题；正文一级标题从 ## 开始
            i += 1
            continue
        if stripped.startswith("## "):
            seen_heading = True
            heading(doc, clean_inline(stripped[3:]), 1)
            i += 1
            continue
        if stripped.startswith("### "):
            seen_heading = True
            heading(doc, clean_inline(stripped[4:]), 2)
            i += 1
            continue
        if stripped.startswith("- [ ] "):
            item = body(doc, "☐  " + clean_inline(stripped[6:]), size=10, space_after=2)
            item.paragraph_format.line_spacing = 1.1
            item.paragraph_format.keep_with_next = i + 1 < len(lines) and lines[i + 1].startswith("- [ ] ")
            i += 1
            continue
        if stripped.startswith("- "):
            bullet(doc, clean_inline(stripped[2:]))
            i += 1
            continue
        if stripped.startswith(">"):
            if seen_heading:
                body(doc, clean_inline(stripped[1:].strip()), size=9.8, color=MUTED)
            i += 1
            continue
        if stripped == "---" or stripped == "":
            i += 1
            continue
        body(doc, clean_inline(stripped), size=10.4)
        i += 1

    heading(doc, "预览", 1)
    body(doc, "下图展示示例包 com.example.hello.toolboxplugin.zip。它用内置动作生成问候语，无需运行第 2 节的 Swift 脚本。").paragraph_format.keep_with_next = True
    image(doc, "docs/assets/preview-plugin-home.png", 5.4, "启用插件后，点首页的「问候生成器」卡片。")
    image(doc, "docs/assets/preview-plugin-runner.png", 5.2, "输入名字后，点「预览问候」查看结果，或点「复制问候」写入剪贴板。")

    doc.save(str(OUT))
    print("saved", OUT)
    import shutil
    shutil.copyfile(OUT, DESK)
    print("copied", DESK)


if __name__ == "__main__":
    main()

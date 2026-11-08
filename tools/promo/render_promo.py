#!/usr/bin/env python3
"""Toolbox 30s promo — frame renderer.

Usage:
  python3 tools/promo/render_promo.py --stills
  python3 tools/promo/render_promo.py --full
"""
from __future__ import annotations

import argparse
import math
import shutil
import subprocess
from functools import lru_cache
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageEnhance, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "docs" / "assets"
OUT = Path(__file__).resolve().parent
FRAMES = OUT / "frames"

W, H = 1920, 1080
FPS = 30
DURATION = 30.0

# ---------- palette ----------
BG_TOP = (7, 8, 11)
BG_BOTTOM = (13, 14, 19)
INK = (241, 238, 231)
MUTED = (153, 153, 160)
FAINT = (101, 102, 112)
HAIR = (255, 255, 255, 20)
ACCENT = (127, 166, 255)
AMBER = (255, 184, 120)

CN = "/System/Library/Fonts/Hiragino Sans GB.ttc"
CN_BOLD = "/System/Library/Fonts/Hiragino Sans GB.ttc"
SONG = "/System/Library/Fonts/Supplemental/Songti.ttc"
EN = "/System/Library/Fonts/HelveticaNeue.ttc"


# ---------- easing ----------
def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def ease_out(x):
    x = clamp(x)
    return 1 - (1 - x) ** 3


def ease_in_out(x):
    x = clamp(x)
    return 3 * x * x - 2 * x * x * x


def lerp(a, b, t):
    return a + (b - a) * t


def window(t, start, duration, fade=0.35):
    """1 inside [start, start+duration], smooth fade edges."""
    x = (t - start) / max(duration, 0.001)
    if x < 0 or x > 1:
        return 0.0
    return min(ease_out(x / (fade / duration)), ease_out((1 - x) / (fade / duration)), 1.0)


# ---------- fonts ----------
@lru_cache(maxsize=128)
def font(path, size, index=0):
    return ImageFont.truetype(path, max(1, int(round(size))), index=index)


@lru_cache(maxsize=512)
def text_layer(text: str, path: str, size: int, index: int, color: tuple, tracking: float = 0.0, line_gap: float = 1.22):
    f = font(path, size, index)
    lines = text.split("\n")
    widths = []
    for line in lines:
        widths.append(sum(f.getlength(ch) for ch in line) + max(0, len(line) - 1) * tracking)
    line_h = int(size * line_gap)
    img = Image.new("RGBA", (max(1, int(max(widths) + 10)), max(1, line_h * len(lines) + 8)), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for i, (line, w) in enumerate(zip(lines, widths)):
        baseline = i * line_h + line_h * 0.78
        x = 0.0
        for ch in line:
            d.text((x, baseline), ch, font=f, fill=color, anchor="ls")
            x += f.getlength(ch) + tracking
    return img


def paste_text(canvas, text, x, y, path=CN, size=40, index=0, color=INK, tracking=0.0,
               alpha=1.0, anchor="lt", line_gap=1.22, rise=0.0):
    color = tuple(max(0, min(255, int(round(v)))) for v in color[:3])
    layer = text_layer(text, path, int(size), index, color, tracking, line_gap)
    if alpha <= 0.01:
        return
    if alpha < 0.999:
        layer = layer.copy()
        a = layer.getchannel("A").point(lambda v: int(v * alpha))
        layer.putalpha(a)
    if anchor == "lt":
        pos = (int(x), int(y + rise))
    elif anchor == "ct":
        pos = (int(x - layer.width / 2), int(y + rise))
    elif anchor == "rt":
        pos = (int(x - layer.width), int(y + rise))
    elif anchor == "mm":
        pos = (int(x - layer.width / 2), int(y - layer.height / 2 + rise))
    else:
        pos = (int(x), int(y))
    canvas.alpha_composite(layer, pos)


# ---------- assets ----------
def rounded_mask(size, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size[0] - 1, size[1] - 1], radius=radius, fill=255)
    return m


@lru_cache(maxsize=1)
def panels():
    def cut(name, box, radius):
        im = Image.open(ASSETS / name).convert("RGBA").crop(box)
        im = ImageEnhance.Color(im).enhance(0.90)
        im = ImageEnhance.Contrast(im).enhance(1.015)
        im.putalpha(rounded_mask(im.size, radius))
        return im

    return {
        "home": cut("preview-frosted.png", (56, 56, 808, 912), 48),
        "flat": cut("preview-flat.png", (56, 56, 808, 912), 48),
        "custom": cut("preview-custom.png", (56, 56, 808, 912), 48),
        "timer": cut("preview-timer-frosted.png", (56, 56, 808, 912), 48),
        "editor": cut("preview-alarm-editor.png", (56, 56, 808, 1088), 48),
        "alarm": cut("preview-alarm-frosted.png", (56, 56, 808, 912), 48),
        "settings": cut("preview-settings.png", (56, 56, 1152, 1416), 30),
        "popup": cut("preview-alarm-popup.png", (92, 86, 828, 422), 34),
    }


@lru_cache(maxsize=1)
def icon():
    cache = OUT / "icon.png"
    if not cache.exists():
        src = ROOT / "Resources" / "AppIcon.icns"
        if src.exists() and shutil.which("sips"):
            subprocess.run(["sips", "-s", "format", "png", str(src), "--out", str(cache)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    source = cache if cache.exists() else Path("/tmp/toolbox-icon.png")
    return Image.open(source).convert("RGBA")


# ---------- background ----------
@lru_cache(maxsize=1)
def base_background():
    # low-res gradients -> upscale for smoothness
    lw, lh = 480, 270
    y, x = np.mgrid[0:lh, 0:lw].astype(np.float32)
    ny, nx = y / (lh - 1), x / (lw - 1)

    top = np.array(BG_TOP, np.float32)
    bot = np.array(BG_BOTTOM, np.float32)
    grad = top[None, None, :] * (1 - ny[..., None]) + bot[None, None, :] * ny[..., None]

    def glow(cx, cy, sx, color, strength):
        g = np.exp(-(((nx - cx) / sx) ** 2 + ((ny - cy) / (sx * 0.72)) ** 2) * 2.2)
        return g[..., None] * np.array(color, np.float32) * strength

    img = grad
    img = img + glow(0.18, 0.08, 0.42, (58, 84, 160), 0.42)
    img = img + glow(0.90, 0.88, 0.38, (124, 78, 48), 0.26)
    img = img + glow(0.82, 0.12, 0.30, (66, 48, 112), 0.22)
    img = np.clip(img, 0, 255).astype(np.uint8)
    im = Image.fromarray(img, "RGB").resize((W, H), Image.LANCZOS)
    return im


@lru_cache(maxsize=8)
def soft_glow(color, size=720, strength=1.0):
    # radial falloff, alpha exactly 0 at the edges (avoids visible square seams)
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    cx = cy = size / 2
    r = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2) / (size * 0.5)
    a = np.clip(1 - r, 0, 1) ** 2.4
    a = (a * 255 * strength).astype(np.uint8)
    im = Image.new("RGBA", (size, size), (*color, 0))
    im.putalpha(Image.fromarray(a, "L"))
    return im


@lru_cache(maxsize=1)
def vignette():
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    nx, ny = x / (W - 1), y / (H - 1)
    d = np.sqrt(((nx - 0.5) / 0.62) ** 2 + ((ny - 0.5) / 0.58) ** 2)
    v = np.clip((d - 0.55) / 0.85, 0, 1) ** 1.6
    a = (v * 190).astype(np.uint8)
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    im.putalpha(Image.fromarray(a, "L"))
    return im


@lru_cache(maxsize=4)
def grain_tile(seed):
    rng = np.random.default_rng(seed)
    arr = rng.normal(0, 1, (H // 2, W // 2)).astype(np.float32)
    arr = (arr * 18 + 128).clip(0, 255).astype(np.uint8)
    return Image.fromarray(np.stack([arr] * 3, axis=-1), "RGB").resize((W, H), Image.NEAREST)


# ---------- panel drawing ----------
PANEL_SHADOW_CACHE = {}


def panel_shadow(key, size):
    ck = (key, size)
    if ck in PANEL_SHADOW_CACHE:
        return PANEL_SHADOW_CACHE[ck]
    w, h = size
    layer = Image.new("RGBA", (w + 160, h + 180), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    radius = 42
    d.rounded_rectangle([80, 70, 80 + w, 70 + h], radius=radius, fill=(0, 0, 0, 255))
    layer = layer.filter(ImageFilter.GaussianBlur(48))
    a = layer.getchannel("A").point(lambda v: int(v * 0.62))
    layer.putalpha(a)
    PANEL_SHADOW_CACHE[ck] = layer
    return layer


def draw_panel(canvas, key, center, target_h, alpha=1.0, y_offset=0.0, x_offset=0.0,
               sweep=None, glow_color=None, glow_alpha=0.0):
    src = panels()[key]
    scale = target_h / src.height
    tw, th = int(round(src.width * scale)), int(round(src.height * scale))
    im = src.resize((tw, th), Image.LANCZOS)
    if alpha <= 0.01:
        return

    cx, cy = int(center[0] + x_offset), int(center[1] + y_offset)

    if glow_color is not None and glow_alpha > 0:
        g = soft_glow(glow_color, 1000, 0.6)
        g = g.resize((int(tw * 1.35), int(tw * 1.35)), Image.LANCZOS)
        ga = g.getchannel("A").point(lambda v: int(v * glow_alpha))
        g.putalpha(ga)
        canvas.alpha_composite(g, (cx - g.width // 2, cy - g.height // 2 + 20))

    shadow = panel_shadow(key, (tw, th))
    sh = shadow
    if alpha < 0.999:
        sh = shadow.copy()
        a = sh.getchannel("A").point(lambda v: int(v * alpha))
        sh.putalpha(a)
    canvas.alpha_composite(sh, (cx - sh.width // 2, cy - int(th / 2) - 70))

    if alpha < 0.999:
        im = im.copy()
        a = im.getchannel("A").point(lambda v: int(v * alpha))
        im.putalpha(a)

    if sweep is not None:
        # soft diagonal light band, masked by panel alpha
        band = Image.new("RGBA", (tw, th), (0, 0, 0, 0))
        bd = ImageDraw.Draw(band)
        bx = int(sweep * (tw + 600)) - 300
        bd.polygon([(bx, 0), (bx + 240, 0), (bx - 120, th), (bx - 360, th)], fill=(255, 255, 255, 16))
        band = band.filter(ImageFilter.GaussianBlur(28))
        mask = im.getchannel("A")
        band.putalpha(ImageChops.multiply(band.getchannel("A"), mask))
        im = Image.alpha_composite(im, band)

    canvas.alpha_composite(im, (cx - tw // 2, cy - th // 2))


# ---------- decorative ----------
def hairline(canvas, x1, y, x2, alpha=48, color=(255, 255, 255), width=1):
    d = ImageDraw.Draw(canvas)
    d.rectangle([x1, y, x2, y + width - 1], fill=(*color, int(alpha) if len(color) == 3 else color[3]))


def keycap(canvas, x, y, w, h, label, size=30, alpha=255, tracking=0.0):
    if alpha <= 2:
        return
    layer = Image.new("RGBA", (w + 40, h + 60), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    # shadow
    d.rounded_rectangle([20, 22, 20 + w, 22 + h], radius=18, fill=(0, 0, 0, 100))
    # body
    d.rounded_rectangle([18, 10, 18 + w, 10 + h], radius=18, fill=(255, 255, 255, 16))
    d.rounded_rectangle([18, 10, 18 + w, 10 + h], radius=18, outline=(255, 255, 255, 52), width=1)
    d.line([28, 12, 18 + w - 10, 12], fill=(255, 255, 255, 38), width=1)
    if alpha < 250:
        a = layer.getchannel("A").point(lambda v: int(v * alpha / 255))
        layer.putalpha(a)
    canvas.alpha_composite(layer, (x - 18, y - 10))
    symbol_font = "/System/Library/Fonts/Apple Symbols.ttf" if label.strip() in ("⌘", "⇧", "⌘⇧") else EN
    paste_text(canvas, label, x + w / 2, y + h / 2, symbol_font, size, 0, INK, tracking, alpha=alpha / 255, anchor="mm")


# ---------- scene text helpers ----------
def kicker(canvas, t, start, text, x=150, y=300, color=ACCENT):
    a = window(t, start, 1.2, 0.45)
    if a <= 0:
        return
    rise = (1 - ease_out(clamp((t - start) / 0.7))) * 14
    paste_text(canvas, text, x, y, EN, 13, 10, color, tracking=5.4, alpha=a, rise=rise)


def headline(canvas, t, start, text, x=150, y=360, size=62, color=INK, line_gap=1.24):
    a = window(t, start, 3.0, 0.7)
    rise = (1 - ease_out(clamp((t - start) / 0.9))) * 22
    paste_text(canvas, text, x, y, CN, size, 0, color, tracking=1.2, alpha=a, line_gap=line_gap, rise=rise)


def subline(canvas, t, start, text, x=150, y=500, size=24, color=MUTED):
    a = window(t, start + 0.15, 2.8, 0.6)
    rise = (1 - ease_out(clamp((t - start) / 0.9))) * 16
    paste_text(canvas, text, x, y, CN, size, 0, color, tracking=0.6, alpha=a, rise=rise)


# ---------- scenes ----------
def scene_intro(canvas, t):
    a = window(t, 0.15, 2.9, 0.5)
    if a <= 0:
        return
    fade_out = 1.0 if t < 2.6 else max(0.0, 1 - (t - 2.6) / 0.55)
    a *= fade_out

    icon_img = icon()
    s = int(112 * ease_out(clamp((t - 0.2) / 1.0)))
    if s > 0:
        ic = icon_img.resize((s, s), Image.LANCZOS)
        ic.putalpha(ic.getchannel("A").point(lambda v: int(v * a)))
        canvas.alpha_composite(ic, (W // 2 - s // 2, int(390 - s / 2)))

    paste_text(canvas, "A  D E S K T O P  T O O L K I T", W / 2, 300, EN, 13, 10, (170, 180, 205), alpha=a * 0.9, anchor="ct")
    paste_text(canvas, "TOOLBOX", W / 2, 510, EN, 82, 7, INK, tracking=15, alpha=a, anchor="ct")
    paste_text(canvas, "桌面悬浮工具箱", W / 2, 630, CN, 26, 0, MUTED, tracking=4.5, alpha=a * 0.95, anchor="ct")
    hairline(canvas, W // 2 - 90, 700, W // 2 + 90, alpha=44 * a, width=1)


def scene_summon(canvas, t):
    local = t - 3.2
    if local < 0 or local > 4.5:
        return
    fade_in = ease_out(clamp(local / 0.7))
    fade_out = 1.0 if local < 3.9 else max(0.0, 1 - (local - 3.9) / 0.6)
    scene_a = fade_in * fade_out

    # captions
    kicker(canvas, t, 3.45, "01  /  SUMMON")
    headline(canvas, t, 3.55, "随手，把它叫出来")
    subline(canvas, t, 3.85, "一个快捷键，面板从桌面浮现", y=500)
    paste_text(canvas, "GLOBAL HOTKEY", 154, 690, EN, 11, 10, FAINT, tracking=5.2, alpha=scene_a, rise=(1 - ease_out(clamp(local / 0.8))) * 10)

    # keycaps
    k1 = ease_out(clamp((local - 0.45) / 0.55))
    k2 = ease_out(clamp((local - 0.6) / 0.55))
    k3 = ease_out(clamp((local - 0.75) / 0.55))
    keycap(canvas, 150, 560, 88, 88, "⌘", 34, int(255 * k1 * fade_out))
    keycap(canvas, 254, 560, 88, 88, "⇧", 34, int(255 * k2 * fade_out))
    keycap(canvas, 358, 560, 250, 88, "SPACE", 22, int(255 * k3 * fade_out), tracking=4.0)

    # panel enters
    p = ease_out(clamp((local - 0.25) / 1.0))
    if p > 0:
        draw_panel(canvas, "home", (1352, 552), 760, alpha=p * fade_out,
                   y_offset=(1 - p) * 36, x_offset=(1 - p) * 90,
                   glow_color=(72, 112, 220), glow_alpha=0.16 * p * fade_out,
                   sweep=clamp((local - 1.0) / 2.6) if local > 1.0 else None)


def scene_modules(canvas, t):
    local = t - 7.4
    if local < 0 or local > 5.0:
        return
    fade_in = ease_out(clamp(local / 0.55))
    fade_out = 1.0 if local < 4.35 else max(0.0, 1 - (local - 4.35) / 0.55)
    scene_a = fade_in * fade_out

    kicker(canvas, t, 7.55, "02  /  SIX MODULES", color=(146, 178, 255))
    headline(canvas, t, 7.65, "六个模块\n各司其职", y=360, size=58)
    subline(canvas, t, 7.95, "从文本到 AI，常用动作一步直达", y=520)

    modules = [
        ("01", "文本模板", "PASTE"),
        ("02", "快速启动", "LAUNCH"),
        ("03", "计算器", "CALC"),
        ("04", "计时器", "TIMER"),
        ("05", "闹钟", "ALARM"),
        ("06", "AI 助手", "AI"),
    ]
    base_y = 590
    for i, (num, name, en) in enumerate(modules):
        appear = ease_out(clamp((local - 0.7 - i * 0.12) / 0.6))
        if appear <= 0:
            continue
        hot = max(0.0, 1 - abs((local - (0.9 + i * 0.42))) / 0.65)
        hot = ease_out(hot)
        col = (lerp(INK[0], 255, hot), lerp(INK[1], 255, hot), lerp(INK[2], 255, hot))
        y = base_y + i * 52
        paste_text(canvas, num, 154, y + 8, EN, 11, 0, (lerp(FAINT[0], 127, hot), lerp(FAINT[1], 166, hot), lerp(FAINT[2], 255, hot)), tracking=1.5, alpha=appear * scene_a)
        paste_text(canvas, name, 206, y, CN, 24, 0, col, tracking=1.2, alpha=appear * scene_a)
        paste_text(canvas, en, 560, y + 8, EN, 10, 0, (lerp(FAINT[0], 150, hot), lerp(FAINT[1], 160, hot), lerp(FAINT[2], 190, hot)), tracking=3.6, alpha=appear * scene_a, anchor="rt")
        hairline(canvas, 154, y + 40, 582, alpha=int((18 + 22 * hot) * appear * scene_a), width=1)

    # panel: slow push, slight move right
    push = clamp(local / 5.0)
    draw_panel(canvas, "home", (1370, 552), 760 + 16 * ease_out(push),
               alpha=scene_a, x_offset=-6 * push,
               glow_color=(72, 112, 220), glow_alpha=0.13 * scene_a,
               sweep=(0.15 + 0.55 * clamp((local - 0.6) / 3.2)) if local > 0.6 else None)


def scene_timer(canvas, t):
    local = t - 12.2
    if local < 0 or local > 4.8:
        return
    fade_in = ease_out(clamp(local / 0.7))
    fade_out = 1.0 if local < 4.0 else max(0.0, 1 - (local - 4.0) / 0.55)
    scene_a = fade_in * fade_out

    kicker(canvas, t, 12.35, "03  /  TIMER", color=(120, 214, 198))
    headline(canvas, t, 12.45, "专注，从一分钟开始", y=360, size=58)
    subline(canvas, t, 12.75, "秒表 · 倒计时 · 收起面板也继续", y=500)

    paste_text(canvas, "25:00", 152, 590, EN, 96, 5, INK, tracking=2.0, alpha=scene_a)
    paste_text(canvas, "FOCUS  TIMER", 156, 700, EN, 11, 10, (120, 214, 198), tracking=5.0, alpha=scene_a * 0.9)

    # thin progress
    prog = ease_out(clamp((local - 0.7) / 2.6))
    d = ImageDraw.Draw(canvas)
    x1, x2, y = 154, 620, 738
    d.rectangle([x1, y, x2, y + 1], fill=(255, 255, 255, 26))
    d.rectangle([x1, y, x1 + int((x2 - x1) * prog), y + 1], fill=(120, 214, 198, 220))

    draw_panel(canvas, "timer", (1370, 552), 760, alpha=scene_a,
               glow_color=(40, 160, 150), glow_alpha=0.14 * scene_a,
               sweep=clamp((local - 0.4) / 2.8))


def scene_alarm(canvas, t):
    local = t - 16.6
    if local < 0 or local > 4.8:
        return
    fade_in = ease_out(clamp(local / 0.65))
    fade_out = 1.0 if local < 4.0 else max(0.0, 1 - (local - 4.0) / 0.55)
    scene_a = fade_in * fade_out

    kicker(canvas, t, 16.75, "04  /  REMINDER", color=AMBER)
    headline(canvas, t, 16.85, "到点，它会来找你", y=340, size=56)
    subline(canvas, t, 17.15, "弹窗 · 提示音 · 停留时长，全部可定制", y=458, size=22)

    # alarm list left
    ed = ease_out(clamp((local - 0.25) / 0.9))
    draw_panel(canvas, "alarm", (372, 802), 500, alpha=ed * fade_out,
               y_offset=(1 - ed) * 30,
               glow_color=(190, 120, 60), glow_alpha=0.10 * ed * fade_out)

    # popup slides in
    pp = ease_out(clamp((local - 0.9) / 1.0))
    if pp > 0:
        draw_panel(canvas, "popup", (1390, 555), 330, alpha=pp * fade_out,
                   x_offset=(1 - pp) * 260, y_offset=(1 - pp) * 14,
                   glow_color=(255, 160, 90), glow_alpha=0.24 * pp * fade_out)


def scene_themes(canvas, t):
    local = t - 21.0
    if local < 0 or local > 4.8:
        return
    fade_in = ease_out(clamp(local / 0.65))
    fade_out = 1.0 if local < 4.0 else max(0.0, 1 - (local - 4.0) / 0.55)
    scene_a = fade_in * fade_out

    kicker(canvas, t, 21.15, "05  /  THEMES", color=(186, 158, 255))
    headline(canvas, t, 21.25, "三套主题\n一种克制", y=340, size=58)
    subline(canvas, t, 21.55, "同一套界面，随场景切换质感", y=500, size=22)

    themes = [
        ("01", "扁平化", "FLAT"),
        ("02", "毛玻璃", "FROSTED"),
        ("03", "自定义", "CUSTOM"),
    ]
    for i, (num, name, en) in enumerate(themes):
        y = 590 + i * 66
        appear = ease_out(clamp((local - 0.7 - i * 0.2) / 0.6))
        if appear <= 0:
            continue
        hot = max(0.0, 1 - abs((local - (0.95 + i * 0.75))) / 0.7)
        hot = ease_out(hot)
        col = (lerp(MUTED[0], 248, hot), lerp(MUTED[1], 245, hot), lerp(MUTED[2], 238, hot))
        paste_text(canvas, num, 154, y + 10, EN, 11, 0, FAINT, tracking=1.5, alpha=appear * scene_a)
        paste_text(canvas, name, 206, y, CN, 26, 0, col, tracking=1.2, alpha=appear * scene_a)
        paste_text(canvas, en, 560, y + 9, EN, 10, 0, (lerp(FAINT[0], 186, hot), lerp(FAINT[1], 158, hot), lerp(FAINT[2], 255, hot)), tracking=3.6, alpha=appear * scene_a, anchor="rt")
        hairline(canvas, 154, y + 44, 582, alpha=int((16 + 60 * hot) * appear * scene_a), width=1)

    sp = ease_out(clamp((local - 0.3) / 1.1))
    draw_panel(canvas, "settings", (1380, 545), 740, alpha=sp * fade_out,
               y_offset=(1 - sp) * 30,
               glow_color=(120, 90, 200), glow_alpha=0.14 * sp * fade_out,
               sweep=clamp((local - 0.8) / 2.8))


def scene_outro(canvas, t):
    local = t - 25.4
    if local < 0:
        return
    a = ease_out(clamp(local / 1.0))
    fade = 1.0 if t < 29.1 else max(0.0, 1 - (t - 29.1) / 0.9)
    a *= fade

    icon_img = icon()
    s = int(96 * (0.96 + 0.04 * ease_out(clamp(local / 1.8))))
    ic = icon_img.resize((s, s), Image.LANCZOS)
    ic.putalpha(ic.getchannel("A").point(lambda v: int(v * a)))
    canvas.alpha_composite(ic, (W // 2 - s // 2, 360 - s // 2))

    paste_text(canvas, "TOOLBOX", W // 2, 470, EN, 74, 7, INK, tracking=14, alpha=a, anchor="ct")
    paste_text(canvas, "本地  ·  轻量  ·  可扩展", W // 2, 590, CN, 28, 0, MUTED, tracking=3.2, alpha=a * 0.95, anchor="ct")

    paste_text(canvas, "⌘   ⇧   SPACE", W // 2, 692, "/System/Library/Fonts/SFNS.ttf", 20, 0, MUTED, tracking=2.5, alpha=a, anchor="ct")
    paste_text(canvas, "macOS 14+", W // 2, 790, EN, 11, 10, FAINT, tracking=3.0, alpha=a * 0.9, anchor="ct")


# ---------- frame ----------
def render_frame(t):
    canvas = base_background().convert("RGBA")

    # drifting soft light
    phase = t / 30
    g = soft_glow((70, 110, 210), 1200, 0.7)
    gx = int(W * (0.20 + 0.06 * math.sin(phase * 5.0)))
    gy = int(H * (0.12 + 0.04 * math.cos(phase * 3.2)))
    ga = g.getchannel("A").point(lambda v: int(v * 0.18))
    g.putalpha(ga)
    canvas.alpha_composite(g, (gx - g.width // 2, gy - g.height // 2))

    scene_intro(canvas, t)
    scene_summon(canvas, t)
    scene_modules(canvas, t)
    scene_timer(canvas, t)
    scene_alarm(canvas, t)
    scene_themes(canvas, t)
    scene_outro(canvas, t)

    canvas.alpha_composite(vignette())

    # grain
    grain = grain_tile(int(t * 4) % 4)
    canvas = Image.blend(canvas, Image.merge("RGBA", (*grain.split(), Image.new("L", (W, H), 255))), 0.022)

    return canvas.convert("RGB")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stills", action="store_true")
    ap.add_argument("--full", action="store_true")
    ap.add_argument("--times", default="1.8,5.2,9.5,14.2,18.8,23.2,28.2")
    args = ap.parse_args()

    OUT.mkdir(parents=True, exist_ok=True)
    if args.stills:
        shots = []
        for stem in args.times.split(","):
            t = float(stem)
            im = render_frame(t)
            p = OUT / f"still-{t:04.1f}.jpg"
            im.save(p, quality=93)
            shots.append(im)
            print("still", p)
        # contact sheet
        cols = 2
        thumb_w, thumb_h = 760, 428
        rows = math.ceil(len(shots) / cols)
        sheet = Image.new("RGB", (cols * (thumb_w + 20) + 20, rows * (thumb_h + 20) + 20), (8, 8, 10))
        for i, im in enumerate(shots):
            th = im.resize((thumb_w, thumb_h), Image.LANCZOS)
            x = 20 + (i % cols) * (thumb_w + 20)
            y = 20 + (i // cols) * (thumb_h + 20)
            sheet.paste(th, (x, y))
        sheet.save(OUT / "contact-sheet.jpg", quality=92)
        print("contact sheet", OUT / "contact-sheet.jpg")
        return

    if args.full:
        FRAMES.mkdir(parents=True, exist_ok=True)
        total = int(DURATION * FPS)
        for i in range(total):
            t = i / FPS
            im = render_frame(t)
            im.save(FRAMES / f"{i:04d}.png", compress_level=1)
            if i % 30 == 0:
                print(f"frame {i}/{total}", flush=True)
        print("frames done", total)


if __name__ == "__main__":
    main()

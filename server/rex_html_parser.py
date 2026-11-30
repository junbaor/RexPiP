"""
[INPUT]: depends on Python stdlib (html, re, unicodedata) and Rex `capture --format=html` output
[OUTPUT]: exports display constants (ASPECT_DIMENSIONS, VALID_*, CORNER_SIDE_RATIO, FONT_CHAR_RATIO) and parse_rex_html_to_lines()
[POS]: Stateless HTML-to-styled-spans parser and CJK-aware soft wrapper used by server/rex_pip_server.py
[PROTOCOL]: Update this header on change, then check AGENTS.md
"""

import html
import re
import unicodedata
from typing import Any, Dict, List, Optional

ASPECT_DIMENSIONS = {
    "16:9": (1280, 720),
    "3:2": (1080, 720),
    "4:3": (960, 720),
}

VT_PALETTE_DARK = {
    0: "#485263",
    1: "#F87171",
    2: "#4ADE80",
    3: "#FBBF24",
    4: "#60A5FA",
    5: "#C084FC",
    6: "#22D3EE",
    7: "#CBD5E1",
    8: "#64748B",
    9: "#FCA5A5",
    10: "#86EFAC",
    11: "#FDE68A",
    12: "#93C5FD",
    13: "#D8B4FE",
    14: "#67E8F9",
    15: "#F8FAFC",
}

VT_PALETTE_LIGHT = {
    0: "#334155",
    1: "#DC2626",
    2: "#16A34A",
    3: "#B45309",
    4: "#2563EB",
    5: "#9333EA",
    6: "#0891B2",
    7: "#475569",
    8: "#64748B",
    9: "#EF4444",
    10: "#15803D",
    11: "#A16207",
    12: "#1D4ED8",
    13: "#7E22CE",
    14: "#0E7490",
    15: "#0F172A",
}

VALID_FONT_FAMILIES = ("sf_mono", "google_sans_code", "menlo", "monaco", "pt_mono")
VALID_LINE_SPACINGS = ("compact", "normal", "relaxed")
VALID_CORNER_INSETS = ("none", "tight", "normal", "wide")
VALID_ALIGNMENTS = ("left", "center")
VALID_THEMES = ("midnight", "oled", "graphite", "nord", "espresso", "paper")

CORNER_SIDE_RATIO = {
    "none": 0.016,
    "tight": 0.028,
    "normal": 0.042,
    "wide": 0.060,
}

FONT_CHAR_RATIO = {
    "sf_mono": 0.61,
    "google_sans_code": 0.61,
    "menlo": 0.61,
    "monaco": 0.61,
    "pt_mono": 0.61,
}

DIV_SPAN_RE = re.compile(r'<div\s+style="([^"]*)">(.*?)</div>', re.DOTALL)
RGB_RE = re.compile(r"rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)")
VAR_PALETTE_RE = re.compile(r"var\(--vt-palette-(\d+)\)")


def parse_css_color(value: str, light_mode: bool) -> Optional[str]:
    v = value.strip()
    m = VAR_PALETTE_RE.search(v)
    if m:
        idx = int(m.group(1))
        palette = VT_PALETTE_LIGHT if light_mode else VT_PALETTE_DARK
        return palette.get(idx, "#1F1D1A" if light_mode else "#E6EDF7")
    m = RGB_RE.search(v)
    if m:
        r, g, b = int(m.group(1)), int(m.group(2)), int(m.group(3))
        return f"#{r:02X}{g:02X}{b:02X}"
    if v.startswith("#") and len(v) == 7:
        return v.upper()
    return None


def parse_style(style_str: str, light_mode: bool) -> Dict[str, Any]:
    fg = None
    bg = None
    bold = False
    italic = False
    for part in style_str.split(";"):
        if ":" not in part:
            continue
        k, v = part.split(":", 1)
        k = k.strip().lower()
        v = v.strip()
        if k == "color":
            fg = parse_css_color(v, light_mode)
        elif k == "background-color":
            bg = parse_css_color(v, light_mode)
        elif k == "font-weight" and ("bold" in v or v in ("600", "700", "800")):
            bold = True
        elif k == "font-style" and "italic" in v:
            italic = True
    return {"fg": fg, "bg": bg, "b": bold, "i": italic}


def char_display_width(ch: str) -> int:
    if ord(ch) < 32:
        return 0
    ea = unicodedata.east_asian_width(ch)
    return 2 if ea in ("W", "F") else 1


def wrap_line_spans(spans: List[Dict[str, Any]], max_cols: int) -> List[List[Dict[str, Any]]]:
    if not spans:
        return [[]]
    wrapped: List[List[Dict[str, Any]]] = []
    cur_line: List[Dict[str, Any]] = []
    cur_col = 0

    for sp in spans:
        text = sp["t"]
        if not text:
            continue
        buf = []
        for ch in text:
            cw = char_display_width(ch)
            if cur_col + cw > max_cols and cur_col > 0:
                if buf:
                    new_sp = dict(sp)
                    new_sp["t"] = "".join(buf)
                    cur_line.append(new_sp)
                    buf = []
                wrapped.append(cur_line)
                cur_line = []
                cur_col = 0
            buf.append(ch)
            cur_col += cw
        if buf:
            new_sp = dict(sp)
            new_sp["t"] = "".join(buf)
            cur_line.append(new_sp)

    wrapped.append(cur_line)
    return wrapped


def parse_rex_html_to_lines(
    raw_html: str,
    canvas_w: int,
    font_size: int,
    font_family: str,
    corner_inset: str,
    light_mode: bool,
) -> List[List[Dict[str, Any]]]:
    body = raw_html.strip()
    if body.startswith("<div"):
        first_gt = body.find(">")
        if first_gt != -1:
            body = body[first_gt + 1 :]
    if body.endswith("</div>"):
        body = body[:-6]

    raw_lines = body.splitlines()
    if len(raw_lines) > 100:
        raw_lines = raw_lines[-100:]

    side_ratio = CORNER_SIDE_RATIO.get(corner_inset, 0.042)
    usable_px = canvas_w - int(round(canvas_w * side_ratio)) * 2 - 6
    approx_char_px = font_size * FONT_CHAR_RATIO.get(font_family, 0.61)
    max_cols = max(32, int(usable_px / approx_char_px))

    all_wrapped: List[List[Dict[str, Any]]] = []
    for raw_line in raw_lines:
        spans: List[Dict[str, Any]] = []
        pos = 0
        for m in DIV_SPAN_RE.finditer(raw_line):
            if m.start() > pos:
                plain = html.unescape(raw_line[pos : m.start()])
                if plain:
                    spans.append({"t": plain})
            style_info = parse_style(m.group(1), light_mode)
            inner = html.unescape(m.group(2))
            if inner:
                sp: Dict[str, Any] = {"t": inner}
                if style_info["fg"]:
                    sp["fg"] = style_info["fg"]
                if style_info["bg"]:
                    sp["bg"] = style_info["bg"]
                if style_info["b"]:
                    sp["b"] = True
                if style_info["i"]:
                    sp["i"] = True
                spans.append(sp)
            pos = m.end()
        if pos < len(raw_line):
            tail = html.unescape(raw_line[pos:])
            if tail:
                spans.append({"t": tail})
        all_wrapped.extend(wrap_line_spans(spans, max_cols))

    while all_wrapped and not any(sp.get("t", "").strip() for sp in all_wrapped[-1]):
        all_wrapped.pop()

    return all_wrapped[-65:] if all_wrapped else [[{"t": "(empty terminal)", "fg": "#64748B"}]]

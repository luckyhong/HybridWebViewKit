#!/usr/bin/env python3
"""Writes the Diagram Design HTML sources of the README diagrams, light and dark.

The diagrams follow the Diagram Design skill (default skin): orthogonal connectors with r=8 elbows,
a 4px grid, opaque masks behind labels, a horizontal legend strip. Run from this directory:

    python3 diagrams.py            # writes architecture-modules{,-dark}.html and bridge-call{,-dark}.html

Then export each HTML to SVG with embed-fonts.py (see ../README.md).
"""
from __future__ import annotations

import html
import sys
from pathlib import Path

THEMES = {
    "light": {
        "paper": "#f5f5f5", "ink": "#2d3142", "muted": "#4f5d75", "soft": "#7a8399",
        "accent": "#eb6c36", "accent_tint": "rgba(235,108,54,0.08)", "accent_line": "rgba(235,108,54,0.50)",
        "accent_wash": "rgba(235,108,54,0.05)",
        "node": "#ffffff", "ink_a": "rgba(45,49,66,{a})",
    },
    "dark": {
        "paper": "#2d3142", "ink": "#f5f5f5", "muted": "#bfc0c0", "soft": "#8e98ac",
        "accent": "#f08a59", "accent_tint": "rgba(240,138,89,0.10)", "accent_line": "rgba(240,138,89,0.55)",
        "accent_wash": "rgba(240,138,89,0.06)",
        "node": "rgba(245,245,245,0.04)", "ink_a": "rgba(245,245,245,{a})",
    },
}

SANS = "'Geist', sans-serif"
MONO = "'Geist Mono', monospace"
FONT_LINK = ("https://fonts.googleapis.com/css2?family=Geist:wght@400;500;600"
             "&family=Geist+Mono:wght@400;500;600&display=swap")


def esc(text: str) -> str:
    return html.escape(text, quote=True)


class Canvas:
    def __init__(self, theme: dict[str, str]):
        self.t = theme
        self.lines: list[str] = []

    def a(self, alpha: float) -> str:
        return self.t["ink_a"].format(a=alpha)

    def add(self, line: str) -> None:
        self.lines.append(line)

    def text(self, x, y, s, *, size, fill, family=SANS, weight=None, anchor="middle", spacing=None, italic=False):
        attrs = [f'x="{x}"', f'y="{y}"', f'fill="{fill}"', f'font-size="{size}"', f'font-family="{family}"']
        if weight:
            attrs.append(f'font-weight="{weight}"')
        if anchor:
            attrs.append(f'text-anchor="{anchor}"')
        if spacing:
            attrs.append(f'letter-spacing="{spacing}"')
        if italic:
            attrs.append('font-style="italic"')
        self.add(f'<text {" ".join(attrs)}>{esc(s)}</text>')

    def arrow(self, d: str, *, color=None, dashed=False, marker="arrow", width=1):
        dash = ' stroke-dasharray="5,4"' if dashed else ""
        self.add(f'<path d="{d}" fill="none" stroke="{color or self.t["muted"]}" stroke-width="{width}"{dash} '
                 f'marker-end="url(#{marker})"/>')

    def label(self, x, y, s, *, color=None, width=None):
        """A masked arrow label whose baseline is y; the mask spans y-9..y+3."""
        w = width or (len(s) * 6 + 12)
        w += (-w) % 4
        self.add(f'<rect x="{x - w // 2}" y="{y - 9}" width="{w}" height="12" rx="2" fill="{self.t["paper"]}"/>')
        self.text(x, y, s, size=8, fill=color or self.t["soft"], family=MONO, spacing="0.06em")

    def node(self, x, y, w, h, name, sub, *, tag, badge=None, kind="core"):
        t = self.t
        fill, stroke, sw, dash = {
            "core": (t["node"], t["ink"], 1, ""),
            "optional": (self.a(0.02), self.a(0.45), 1, ' stroke-dasharray="4,3"'),
            "test": (self.a(0.03), self.a(0.30), 1, ' stroke-dasharray="2,3"'),
            "leaf": (self.a(0.05), t["muted"], 0.8, ""),
            "focal": (t["accent_tint"], t["accent"], 1.2, ""),
            "actor": (t["node"], t["ink"], 1, ""),
        }[kind]
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="{t["paper"]}"/>')
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="{fill}" stroke="{stroke}" '
                 f'stroke-width="{sw}"{dash}/>')
        tag_w = max(28, len(tag) * 6 + 8)
        tag_w += (-tag_w) % 4
        tag_color = t["accent"] if kind == "focal" else t["ink"]
        self.add(f'<rect x="{x + 8}" y="{y + 8}" width="{tag_w}" height="12" rx="2" fill="transparent" '
                 f'stroke="{self.a(0.40)}" stroke-width="0.8"/>')
        self.text(x + 8 + tag_w // 2, y + 17, tag, size=8, fill=tag_color, family=MONO, spacing="0.08em")
        if badge:
            bw = len(badge) * 6 + 8
            bw += (-bw) % 4
            self.add(f'<rect x="{x + w - 8 - bw}" y="{y + 8}" width="{bw}" height="12" rx="2" fill="transparent" '
                     f'stroke="{self.a(0.40)}" stroke-width="0.8"/>')
            self.text(x + w - 8 - bw // 2, y + 17, badge, size=8, fill=t["ink"], family=MONO)
        cx = x + w // 2
        self.text(cx, y + h - 22, name, size=12, fill=t["ink"], weight="600")
        self.text(cx, y + h - 8, sub, size=9, fill=t["muted"], family=MONO)

    def legend(self, y, items, note, width):
        t = self.t
        self.add(f'<line x1="36" y1="{y}" x2="{width - 36}" y2="{y}" stroke="{self.a(0.10)}" stroke-width="0.8"/>')
        self.text(36, y + 20, "LEGEND", size=8, fill=t["muted"], family=MONO, anchor="start", spacing="0.18em")
        x = 108
        for kind, label in items:
            if kind == "arrow":
                self.add(f'<line x1="{x}" y1="{y + 17}" x2="{x + 24}" y2="{y + 17}" stroke="{t["muted"]}" '
                         f'stroke-width="1" marker-end="url(#arrow)"/>')
                x_text = x + 32
            elif kind == "return":
                self.add(f'<line x1="{x}" y1="{y + 17}" x2="{x + 24}" y2="{y + 17}" stroke="{t["muted"]}" '
                         f'stroke-width="1" stroke-dasharray="5,4" marker-end="url(#arrow)"/>')
                x_text = x + 32
            elif kind == "boundary":
                self.add(f'<rect x="{x}" y="{y + 11}" width="20" height="12" rx="2" fill="{t["accent_wash"]}" '
                         f'stroke="{t["accent_line"]}" stroke-width="1" stroke-dasharray="4,4"/>')
                x_text = x + 28
            else:
                fill, stroke, dash = {
                    "core": (t["node"], t["ink"], ""),
                    "optional": (self.a(0.02), self.a(0.45), ' stroke-dasharray="4,3"'),
                    "test": (self.a(0.03), self.a(0.30), ' stroke-dasharray="2,3"'),
                    "leaf": (self.a(0.05), t["muted"], ""),
                    "focal": (t["accent_tint"], t["accent"], ""),
                }[kind]
                self.add(f'<rect x="{x}" y="{y + 11}" width="20" height="12" rx="2" fill="{fill}" stroke="{stroke}" '
                         f'stroke-width="1"{dash}/>')
                x_text = x + 28
            self.text(x_text, y + 21, label, size=9, fill=t["muted"], anchor="start")
            x = x_text + len(label) * 6 + 24
            x += (-x) % 4
        if note:
            self.text(36, y + 44, note, size=9, fill=t["soft"], anchor="start", italic=True)


def markers(t: dict[str, str]) -> str:
    out = []
    for mid, color in (("arrow", t["muted"]), ("arrow-accent", t["accent"])):
        out.append(f'<marker id="{mid}" markerWidth="8" markerHeight="6" refX="7" refY="3" orient="auto">'
                   f'<polygon points="0 0, 8 3, 0 6" fill="{color}"/></marker>')
    return "\n    ".join(out)


def page(slug, variant, title, desc, width, height, body, t) -> str:
    sid = slug if variant == "light" else f"{slug}-dark"
    svg = "\n    ".join(body)
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>{esc(title)} · Diagram Design</title>
  <link href="{esc(FONT_LINK)}" rel="stylesheet">
  <style>
    *, *::before, *::after {{ box-sizing: border-box; margin: 0; padding: 0; }}
    body {{ background: {t["paper"]}; min-height: 100vh; display: flex; align-items: center;
           justify-content: center; padding: 2rem; }}
    .frame {{ max-width: 960px; width: 100%; }}
    svg {{ width: 100%; display: block; }}
  </style>
</head>
<body>
  <div class="frame">
  <svg viewBox="0 0 {width} {height}" xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="{sid}-title {sid}-desc">
    <title id="{sid}-title">{esc(title)}</title>
    <desc id="{sid}-desc">{esc(desc)}</desc>
    <defs>
    {markers(t)}
    </defs>
    <rect width="100%" height="100%" fill="{t["paper"]}"/>
    {svg}
  </svg>
  </div>
</body>
</html>
"""


# --- Module architecture -------------------------------------------------------------------------

MODULES_W, MODULES_H = 720, 548


def modules(t) -> list[str]:
    c = Canvas(t)
    # Connectors first, so nodes paint over their ends.
    c.arrow("M 108,88 V 112 Q 108,120 116,120 H 240 Q 248,120 248,128 V 152")   # ViewKit -> UI
    c.arrow("M 276,88 V 152")                                                   # SwiftUI -> UI
    c.arrow("M 444,88 V 112 Q 444,120 436,120 H 312 Q 304,120 304,128 V 152")   # Capabilities -> UI
    c.arrow("M 540,60 H 516")                                                   # Device -> Capabilities
    c.arrow("M 264,208 V 272")                                                  # UI -> Runtime
    c.arrow("M 612,208 V 232 Q 612,240 604,240 H 312 Q 304,240 304,248 V 272")  # BridgeTesting -> Runtime
    c.arrow("M 276,328 V 392")                                                  # Runtime -> Core

    c.node(36, 32, 144, 56, "ViewKit", "umbrella import", tag="LIB", badge="0 IN")
    c.node(204, 32, 144, 56, "SwiftUI", "SwiftUI container", tag="OPT", badge="0 IN", kind="optional")
    c.node(372, 32, 144, 56, "Capabilities", "built-in plugins", tag="OPT", badge="1 IN", kind="optional")
    c.node(540, 32, 144, 56, "DeviceCapabilities", "camera · location", tag="OPT", badge="0 IN", kind="optional")
    c.node(204, 152, 144, 56, "UI", "views · controller", tag="LIB", badge="3 IN")
    c.node(540, 152, 144, 56, "BridgeTesting", "plugin test harness", tag="TEST", badge="0 IN", kind="test")
    c.node(204, 272, 144, 56, "Runtime", "session · bridge", tag="LIB", badge="6 IN")
    c.node(36, 392, 648, 56, "Core", "models · policy chain · wire protocol — no UIKit, no WebKit",
           tag="LIB", badge="7 IN", kind="leaf")
    # Runtime carries the JavaScript SDK: an aside to the right of the node.
    c.text(364, 296, "bundles the JavaScript SDK", size=9, fill=t["soft"], family=SANS, anchor="start", italic=True)
    c.text(364, 310, "hybridweb-bridge.min.js", size=9, fill=t["soft"], family=MONO, anchor="start")

    c.legend(476, [("core", "Core product"), ("optional", "Optional product"), ("test", "Test targets only"),
                   ("arrow", "Depends on")],
             "Names omit the HybridWeb prefix. Every module also depends on Core; modules above UI also use Runtime.",
             MODULES_W)
    return c.lines


MODULES_TITLE = "HybridWebViewKit modules"
MODULES_DESC = ("Dependency graph of the HybridWebViewKit package: HybridWebCore at the base, HybridWebRuntime on it, "
                "HybridWebUI above that, and the umbrella HybridWebViewKit plus the optional HybridWebSwiftUI, "
                "HybridWebCapabilities and HybridWebDeviceCapabilities products on top; HybridWebBridgeTesting, for "
                "test targets only, depends on the runtime.")


def main() -> int:
    out = Path(__file__).resolve().parent
    for variant, theme in THEMES.items():
        suffix = "" if variant == "light" else "-dark"
        (out / f"architecture-modules{suffix}.html").write_text(
            page("architecture-modules", variant, MODULES_TITLE, MODULES_DESC, MODULES_W, MODULES_H,
                 modules(theme), theme))
    return 0


if __name__ == "__main__":
    sys.exit(main())

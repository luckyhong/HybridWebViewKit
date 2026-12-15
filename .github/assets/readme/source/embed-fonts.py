#!/usr/bin/env python3
"""Exports the diagram of a Diagram Design HTML file as a standalone SVG with embedded font subsets.

GitHub shows README images with a Content-Security-Policy that blocks web fonts loaded from elsewhere, so
instead of the skill's Google Fonts @import, the glyphs each diagram uses are subset from the font files
and embedded as base64 WOFF2 in an @font-face rule. Needs fonttools and brotli:

    python3 -m venv /tmp/fonts-venv && /tmp/fonts-venv/bin/pip install fonttools brotli
    /tmp/fonts-venv/bin/python embed-fonts.py architecture-modules.html ../architecture-modules-light.svg \\
        --font "Geist:400=Geist-400.woff" --font "Geist:600=Geist-600.woff" \\
        --font "Geist Mono:400=GeistMono-400.woff"
"""
from __future__ import annotations

import argparse
import base64
import io
import re
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

SVG_NS = "http://www.w3.org/2000/svg"
ET.register_namespace("", SVG_NS)


def first_svg(markup: str) -> str:
    match = re.search(r"<svg\b.*?</svg>", markup, flags=re.S)
    if not match:
        raise SystemExit("no <svg> element found")
    return match.group(0)


def family_of(value: str | None) -> str | None:
    if not value:
        return None
    first = value.split(",")[0].strip().strip("'\"")
    return first or None


def used_characters(root: ET.Element) -> dict[tuple[str, str], set[str]]:
    used: dict[tuple[str, str], set[str]] = defaultdict(set)

    def walk(node: ET.Element, family: str | None, weight: str) -> None:
        family = family_of(node.get("font-family")) or family
        weight = node.get("font-weight") or weight
        tag = node.tag.rsplit("}", 1)[-1]
        if tag in ("text", "tspan") and family:
            text = "".join(node.itertext())
            used[(family, weight)].update(text)
        for child in node:
            walk(child, family, weight)

    walk(root, None, "400")
    return used


def subset_woff2(path: Path, characters: set[str]) -> bytes:
    font = TTFont(str(path))
    options = subset.Options()
    options.flavor = "woff2"
    options.layout_features = ["kern", "liga", "calt"]
    options.name_IDs = ["*"]
    options.notdef_outline = True
    subsetter = subset.Subsetter(options)
    subsetter.populate(text="".join(sorted(characters | {" "})))
    subsetter.subset(font)
    buffer = io.BytesIO()
    font.flavor = "woff2"
    font.save(buffer)
    return buffer.getvalue()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source", type=Path, help="Diagram Design HTML (or SVG) file")
    parser.add_argument("output", type=Path, help="SVG file to write")
    parser.add_argument("--font", action="append", default=[], metavar="FAMILY:WEIGHT=FILE",
                        help="font file for a family and weight, e.g. 'Geist:600=Geist-600.woff'")
    args = parser.parse_args()

    fonts: dict[tuple[str, str], Path] = {}
    for spec in args.font:
        key, _, file = spec.partition("=")
        family, _, weight = key.partition(":")
        fonts[(family, weight or "400")] = Path(file)

    root = ET.fromstring(first_svg(args.source.read_text(encoding="utf-8")))
    rules = []
    for (family, weight), characters in sorted(used_characters(root).items()):
        path = fonts.get((family, weight))
        if path is None:
            raise SystemExit(f"no --font given for {family} {weight}")
        data = base64.b64encode(subset_woff2(path, characters)).decode("ascii")
        rules.append(f"@font-face {{ font-family: '{family}'; font-weight: {weight}; "
                     f"src: url(data:font/woff2;base64,{data}) format('woff2'); }}")

    defs = root.find(f"{{{SVG_NS}}}defs")
    if defs is None:
        defs = ET.Element(f"{{{SVG_NS}}}defs")
        root.insert(2, defs)
    style = ET.SubElement(defs, f"{{{SVG_NS}}}style")
    style.text = "\n".join(rules)
    defs.remove(style)
    defs.insert(0, style)

    svg = ET.tostring(root, encoding="unicode")
    if re.search(r"https?://(?!www\.w3\.org)", svg) or "<script" in svg or "@import" in svg:
        raise SystemExit("output still references something outside the file")
    args.output.write_text(svg + "\n", encoding="utf-8")
    print(f"{args.output} {args.output.stat().st_size} bytes, "
          f"{len(rules)} font subsets: {', '.join(f'{f} {w}' for f, w in sorted(used_characters(root)))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Writes the outlines the reverse's text is cut with, from two variable fonts.

  pip install fonttools
  Scripts/reverse-glyphs.py Inter[opsz,wght].ttf NotoSansJP[wght].ttf

Both are at github.com/google/fonts, in ofl/inter and ofl/notosansjp. The file
it writes is committed; run it again only to change a letter's shape or to add
one. A line is a character's code point in hex, how far the next one starts
from it, and its outline as SVG path data, y up from the baseline, in
thousandths of a capital's height.
"""
import sys
from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

OUT = Path(__file__).parent.parent / "rust/crates/luster-core/src/mint/reverse-glyphs.txt"
LATIN = "".join(map(chr, range(0x21, 0x7F)))
DATE = "年月日"
# The date's characters stand a little taller than a capital, as they do in
# print, and are centred on its height.
DATE_HEIGHT = 1.12


def lines(font, text, scale, lift):
    glyphs, names = font.getGlyphSet(), font.getBestCmap()
    for char in text:
        glyph = glyphs[names[ord(char)]]
        pen = SVGPathPen(glyphs, ntos=lambda v: str(round(v)))
        glyph.draw(TransformPen(pen, (scale, 0, 0, scale, 0, lift)))
        yield f"{ord(char):x} {round(glyph.width * scale)} {pen.getCommands()}"


inter = instantiateVariableFont(TTFont(sys.argv[1]), {"wght": 700, "opsz": 14})
noto = instantiateVariableFont(TTFont(sys.argv[2]), {"wght": 700})
capital = 1000 / inter["OS/2"].sCapHeight
em = noto["head"].unitsPerEm
date = DATE_HEIGHT * 1000 / em
# An ideograph's square runs from 0.12 em under the baseline to 0.88 over it.
centred = 500 - (0.88 - 0.12) / 2 * em * date
OUT.write_text(
    "\n".join([*lines(inter, LATIN, capital, 0), *lines(noto, DATE, date, centred)]) + "\n"
)
print(OUT, OUT.stat().st_size, "bytes")

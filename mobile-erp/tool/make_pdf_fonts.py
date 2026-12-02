#!/usr/bin/env python3
"""Builds the PDF-only copies of Tajawal (assets/fonts/pdf/).

The pdf package lays right-to-left text out with each word's advance, then
mirrors it with the word's ink width (xMin of the first glyph to xMax of
the last, from the glyph headers). Tajawal's alef (+90) and reh (-93) side
bearings make the two differ, so words that start or end with them move
and the spaces next to them vanish or double («دولارأمريكي»).

These copies set every glyph's header box to [0, advance] and its hmtx
left side bearing to 0, so ink width == advance for the pdf package. The
outlines are unchanged, and with lsb == xMin renderers do not shift them.

Run from mobile-erp/:  python3 tool/make_pdf_fonts.py
"""
import os

from fontTools.ttLib import TTFont

SRC = "assets/fonts"
OUT = "assets/fonts/pdf"
FAMILY = "Tajawal LorkPDF"


def build(weight: str) -> None:
    font = TTFont(
        f"{SRC}/Tajawal-{weight}.ttf", recalcBBoxes=False, recalcTimestamp=False
    )
    glyf = font["glyf"]
    hmtx = font["hmtx"]
    for name in font.getGlyphOrder():
        glyph = glyf[name]
        advance, _ = hmtx[name]
        if glyph.numberOfContours == 0:
            hmtx[name] = (advance, 0)
            continue
        glyph.xMin = 0
        glyph.xMax = max(advance, 0)
        hmtx[name] = (advance, 0)
    # A modified version gets its own name (SIL OFL).
    names = font["name"]
    for rec in names.names:
        if rec.nameID in (1, 16):
            rec.string = FAMILY
        elif rec.nameID == 4:
            rec.string = f"{FAMILY} {weight}"
        elif rec.nameID == 6:
            rec.string = f"TajawalLorkPDF-{weight}"
        elif rec.nameID == 3:
            rec.string = f"1.700;LORK;TajawalLorkPDF-{weight}"
    os.makedirs(OUT, exist_ok=True)
    font.save(f"{OUT}/TajawalLorkPDF-{weight}.ttf")


if __name__ == "__main__":
    for w in ("Regular", "Bold"):
        build(w)
    with open(f"{SRC}/OFL.txt", encoding="utf-8") as src, open(
        f"{OUT}/OFL.txt", "w", encoding="utf-8"
    ) as dst:
        dst.write(
            "TajawalLorkPDF is a modified version of Tajawal for PDF reports:\n"
            "only the horizontal glyph boxes and left side bearings were\n"
            "changed (tool/make_pdf_fonts.py). The outlines are Tajawal's.\n\n"
        )
        dst.write(src.read())
    print("done")

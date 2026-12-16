#!/usr/bin/env python3
"""Cuts the five weights the app uses out of the Manrope variable font.

    python3 Tools/fonts/make_static_fonts.py

Needs fontTools. The app uses fixed-weight files (Manrope-Regular ... Manrope-ExtraBold) because iOS picks them by name,
which is exact and works with Dynamic Type. They are Manrope itself, cut at one weight each, under the SIL Open Font
License (see OFL-Manrope.txt, which ships inside the app).
"""
import os

from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

HERE = os.path.dirname(__file__)
SOURCE = os.path.join(HERE, "Manrope-variable.ttf")
OUT = os.path.join(HERE, "..", "..", "App", "NOCTIS", "Resources", "Fonts")
WEIGHTS = {"Regular": 400, "Medium": 500, "SemiBold": 600, "Bold": 700, "ExtraBold": 800}

for name, weight in WEIGHTS.items():
    font = instancer.instantiateVariableFont(TTFont(SOURCE), {"wght": weight}, updateFontNames=True)
    path = os.path.join(OUT, f"Manrope-{name}.ttf")
    font.save(path)
    print("wrote", path)

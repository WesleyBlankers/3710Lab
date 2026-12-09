#!/bin/sh
# usage: ./build.sh <glyph folder>
set -e
python3 localize.py program.src.asm program.asm
python3 assembler.py program.asm | grep -E "Successfully|Error"
python3 build_mem.py "${1:-.}" | head -1

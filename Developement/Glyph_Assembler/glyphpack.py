#!/usr/bin/env python3
"""
glyphpack.py - RGB565 quantizer + 16-bit memory packer for a 16-bit CPU.

Takes square PNGs, quantizes opaque pixels to RGB565 (1 word = 1 pixel),
and writes:

  <glyph>.mem          2-word header (width, height) + W*H RGB565 pixel words,
                       one per image
  atlas.mem            all glyph records concatenated (offsets in manifest.json)
  manifest.json        sizes, word offsets, format metadata
  preview/<glyph>.png  preview of the quantized RGB565 glyphs

Requires: pip install pillow numpy
"""
import argparse
import glob
import json
import re
import sys
from pathlib import Path

import numpy as np
from PIL import Image

RGB565_BITS = (5, 6, 5)


def snap_rgb565(rgb):
    """Quantize 8-bit RGB (..., 3) to RGB565.
    Returns (codes_u16, expanded_8bit_u8) where codes_u16 holds 5/6/5 fields."""
    maxv = np.array([31, 63, 31], dtype=np.float32)
    codes = np.rint(rgb.astype(np.float32) * maxv / 255.0).astype(np.uint16)
    expanded = np.rint(codes.astype(np.float32) * 255.0 / maxv).astype(np.uint8)
    return codes, expanded


def pack_rgb565_words(codes):
    """Pack (..., 3) 5/6/5 channel codes into uint16 RGB565 words."""
    r = codes[..., 0].astype(np.uint16)
    g = codes[..., 1].astype(np.uint16)
    b = codes[..., 2].astype(np.uint16)
    return (r << 11) | (g << 5) | b


def unpack_rgb565_words(words):
    """Unpack uint16 RGB565 words back into expanded (..., 3) uint8 RGB."""
    w = words.astype(np.uint16)
    r = (w >> 11) & 0x1F
    g = (w >> 5) & 0x3F
    b = w & 0x1F
    codes = np.stack([r, g, b], axis=-1).astype(np.float32)
    maxv = np.array([31.0, 63.0, 31.0], dtype=np.float32)
    return np.rint(codes * 255.0 / maxv).astype(np.uint8)


def c_array(name, words):
    ident = re.sub(r"\W", "_", name)
    if ident and ident[0].isdigit():
        ident = "_" + ident
    lines = [f"static const uint16_t {ident}[{len(words)}] = {{"]
    for i in range(0, len(words), 8):
        lines.append("    " + ", ".join(f"0x{int(w):04X}" for w in words[i:i + 8]) + ",")
    lines.append("};")
    return "\n".join(lines) + "\n"


def emit(out_dir, stem, words, formats, endian, is_header=False):
    words = [int(w) for w in words]
    for f in formats:
        if f == "bin":
            dt = "<u2" if endian == "little" else ">u2"
            (out_dir / f"{stem}.bin").write_bytes(np.array(words, dtype=dt).tobytes())
        elif f == "hex":
            (out_dir / f"{stem}.hex").write_text("".join(f"{w:04X}\n" for w in words))
        elif f == "memb":
            lines = []
            for idx, w in enumerate(words):
                bstr = f"{w:016b}"
                if is_header and idx < 2:
                    # Header words (width, height): split into two 8-bit fields
                    lines.append(f"{bstr[:8]}_{bstr[8:]}\n")
                else:
                    # Pixel words: RRRR_GGGGGG_BBBBB (5_6_5)
                    lines.append(f"{bstr[:5]}_{bstr[5:11]}_{bstr[11:]}\n")
            (out_dir / f"{stem}.mem").write_text("".join(lines))
        elif f == "c":
            (out_dir / f"{stem}.h").write_text("#include <stdint.h>\n\n" + c_array(stem, words))


def expand_inputs(patterns):
    files = []
    for p in patterns:
        hits = sorted(glob.glob(p))
        files.extend(Path(h) for h in (hits or [p]))
    return files


def parse_key(val_str):
    return int(val_str, 0) & 0xFFFF


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="PNG files (globs ok)")
    ap.add_argument("-o", "--out-dir", default="out")
    ap.add_argument("--format", default="memb",
                    help="output format(s), comma separated: memb,hex,bin,c (default memb)")
    ap.add_argument("--endian", choices=("little", "big"), default="little",
                    help="byte order of words in .bin files (default little)")
    ap.add_argument("--transparent-key", default="0x0000",
                    help="16-bit RGB565 sentinel for transparent pixels, e.g. 0x0000 or 0xF81F (default 0x0000)")
    ap.add_argument("--ignore-alpha", action="store_true",
                    help="treat all pixels as opaque; ignore alpha channel")
    ap.add_argument("--alpha-threshold", type=int, default=128,
                    help="alpha below this is treated as transparent (default 128)")
    ap.add_argument("--no-preview", action="store_true")
    args = ap.parse_args()

    trans_key = parse_key(args.transparent_key)
    safe_black = 0x0001 if trans_key == 0x0000 else 0x0000

    formats = [f.strip() for f in args.format.split(",") if f.strip()]
    bad = [f for f in formats if f not in ("memb", "hex", "bin", "c")]
    if bad:
        sys.exit(f"unknown format(s): {bad}")

    files = expand_inputs(args.inputs)
    if not files:
        sys.exit("no input files found")
    stems = [f.stem for f in files]
    if len(set(stems)) != len(stems):
        sys.exit("input file names (without extension) must be unique")

    out_dir = Path(args.out_dir)
    (out_dir / "preview").mkdir(parents=True, exist_ok=True)

    manifest_glyphs = []
    atlas = []
    sq_err_sum = 0.0
    opaque_px_count = 0
    nudged_count = 0

    for glyph_number, f in enumerate(files):
        arr = np.asarray(Image.open(f).convert("RGBA"))
        if arr.shape[0] != arr.shape[1]:
            sys.exit(f"glyph '{f}' must be square; got {arr.shape[1]}x{arr.shape[0]}")

        height = int(arr.shape[0])
        width = int(arr.shape[1])
        side = width  # glyphs are square, so width == height
        opaque = np.ones((height, width), dtype=bool) if args.ignore_alpha else (arr[..., 3] >= args.alpha_threshold)

        codes, exp8 = snap_rgb565(arr[..., :3])
        px_words = pack_rgb565_words(codes)

        # Avoid accidental collision between opaque pixels and the transparency sentinel
        opaque_is_key = opaque & (px_words == trans_key)
        if np.any(opaque_is_key):
            nudged_count += int(opaque_is_key.sum())
            px_words = np.where(opaque_is_key, np.uint16(safe_black), px_words)
            exp8[opaque_is_key] = unpack_rgb565_words(np.array([safe_black], dtype=np.uint16))[0]

        if np.any(opaque):
            diff = arr[..., :3][opaque].astype(np.float64) - exp8[opaque].astype(np.float64)
            sq_err_sum += float((diff ** 2).sum())
            opaque_px_count += int(opaque.sum())

        final_words = np.where(opaque, px_words, np.uint16(trans_key))

        # 2-word header: [width, height], followed by width*height RGB565 words
        header = np.array([width, height], dtype=np.uint16)
        words = np.concatenate((header, final_words.ravel())).astype(np.uint16)

        emit(out_dir, f.stem, words, formats, args.endian, is_header=True)

        manifest_glyphs.append({
            "name": f.stem,
            "glyph_number": glyph_number,  # manifest-only index; no longer stored in the header
            "width": width,
            "height": height,
            "word_offset": int(sum(len(a) for a in atlas)),
            "header_words": 2,
            "pixel_word_count": int(width * height),
            "word_count": int(len(words)),
        })
        atlas.append(words)

        if not args.no_preview:
            rgba = np.zeros((height, width, 4), dtype=np.uint8)
            rgba[..., :3] = unpack_rgb565_words(final_words)
            rgba[..., 3] = np.where(final_words == trans_key, 0, 255)
            Image.fromarray(rgba, "RGBA").save(out_dir / "preview" / f"{f.stem}.png")

    atlas_words = np.concatenate(atlas) if atlas else np.zeros(0, dtype=np.uint16)
    emit(out_dir, "atlas", atlas_words, formats, args.endian, is_header=False)

    rms = float(np.sqrt(sq_err_sum / (opaque_px_count * 3.0))) if opaque_px_count else 0.0

    manifest = {
        "color_format": "rgb565",
        "bits_per_pixel": 16,
        "words_per_pixel": 1,
        "transparent_key": f"0x{trans_key:04X}",
        "glyph_header": ["width", "height"],
        "glyph_header_words": 2,
        "bin_endian": args.endian,
        "rms_color_error": round(rms, 3),
        "nudged_opaque_pixels": nudged_count,
        "glyphs": manifest_glyphs,
    }
    (out_dir / "manifest.json").write_text(json.dumps(manifest, indent=2))

    print(f"{len(files)} glyph(s) -> direct RGB565 "
          f"({'lossless' if rms == 0 else f'RMS error {rms:.2f}/255'})")
    if nudged_count:
        print(f"note: nudged {nudged_count} opaque pixel(s) away from transparent key 0x{trans_key:04X}")
    print(f"glyph data: {len(atlas_words)} words total in atlas (including 2-word headers)")
    print(f"written to {out_dir}/")


if __name__ == "__main__":
    main()

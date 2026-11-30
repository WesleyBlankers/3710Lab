#!/usr/bin/env python3
"""
glyphpack.py - shared-palette image quantizer + memory packer for a 16-bit CPU.

Takes N PNGs, builds ONE shared palette (<= 255 opaque colors + a reserved
transparent index 0), maps every image onto it, then writes:

  palette.<ext>      color LUT words (only the entries actually needed)
  <glyph>.mem        glyph header + packed 8-bit color indices, one per image
  atlas.mem          every glyph record concatenated (offsets are in manifest.json)
  manifest.json      sizes / word offsets / palette info
  preview/<glyph>.png  what the quantized glyphs look like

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

# bits per channel (R, G, B). rgb888 doesn't fit one 16-bit word -> 2 words/entry
COLOR_FORMATS = {
    "rgb565": (5, 6, 5),
    "rgb555": (5, 5, 5),
    "rgb444": (4, 4, 4),
    "rgb888": (8, 8, 8),
}

# Perceptual-ish channel weights for distance calculations (R, G, B).
CHAN_W = np.array([3.0, 4.0, 2.0], dtype=np.float32)
SQRT_W = np.sqrt(CHAN_W)


# --------------------------------------------------------------------------
# Color-depth helpers
# --------------------------------------------------------------------------
def snap(rgb, bits):
    """Round 8-bit RGB (...,3) to what the target format can represent.
    Returns (codes, expanded_8bit)."""
    maxv = (1 << np.array(bits)) - 1
    codes = np.rint(rgb.astype(np.float32) * maxv / 255.0).astype(np.int64)
    expanded = np.rint(codes * 255.0 / maxv).astype(np.uint8)
    return codes, expanded


def pack_color(code, bits):
    r, g, b = (int(c) for c in code)
    return (r << (bits[1] + bits[2])) | (g << bits[2]) | b


def color_words(code, bits):
    v = pack_color(code, bits)
    if sum(bits) > 16:
        return [(v >> 16) & 0xFFFF, v & 0xFFFF]
    return [v]


# --------------------------------------------------------------------------
# Palette generation (weighted median cut + k-means refinement)
# --------------------------------------------------------------------------
def nearest(points, palette):
    out = np.empty(len(points), dtype=np.int32)
    for s in range(0, len(points), 2048):
        chunk = points[s:s + 2048]
        d = ((chunk[:, None, :] - palette[None, :, :]) ** 2).sum(axis=2)
        out[s:s + 2048] = d.argmin(axis=1)
    return out


def median_cut(points, weights, n):
    def make_box(idx):
        w = weights[idx]
        p = points[idx]
        mean = (p * w[:, None]).sum(axis=0) / w.sum()
        var = (w[:, None] * (p - mean) ** 2).sum(axis=0)
        return float(var.sum()), idx, int(var.argmax())

    boxes = [make_box(np.arange(len(points)))]
    while len(boxes) < n:
        cand = [i for i, b in enumerate(boxes) if len(b[1]) > 1 and b[0] > 0]
        if not cand:
            break
        best = max(cand, key=lambda i: boxes[i][0])
        _, idx, ch = boxes.pop(best)
        order = idx[np.argsort(points[idx, ch], kind="stable")]
        cum = np.cumsum(weights[order])
        cut = int(np.searchsorted(cum, cum[-1] / 2.0)) + 1
        cut = min(max(cut, 1), len(order) - 1)
        boxes.append(make_box(order[:cut]))
        boxes.append(make_box(order[cut:]))

    return np.array([
        (points[b[1]] * weights[b[1], None]).sum(axis=0) / weights[b[1]].sum()
        for b in boxes
    ])


def kmeans_refine(points, weights, palette, iters):
    k = len(palette)
    for _ in range(iters):
        assign = nearest(points, palette)
        wsum = np.bincount(assign, weights=weights, minlength=k)
        new = palette.copy()
        for c in range(3):
            s = np.bincount(assign, weights=points[:, c] * weights, minlength=k)
            new[:, c] = np.where(wsum > 0, s / np.maximum(wsum, 1e-9), palette[:, c])
        if np.allclose(new, palette, atol=1e-3):
            break
        palette = new
    return palette


def build_palette(unique_rgb, counts, k, bits, refine):
    """unique_rgb: (M,3) uint8 (already snapped to target depth). Returns (K,3) uint8."""
    if len(unique_rgb) <= k:
        return unique_rgb.copy()  # lossless
    pts = unique_rgb.astype(np.float32) * SQRT_W
    w = counts.astype(np.float64)
    cents = median_cut(pts, w, k)
    cents = kmeans_refine(pts, w, cents, refine)
    pal = np.clip(cents / SQRT_W, 0, 255)
    _, pal8 = snap(np.rint(pal), bits)  # make entries exactly representable
    _, first = np.unique(pal8, axis=0, return_index=True)  # drop duplicates
    return pal8[np.sort(first)]


# --------------------------------------------------------------------------
# Packing / writing
# --------------------------------------------------------------------------
def pack_indices(flat, per_word, hi_first):
    flat = flat.astype(np.uint16)
    if per_word == 1:
        return flat
    if len(flat) % 2:
        flat = np.append(flat, np.uint16(0))  # pad with transparent index
    a, b = flat[0::2], flat[1::2]
    return ((a << 8) | b) if hi_first else ((b << 8) | a)


def c_array(name, words):
    ident = re.sub(r"\W", "_", name)
    if ident[0].isdigit():
        ident = "_" + ident
    lines = [f"static const uint16_t {ident}[{len(words)}] = {{"]
    for i in range(0, len(words), 8):
        lines.append("    " + ", ".join(f"0x{w:04X}" for w in words[i:i + 8]) + ",")
    lines.append("};")
    return "\n".join(lines) + "\n"


def emit(out_dir, stem, words, formats, endian, color_format):
    words = [int(w) for w in words]
    for f in formats:
        if f == "bin":
            dt = "<u2" if endian == "little" else ">u2"
            (out_dir / f"{stem}.bin").write_bytes(np.array(words, dtype=dt).tobytes())
        elif f == "hex":  # one word per line: Verilog $readmemh, Logisim, etc.
            (out_dir / f"{stem}.hex").write_text("".join(f"{w:04X}\n" for w in words))
        elif f == "memb":
            lines = []
            ch_bits = COLOR_FORMATS[color_format]
            for w in words:
                if stem == "palette" and sum(ch_bits) <= 16:
                    bstr = f"{w:016b}"
                    r, g, b = ch_bits
                    lines.append(f"{bstr[:r]}_{bstr[r:r+g]}_{bstr[r+g:r+g+b]}\n")
                else:
                    bstr = f"{w:016b}"
                    lines.append(f"{bstr[:8]}_{bstr[8:]}\n")

            (out_dir / f"{stem}.mem").write_text("".join(lines))
        elif f == "c":
            (out_dir / f"{stem}.h").write_text("#include <stdint.h>\n\n" + c_array(stem, words))


# --------------------------------------------------------------------------
# Main
# --------------------------------------------------------------------------
def expand_inputs(patterns):
    files = []
    for p in patterns:
        hits = sorted(glob.glob(p))
        files.extend(Path(h) for h in (hits or [p]))
    return files


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="PNG files (globs ok)")
    ap.add_argument("-o", "--out-dir", default="out")
    ap.add_argument("--color-format", choices=COLOR_FORMATS, default="rgb565",
                    help="how palette colors are stored in memory (default rgb565)")
    ap.add_argument("--format", default="memb",
                    help="output format(s), comma separated: memb,hex,bin,c (default memb; memb is Verilog $readmemb)")
    ap.add_argument("--pack", type=int, choices=(1, 2), default=2,
                    help="indices per 16-bit word (default 2)")
    ap.add_argument("--pixel-order", choices=("hi", "lo"), default="hi",
                    help="with --pack 2: which byte holds the FIRST pixel (default hi)")
    ap.add_argument("--endian", choices=("little", "big"), default="little",
                    help="byte order of words in .bin files (default little)")
    ap.add_argument("--max-colors", type=int, default=None,
                    help="opaque colors to use (default 255, or 256 with --no-transparent-index)")
    ap.add_argument("--no-transparent-index", action="store_true",
                    help="don't reserve index 0 for transparency; alpha is ignored")
    ap.add_argument("--alpha-threshold", type=int, default=128,
                    help="alpha below this becomes transparent (default 128)")
    ap.add_argument("--refine", type=int, default=6, help="k-means refinement passes (default 6)")
    ap.add_argument("--no-preview", action="store_true")
    args = ap.parse_args()

    bits = COLOR_FORMATS[args.color_format]
    reserve = not args.no_transparent_index
    offset = 1 if reserve else 0
    max_colors = args.max_colors or (255 if reserve else 256)
    if not 1 <= max_colors <= 256 - offset:
        sys.exit(f"--max-colors must be 1..{256 - offset}")
    formats = [f.strip() for f in args.format.split(",") if f.strip()]
    bad = [f for f in formats if f not in ("memb", "hex", "bin", "c")]
    if bad:
        sys.exit(f"unknown format(s): {bad}")

    files = expand_inputs(args.inputs)
    stems = [f.stem for f in files]
    if len(set(stems)) != len(stems):
        sys.exit("input file names (without extension) must be unique")

    # ---- load + snap to target color depth ------------------------------
    imgs = []
    for f in files:
        arr = np.asarray(Image.open(f).convert("RGBA"))
        if arr.shape[0] != arr.shape[1]:
            sys.exit(f"glyph '{f}' must be square; got {arr.shape[1]}x{arr.shape[0]}")
        opaque = (arr[..., 3] >= args.alpha_threshold) if reserve else np.ones(arr.shape[:2], bool)
        _, rgb8 = snap(arr[..., :3], bits)
        imgs.append((f.stem, rgb8, opaque))

    all_px = np.concatenate([rgb[op] for _, rgb, op in imgs])
    if len(all_px):
        keys = (all_px[:, 0].astype(np.int64) << 16) | (all_px[:, 1].astype(np.int64) << 8) | all_px[:, 2]
        ukeys, inverse, counts = np.unique(keys, return_inverse=True, return_counts=True)
        unique_rgb = np.stack([ukeys >> 16, (ukeys >> 8) & 255, ukeys & 255], axis=1).astype(np.uint8)
    else:
        unique_rgb = np.zeros((0, 3), np.uint8)
        inverse = np.zeros(0, np.int64)
        counts = np.zeros(0, np.int64)

    # ---- shared palette --------------------------------------------------
    pal = build_palette(unique_rgb, counts, max_colors, bits, args.refine) if len(unique_rgb) else unique_rgb
    if len(pal):
        lut = nearest(unique_rgb.astype(np.float32) * SQRT_W, pal.astype(np.float32) * SQRT_W)
        usage = np.bincount(lut, weights=counts, minlength=len(pal))
        kept = np.flatnonzero(usage > 0)
        kept = kept[np.argsort(-usage[kept], kind="stable")]  # most-used colors first
        remap = np.full(len(pal), -1)
        remap[kept] = np.arange(len(kept))
        pal = pal[kept]
        lut = remap[lut]
        err = unique_rgb.astype(np.float64) - pal[lut].astype(np.float64)
        rms = float(np.sqrt((counts * (err ** 2).sum(axis=1)).sum() / counts.sum() / 3.0))
    else:
        lut = np.zeros(0, np.int64)
        rms = 0.0
    lut = lut + offset

    full_pal = np.concatenate([np.zeros((offset, 3), np.uint8), pal])  # index 0 = transparent
    n_entries = len(full_pal)

    # ---- per-image indices + packing -------------------------------------
    out_dir = Path(args.out_dir)
    (out_dir / "preview").mkdir(parents=True, exist_ok=True)
    manifest_glyphs, atlas, pos = [], [], 0
    for glyph_number, (name, rgb8, opaque) in enumerate(imgs):
        n = int(opaque.sum())
        idx = np.zeros(opaque.shape, np.uint8)
        idx[opaque] = lut[inverse[pos:pos + n]].astype(np.uint8)
        pos += n

        pixel_words = pack_indices(idx.ravel(), args.pack, args.pixel_order == "hi")

        # Each glyph record starts with two 16-bit header words:
        # [glyph number][square side length], followed by packed pixel indices.
        header = np.array([glyph_number, idx.shape[0]], dtype=np.uint16)
        words = np.concatenate((header, pixel_words)).astype(np.uint16)
        emit(out_dir, name, words, formats, args.endian, args.color_format)
        manifest_glyphs.append({
            "name": name, "glyph_number": glyph_number,
            "width": int(idx.shape[1]), "height": int(idx.shape[0]),
            "word_offset": sum(len(a) for a in atlas),
            "header_words": 2, "pixel_word_count": int(len(pixel_words)),
            "word_count": int(len(words)),
        })
        atlas.append(words)

        if not args.no_preview:
            rgba = np.zeros(idx.shape + (4,), np.uint8)
            rgba[..., :3] = full_pal[idx]
            rgba[..., 3] = np.where(idx == 0, 0, 255) if reserve else 255
            Image.fromarray(rgba, "RGBA").save(out_dir / "preview" / f"{name}.png")

    atlas_words = np.concatenate(atlas) if atlas else np.zeros(0, np.uint16)
    emit(out_dir, "atlas", atlas_words, formats, args.endian, args.color_format)

    # ---- palette words ----------------------------------------------------
    pal_words = []
    for rgb in full_pal:
        code, _ = snap(rgb, bits)
        pal_words.extend(color_words(code, bits))

    emit(out_dir, "palette", pal_words, formats, args.endian, args.color_format)

    manifest = {
        "color_format": args.color_format,
        "words_per_palette_entry": 2 if sum(bits) > 16 else 1,
        "palette_entries": n_entries,
        "palette_words": len(pal_words),
        "transparent_index": 0 if reserve else None,
        "glyph_header": ["glyph_number", "square_size"],
        "glyph_header_words": 2,
        "indices_per_word": args.pack,
        "first_pixel_in": args.pixel_order if args.pack == 2 else None,
        "bin_endian": args.endian,
        "rms_color_error": round(rms, 3),
        "glyphs": manifest_glyphs,
    }
    (out_dir / "manifest.json").write_text(json.dumps(manifest, indent=2))

    print(f"{len(files)} image(s) -> {n_entries} palette entries "
          f"({'lossless' if rms == 0 else f'RMS error {rms:.2f}/255'})")
    print(f"palette: {len(pal_words)} words ({args.color_format})")
    print(f"glyph data: {len(atlas_words)} words total (including 2-word headers)")
    print(f"written to {out_dir}/")


if __name__ == "__main__":
    main()

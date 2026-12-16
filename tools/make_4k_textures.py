"""Bake 4K (3840x2160-class / 4096x4096) backdrop textures for QUIETLOOM.

Run with the repo's system Python (needs Pillow + numpy):
    python tools/make_4k_textures.py

Pixel-art sprites, tiles, ship-part atlases and icons stay at their native pixel resolution on
purpose: upscaling a 16x16 icon to 4096x4096 adds no detail and wastes gigabytes of VRAM, and the
game renders them with nearest-neighbour filtering so they stay crisp at 4K display resolution.
The large PAINTED backdrops (the three nebula sky textures) gain real quality from a 4K bake,
which is what this script produces. The 1K masters are kept in assets/art_src/backdrops/1k/ so
the script is idempotent and can be re-run after tools/bake_art.gd regenerates the 1K versions.

Baking recipe: Lanczos upscale 1024 -> 4096, then a light unsharp mask + fine torus-safe noise
grain so the huge gradient areas do not look flat or blurry when the camera pans across them.
"""
from __future__ import annotations

import os
import shutil
import sys

try:
    import numpy as np
    from PIL import Image, ImageFilter
except Exception as exc:  # pragma: no cover
    print("make_4k_textures: Pillow and numpy are required:", exc)
    sys.exit(1)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GEN = os.path.join(ROOT, "assets", "generated")
SRC_1K = os.path.join(ROOT, "assets", "art_src", "backdrops", "1k")
NAMES = ["bg_nebula_a", "bg_nebula_b", "bg_nebula_c"]
TARGET = 4096


def ensure_master(name: str) -> str:
    os.makedirs(SRC_1K, exist_ok=True)
    master = os.path.join(SRC_1K, name + ".png")
    gen = os.path.join(GEN, name + ".png")
    # Keep an untouched 1K master the first time we run; if an earlier run already replaced the
    # generated file with a 4K version, the master is what we re-bake from.
    if not os.path.exists(master):
        shutil.copy2(gen, master)
    return master


def bake(name: str) -> None:
    master = ensure_master(name)
    img = Image.open(master).convert("RGBA")
    big = img.resize((TARGET, TARGET), Image.Resampling.LANCZOS)
    big = big.filter(ImageFilter.UnsharpMask(radius=3.0, percent=55, threshold=2))
    arr = np.asarray(big, dtype=np.float32) / 255.0
    # Seamless fine grain (small periodic-ish hash noise) to break up banding at 4K.
    rng = np.random.default_rng(abs(hash(name)) % (2 ** 32))
    grain = rng.normal(0.0, 0.008, (TARGET, TARGET, 1)).astype(np.float32)
    rgb = arr[..., :3]
    rgb = np.clip(rgb + grain, 0.0, 1.0)
    arr[..., :3] = rgb
    out = Image.fromarray(np.uint8(np.clip(arr, 0.0, 1.0) * 255.0), mode="RGBA")
    dst = os.path.join(GEN, name + ".png")
    out.save(dst, optimize=True)
    print("baked %s -> %dx%d (%.1f MB)" % (name, TARGET, TARGET, os.path.getsize(dst) / 1048576.0))


def main() -> None:
    for n in NAMES:
        bake(n)
    # Stars stay crisp pixel-art tiles; keep their 512px originals but record the decision.
    print("4K backdrop bake complete. Pixel-art atlases intentionally stay native resolution.")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Convert ACE Music V1 Flash masters into QUIETLOOM's seamless loop WAV contract.

Usage:
    python tools/ace_music_loops.py <ace_output_dir>

Expects menu.flac, space.flac, planet.flac and combat36.flac (generated with
`acemusic run ... --duration 36 --seed 1104` for combat, 36/40 s for the others)
and writes assets/audio/music_{menu,space,planet,combat}.wav:
  22,050 Hz mono 16-bit PCM, 32 s, equal-power crossfade loop, RIFF `smpl` forward loop.
Requires numpy, scipy, soundfile (the ACE environment has them).
"""
import os
import struct
import sys
from math import gcd

import numpy as np
import soundfile as sf
from scipy.signal import resample_poly

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DST = os.path.join(ROOT, "assets", "audio")
SR = 22050

SPECS = [
    # name, source file, target loop seconds, crossfade seconds
    ("menu", "menu.flac", 32.0, 4.0),
    ("space", "space.flac", 32.0, 3.0),
    ("planet", "planet.flac", 32.0, 3.0),
    ("combat", "combat36.flac", 32.0, 4.0),
]


def convert(src_dir: str) -> None:
    for name, src_name, target_s, xfade_s in SPECS:
        data, sr = sf.read(os.path.join(src_dir, src_name), dtype="float32", always_2d=True)
        mono = data.mean(axis=1)
        if sr != SR:
            g = gcd(SR, sr)
            mono = resample_poly(mono, SR // g, sr // g).astype(np.float32)
        x = int(xfade_s * SR)
        length = int(target_s * SR)
        if len(mono) < length + x:
            raise SystemExit(f"{src_name}: needs at least {target_s + xfade_s:.1f} s of audio")
        body = mono[:length].copy()
        tail = mono[length : length + x].copy()
        t = np.linspace(0.0, 1.0, x, endpoint=False, dtype=np.float32)
        body[:x] = body[:x] * np.sin(t * np.pi * 0.5) + tail * np.cos(t * np.pi * 0.5)
        peak = float(np.abs(body).max())
        if peak > 0.92:
            body *= 0.92 / peak
        pcm = np.clip(np.round(body * 32767.0), -32768, 32767).astype("<i2")
        out_wav = os.path.join(DST, f"music_{name}.wav")
        data_bytes = pcm.tobytes()
        fmt = struct.pack("<HHIIHH", 1, 1, SR, SR * 2, 2, 16)
        smpl = struct.pack("<13I", 0, 0, int(round(1e9 / SR)), 60, 0, 0, 0, 1, 0, 0, 0, 0, len(pcm))
        chunks = b"fmt " + struct.pack("<I", len(fmt)) + fmt
        chunks += b"data" + struct.pack("<I", len(data_bytes)) + data_bytes
        chunks += b"smpl" + struct.pack("<I", len(smpl)) + smpl
        with open(out_wav, "wb") as f:
            f.write(b"RIFF" + struct.pack("<I", 4 + len(chunks)) + b"WAVE" + chunks)
        print(name, "secs", round(length / SR, 2), "peak", round(float(np.abs(body).max()), 3))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    convert(sys.argv[1])

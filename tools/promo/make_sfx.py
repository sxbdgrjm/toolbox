#!/usr/bin/env python3
"""Toolbox promo — sound-design only (no music). Transitions / clicks / alarm chime."""
from pathlib import Path
import wave
import numpy as np

SR = 48000
DUR = 30.0
N = int(SR * DUR)
OUT = Path(__file__).resolve().parent / "sfx.wav"
rng = np.random.default_rng(11)

buf = np.zeros((N, 2), np.float32)


def add(sig, start, pan=0.0, gain=1.0):
    i = int(start * SR)
    if i >= N:
        return
    sig = sig[: N - i]
    a = (pan + 1) * np.pi / 4
    buf[i:i + len(sig), 0] += sig * np.cos(a) * gain
    buf[i:i + len(sig), 1] += sig * np.sin(a) * gain


def env_pow(n, attack, decay, sr=SR):
    e = np.ones(n, np.float32)
    a = max(1, min(n, int(attack * sr)))
    e[:a] = np.linspace(0, 1, a, dtype=np.float32) ** 2
    d = max(1, min(n, int(decay * sr)))
    e[-d:] *= np.linspace(1, 0, d, dtype=np.float32) ** 2
    return e


def whoosh(start, dur=0.75, amp=0.035, pan=-0.1):
    n = int(dur * SR)
    t = np.arange(n, dtype=np.float32) / SR
    noise = rng.normal(0, 1, n).astype(np.float32)
    # band-limited noise: difference of two moving averages
    k1 = np.ones(90, np.float32) / 90
    k2 = np.ones(420, np.float32) / 420
    low = np.convolve(noise, k1, mode="same")
    low2 = np.convolve(noise, k2, mode="same")
    out = (low - low2).astype(np.float32)
    env = np.clip(np.sin(np.linspace(0, np.pi, n, dtype=np.float32)), 0, None) ** 1.6
    add(out * env, start, pan, amp)
    # sub thump
    m = int(0.30 * SR)
    tt = np.arange(m, dtype=np.float32) / SR
    sub = np.sin(2 * np.pi * 58 * tt) * np.exp(-tt * 14)
    add(sub, start + 0.04, 0, amp * 0.55)


def click(start, amp=0.028, freq=1650.0, pan=0.0):
    n = int(0.075 * SR)
    t = np.arange(n, dtype=np.float32) / SR
    body = np.sin(2 * np.pi * freq * t) * np.exp(-t * 90)
    tick = rng.normal(0, 1, n).astype(np.float32) * np.exp(-t * 160) * 0.35
    add((body + tick).astype(np.float32), start, pan, amp)


def bell(start, freq=880.0, amp=0.075, pan=0.2, dur=1.5):
    n = int(dur * SR)
    t = np.arange(n, dtype=np.float32) / SR
    sig = np.zeros(n, np.float32)
    for ratio, w, decay in [(1.0, 1.0, 2.2), (2.01, 0.42, 3.6), (3.92, 0.16, 5.2), (5.4, 0.07, 7.0)]:
        sig += w * np.sin(2 * np.pi * freq * ratio * t) * np.exp(-t * decay)
    add(sig, start, pan, amp)
    add(sig * 0.18, start + 0.18, -pan, 1.0)


# intro / logo reveal
whoosh(0.45, 0.9, 0.028, -0.15)
click(0.95, 0.018, 2100, 0.0)

# summon keycaps + panel
whoosh(2.95, 0.8, 0.034, -0.2)
click(3.55, 0.030, 1500, -0.2)
click(3.72, 0.030, 1700, -0.1)
click(3.89, 0.030, 1900, 0.1)

# modules reveal ticks (quiet)
for i, t in enumerate([7.55, 8.0, 8.45, 8.9, 9.35, 9.8]):
    click(t, 0.013 + 0.001 * i, 2300 + i * 60, -0.15 + i * 0.05)

# timer transition
whoosh(11.95, 0.65, 0.030, 0.15)

# alarm popup
whoosh(16.35, 0.65, 0.030, 0.1)
bell(17.85, 880.0, 0.060, 0.2)
bell(18.15, 1320.0, 0.035, -0.2)

# themes
whoosh(20.75, 0.65, 0.028, 0.0)
for i, t in enumerate([21.5, 22.1, 22.7]):
    click(t, 0.012, 2100, -0.1 + i * 0.1)

# outro
whoosh(25.15, 0.8, 0.030, 0.0)
bell(28.4, 660.0, 0.030, 0.0, 1.0)

# master fades + normalize
t = np.arange(N, dtype=np.float32) / SR
buf *= np.minimum(t / 0.4, 1.0)[:, None] * np.minimum((DUR - t) / 1.6, 1.0)[:, None]
buf = np.tanh(buf * 1.1)
peak = float(np.max(np.abs(buf)))
buf *= (10 ** (-1.4 / 20)) / max(peak, 1e-6)

pcm = (np.clip(buf, -1, 1) * 32767).astype("<i2")
with wave.open(str(OUT), "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes(pcm.tobytes())
print("wrote", OUT, "duration", len(pcm) / SR, "peak", float(np.max(np.abs(buf))))

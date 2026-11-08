#!/usr/bin/env python3
"""Toolbox promo — 30s original ambient score (no third-party samples)."""
from pathlib import Path
import wave
import numpy as np

SR = 48000
DUR = 30.0
N = int(SR * DUR)
OUT = Path(__file__).resolve().parent / "score.wav"
rng = np.random.default_rng(20261108)


def env_ad(n, attack, decay, sr=SR):
    a = max(1, int(attack * sr))
    d = max(1, int(decay * sr))
    e = np.ones(n, np.float32)
    a = min(a, n)
    e[:a] = np.linspace(0, 1, a, dtype=np.float32) ** 2
    rel = np.linspace(1, 0, min(d, n), dtype=np.float32) ** 2
    if len(rel) < n:
        e[-len(rel):] *= rel
    else:
        e *= rel[-n:]
    return e


def pan_gains(pan):
    # pan -1..1 -> equal power
    a = (pan + 1) * np.pi / 4
    return np.cos(a), np.sin(a)


buf = np.zeros((N, 2), np.float32)


def add(sig, start, pan=0.0, gain=1.0):
    i = int(start * SR)
    if i >= N:
        return
    sig = sig[: N - i]
    gl, gr = pan_gains(pan)
    buf[i:i + len(sig), 0] += sig * gain * gl
    buf[i:i + len(sig), 1] += sig * gain * gr


def pad_note(freq, start, dur, amp, pan, attack=1.8, release=2.2):
    n = int(dur * SR)
    t = np.arange(n, dtype=np.float32) / SR
    sig = np.zeros(n, np.float32)
    # warm additive pad: fundamental + soft harmonics + slight detune
    for det, w in [(-0.0016, 0.40), (0.0, 0.52), (0.0019, 0.34)]:
        f = freq * (1 + det)
        sig += w * np.sin(2 * np.pi * f * t + 0.3 * np.sin(2 * np.pi * 0.11 * t))
        sig += 0.12 * w * np.sin(2 * np.pi * f * 2 * t)
        sig += 0.05 * w * np.sin(2 * np.pi * f * 3 * t)
    e = env_ad(n, attack, release)
    add(sig * e, start, pan, amp)


def pluck(freq, start, dur=2.4, amp=0.10, pan=0.0):
    n = int(dur * SR)
    t = np.arange(n, dtype=np.float32) / SR
    env = np.exp(-t * 2.4).astype(np.float32)
    env[: int(0.006 * SR)] *= np.linspace(0, 1, int(0.006 * SR), dtype=np.float32)
    sig = (
        np.sin(2 * np.pi * freq * t)
        + 0.36 * np.sin(2 * np.pi * freq * 2.003 * t) * np.exp(-t * 5)
        + 0.12 * np.sin(2 * np.pi * freq * 3.01 * t) * np.exp(-t * 8)
    ).astype(np.float32)
    add(sig * env, start, pan, amp)
    # single soft echo
    add(sig * env * 0.16, start + 0.27, -pan * 0.6, 1.0)


def sub_hit(start, freq=55.0, amp=0.16, dur=1.8):
    n = int(dur * SR)
    t = np.arange(n, dtype=np.float32) / SR
    sig = np.sin(2 * np.pi * freq * t) * np.exp(-t * 2.2)
    sig[: int(0.01 * SR)] *= np.linspace(0, 1, int(0.01 * SR), dtype=np.float32)
    add(sig, start, 0.0, amp)


def air(start, dur, amp=0.012):
    n = int(dur * SR)
    noise = rng.normal(0, 1, n).astype(np.float32)
    # cheap lowpass: moving average
    k = 220
    kernel = np.ones(k, np.float32) / k
    noise = np.convolve(noise, kernel, mode="same")
    t = np.arange(n, dtype=np.float32) / SR
    e = np.minimum(t / 1.5, 1.0) * np.minimum((dur - t) / 2.0, 1.0)
    add(noise * e.astype(np.float32), start, 0.0, amp)


# --- harmony: Am9 / Fmaj7 / Cmaj7 / G6 ---
chords = [
    (0.0, 7.6, [110.00, 130.81, 164.81, 196.00, 246.94]),   # A2 C3 E3 G3 B3
    (7.6, 7.5, [87.31, 110.00, 130.81, 164.81]),            # F2 A2 C3 E3
    (15.1, 7.4, [130.81, 164.81, 196.00, 246.94]),          # C3 E3 G3 B3
    (22.5, 7.5, [98.00, 123.47, 146.83, 164.81]),           # G2 B2 D3 E3
]
for idx, (start, dur, notes) in enumerate(chords):
    for j, f in enumerate(notes):
        pan = (j / max(1, len(notes) - 1) - 0.5) * 0.8
        pad_note(f, start - 0.4 if idx else 0.0, dur + 1.6, 0.055 - j * 0.004, pan,
                 attack=2.4 if idx == 0 else 1.2, release=2.8)

# intro high shimmer
pluck(1318.51, 1.15, 3.2, 0.028, -0.2)  # E6
pluck(987.77, 2.25, 2.8, 0.020, 0.25)   # B5

# summon / modules motif
motif = [
    (3.6, 440.00, -0.3), (4.4, 523.25, 0.25), (5.2, 659.25, -0.1),
    (6.2, 523.25, 0.3), (7.0, 880.00, 0.0),
    (8.0, 659.25, -0.25), (8.8, 783.99, 0.2), (9.6, 523.25, 0.1),
    (10.4, 659.25, -0.15), (11.2, 987.77, 0.25),
]
for start, f, pan in motif:
    pluck(f, start, 2.8, 0.055, pan)

# timer: sparse high notes
for start, f in [(12.7, 523.25), (13.9, 659.25), (15.1, 783.99), (16.0, 1046.50)]:
    pluck(f, start, 2.6, 0.045, 0.15)

# alarm: warm low pulse
for k, start in enumerate([17.0, 18.8, 20.6]):
    sub_hit(start, 55.0, 0.13 if k == 0 else 0.10)
    pluck(440.00, start + 0.18, 2.6, 0.040, 0.1)

# themes: lift
for start, f, pan in [(21.4, 659.25, -0.2), (22.0, 783.99, 0.2), (22.6, 987.77, -0.1),
                      (23.2, 1174.66, 0.15), (23.9, 1318.51, -0.15), (24.6, 1567.98, 0.1)]:
    pluck(f, start, 2.4, 0.042, pan)

# outro: resolve, airy
for start, f, pan in [(25.8, 440.00, 0.0), (26.6, 659.25, -0.2), (27.4, 880.00, 0.2), (28.2, 1318.51, 0.0)]:
    pluck(f, start, 3.2, 0.040, pan)

# air bed
for start, dur in [(0.0, 10.0), (9.0, 12.0), (20.0, 10.0)]:
    air(start, dur, 0.010)

# --- master ---
# gentle highpass (remove DC / rumble) via FFT
freqs = np.fft.rfftfreq(N, 1 / SR)
mask = 1 / (1 + (55 / np.maximum(freqs, 1)) ** 4)
for ch in range(2):
    spec = np.fft.rfft(buf[:, ch])
    spec *= mask
    buf[:, ch] = np.fft.irfft(spec, N).astype(np.float32)

# slow stereo width / movement
t = np.arange(N, dtype=np.float32) / SR
width = 0.92 + 0.08 * np.sin(2 * np.pi * t / 18.0)
buf[:, 0] *= width
buf[:, 1] *= (2 - width) * 0.5 + 0.5

# fade in/out
fade_in = np.minimum(t / 1.2, 1.0) ** 2
fade_out = np.minimum((DUR - t) / 2.8, 1.0) ** 2
buf *= fade_in[:, None] * fade_out[:, None]

# soft limit & normalize
buf = np.tanh(buf * 1.25) * 0.94
peak = float(np.max(np.abs(buf)))
buf *= (10 ** (-1.2 / 20)) / max(peak, 1e-6)
# tiny noise floor for organic feel
buf += rng.normal(0, 0.00018, buf.shape).astype(np.float32)

pcm = (np.clip(buf, -1, 1) * 32767).astype("<i2")
with wave.open(str(OUT), "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes(pcm.tobytes())

print("wrote", OUT, "seconds", len(pcm) / SR, "peak", float(np.max(np.abs(buf))))

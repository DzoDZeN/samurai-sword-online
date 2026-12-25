#!/usr/bin/env python3
"""Procedurally synthesises original sound effects for Samurai Sword Online.

Pure Python standard library, deterministic (fixed RNG seeds), 22.05 kHz 16-bit
mono WAV. Output: assets/audio/sfx/*.wav

Run from the repository root:  python tools/generate_sound_effects.py
"""
from __future__ import annotations

import math
import random
import struct
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "assets" / "audio" / "sfx"
SR = 22050
TAU = 2.0 * math.pi


def buffer(duration: float) -> list[float]:
    return [0.0] * int(SR * duration)


def mix(buf: list[float], start: float, duration: float, fn) -> None:
    """Adds fn(t, progress) * amplitude into buf starting at `start` seconds."""
    off = int(start * SR)
    n = int(duration * SR)
    for i in range(n):
        idx = off + i
        if 0 <= idx < len(buf):
            buf[idx] += fn(i / SR, i / max(1, n - 1))


def noise(rng: random.Random, buf: list[float], start: float, duration: float, fn) -> None:
    mix(buf, start, duration, lambda t, p: fn(t, p) * rng.uniform(-1.0, 1.0))


def bandpass_noise(rng: random.Random, buf: list[float], start: float, duration: float, center_fn, q: float, amp_fn) -> None:
    """State-variable band-pass filtered white noise with a moving centre."""
    low = 0.0
    band = 0.0
    q1 = 1.0 / max(q, 0.1)
    off = int(start * SR)
    n = int(duration * SR)
    for i in range(n):
        idx = off + i
        if idx < 0 or idx >= len(buf):
            continue
        t = i / SR
        p = i / max(1, n - 1)
        f = 2.0 * math.sin(math.pi * min(center_fn(t, p), SR * 0.45) / SR)
        sample = rng.uniform(-1.0, 1.0)
        low += f * band
        high = sample - low - q1 * band
        band += f * high
        buf[idx] += band * amp_fn(t, p)


def lowpass_noise(rng: random.Random, buf: list[float], start: float, duration: float, cutoff: float, amp_fn) -> None:
    rc = 1.0 / (TAU * cutoff)
    dt = 1.0 / SR
    a = dt / (rc + dt)
    prev = 0.0
    off = int(start * SR)
    n = int(duration * SR)
    for i in range(n):
        idx = off + i
        if idx < 0 or idx >= len(buf):
            continue
        prev += a * (rng.uniform(-1.0, 1.0) - prev)
        buf[idx] += prev * amp_fn(i / SR, i / max(1, n - 1))


def fade_edges(buf: list[float], fade_in: float = 0.002, fade_out: float = 0.012) -> None:
    n_in = min(len(buf), int(fade_in * SR))
    for i in range(n_in):
        buf[i] *= i / max(1, n_in)
    n_out = min(len(buf), int(fade_out * SR))
    for i in range(n_out):
        buf[len(buf) - 1 - i] *= i / max(1, n_out)


# Target RMS per effect (linear, 0..1). Loudness is matched by RMS rather than
# peak so a short click and a long gong do not sit at wildly different levels;
# the remaining level differences are trimmed in SfxManager.BASE_VOLUME_DB.
TARGET_RMS = {
    "ui_click": 0.085,
    "ui_hover": 0.032,
    "card_play": 0.085,
    "card_draw": 0.060,
    "sword_slash": 0.085,
    "parry_clang": 0.085,
    "wound": 0.100,
    "heal": 0.090,
    "honor": 0.085,
    "turn": 0.100,
    "gong": 0.040,
    "victory": 0.085,
    "defeat": 0.085,
    "error": 0.100,
}
# Ceiling for the normalised peak, leaving headroom for the per-sound mix gain
# applied at playback time.
PEAK_LIMIT = 0.55


def rms_level(buf: list[float]) -> float:
    if not buf:
        return 0.0
    return math.sqrt(sum(x * x for x in buf) / len(buf))


def normalize(buf: list[float], target_rms: float, peak_limit: float = PEAK_LIMIT) -> list[float]:
    level = rms_level(buf)
    top = max((abs(x) for x in buf), default=0.0)
    if level < 1e-6 or top < 1e-6:
        return buf
    k = target_rms / level
    if top * k > peak_limit:
        k = peak_limit / top
    return [x * k for x in buf]


def write_wav(path: Path, buf: list[float], target_rms: float) -> None:
    fade_edges(buf)
    data = normalize(buf, target_rms)
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(SR)
        frames = bytearray()
        for sample in data:
            v = int(max(-1.0, min(1.0, sample)) * 32767)
            frames += struct.pack("<h", v)
        wav.writeframes(bytes(frames))


# =============================================================================
# Individual effects
# =============================================================================

def sfx_ui_click() -> list[float]:
    rng = random.Random(101)
    buf = buffer(0.13)
    mix(buf, 0.0, 0.13, lambda t, p: 0.55 * math.sin(TAU * (1450.0 * t - 2600.0 * t * t)) * math.exp(-t * 46.0))
    noise(rng, buf, 0.0, 0.012, lambda t, p: 0.14 * math.exp(-t * 180.0))
    return buf


def sfx_ui_hover() -> list[float]:
    # Soft, low-mid "tock": a gently falling sine with a short attack and a
    # rounded decay. No bright high-frequency partials (they felt harsh).
    buf = buffer(0.095)

    def env(t: float) -> float:
        attack = min(1.0, t / 0.008)
        return attack * math.exp(-t * 34.0)

    mix(buf, 0.0, 0.095, lambda t, p: 0.62 * math.sin(TAU * (560.0 + 95.0 * math.exp(-t * 28.0)) * t) * env(t))
    mix(buf, 0.0, 0.095, lambda t, p: 0.16 * math.sin(TAU * (280.0 + 40.0 * math.exp(-t * 28.0)) * t) * env(t))
    return buf


def sfx_card_play() -> list[float]:
    rng = random.Random(202)
    buf = buffer(0.24)
    bandpass_noise(rng, buf, 0.0, 0.24, lambda t, p: 800.0 + 1900.0 * p, 1.1,
                   lambda t, p: 0.62 * math.sin(math.pi * min(1.0, p * 1.15)) ** 0.7 * math.exp(-t * 5.0))
    mix(buf, 0.0, 0.09, lambda t, p: 0.16 * math.sin(TAU * (170.0 * t - 500.0 * t * t)) * math.exp(-t * 34.0))
    return buf


def sfx_card_draw() -> list[float]:
    rng = random.Random(303)
    buf = buffer(0.18)
    bandpass_noise(rng, buf, 0.0, 0.18, lambda t, p: 1300.0 + 1900.0 * p, 1.4,
                   lambda t, p: 0.55 * math.sin(math.pi * p) ** 0.8)
    return buf


def sfx_sword_slash() -> list[float]:
    rng = random.Random(404)
    buf = buffer(0.6)
    bandpass_noise(rng, buf, 0.0, 0.3, lambda t, p: 900.0 + 3600.0 * math.sin(math.pi * min(1.0, p * 1.2)), 0.9,
                   lambda t, p: 0.75 * math.sin(math.pi * min(1.0, p * 1.15)) ** 0.6 * math.exp(-t * 3.5))
    for freq, amp, decay in ((1860.0, 0.17, 9.0), (2740.0, 0.13, 11.0), (3980.0, 0.1, 14.0), (5230.0, 0.06, 18.0)):
        mix(buf, 0.06, 0.52, lambda t, p, f=freq, a=amp, d=decay: a * math.sin(TAU * f * t) * math.exp(-t * d) * (1.0 + 0.15 * math.sin(TAU * 27.0 * t)))
    return buf


def sfx_parry_clang() -> list[float]:
    rng = random.Random(505)
    buf = buffer(0.65)
    partials = (
        (1318.5, 0.3, 7.5), (1975.5, 0.24, 9.0), (2637.0, 0.2, 11.0),
        (3520.0, 0.15, 13.5), (4698.6, 0.1, 17.0), (5920.0, 0.06, 21.0),
    )
    for freq, amp, decay in partials:
        mix(buf, 0.0, 0.62, lambda t, p, f=freq, a=amp, d=decay: a * math.sin(TAU * f * (1.0 + 0.0025 * math.sin(TAU * 31.0 * t)) * t) * math.exp(-t * d))
    noise(rng, buf, 0.0, 0.05, lambda t, p: 0.32 * math.exp(-t * 70.0))
    mix(buf, 0.0, 0.12, lambda t, p: 0.22 * math.sin(TAU * (420.0 * t - 900.0 * t * t)) * math.exp(-t * 36.0))
    return buf


def sfx_wound() -> list[float]:
    rng = random.Random(606)
    buf = buffer(0.32)
    mix(buf, 0.0, 0.32, lambda t, p: 0.85 * math.sin(TAU * (125.0 * math.exp(-t * 6.0) + 52.0) * t) * math.exp(-t * 15.0))
    lowpass_noise(rng, buf, 0.0, 0.18, 320.0, lambda t, p: 0.65 * math.exp(-t * 26.0))
    noise(rng, buf, 0.0, 0.02, lambda t, p: 0.2 * math.exp(-t * 120.0))
    return buf


def sfx_heal() -> list[float]:
    buf = buffer(0.6)
    for start, freq, amp in ((0.0, 523.25, 0.3), (0.07, 659.25, 0.28), (0.14, 783.99, 0.26)):
        mix(buf, start, 0.46, lambda t, p, f=freq, a=amp: a * (math.sin(TAU * f * t) + 0.28 * math.sin(TAU * 2.0 * f * t)) * math.sin(math.pi * min(1.0, t / 0.04 + 0.05)) * math.exp(-t * 5.2))
    return buf


def sfx_honor() -> list[float]:
    buf = buffer(0.5)
    for freq, amp, decay in ((1568.0, 0.3, 8.0), (2349.3, 0.16, 11.0), (3136.0, 0.08, 14.0)):
        mix(buf, 0.0, 0.48, lambda t, p, f=freq, a=amp, d=decay: a * math.sin(TAU * f * t) * math.exp(-t * d))
    return buf


def sfx_turn() -> list[float]:
    rng = random.Random(707)
    buf = buffer(0.3)
    mix(buf, 0.0, 0.3, lambda t, p: 0.75 * math.sin(TAU * (175.0 * math.exp(-t * 5.0) + 110.0) * t) * math.exp(-t * 20.0))
    mix(buf, 0.0, 0.18, lambda t, p: 0.22 * math.sin(TAU * 620.0 * t) * math.exp(-t * 38.0))
    lowpass_noise(rng, buf, 0.0, 0.06, 1400.0, lambda t, p: 0.25 * math.exp(-t * 55.0))
    return buf


def sfx_gong() -> list[float]:
    buf = buffer(1.6)
    for freq, amp, decay, beat in (
        (98.0, 0.36, 1.7, 0.5), (146.8, 0.24, 2.1, -0.7), (196.4, 0.17, 2.6, 0.9),
        (261.6, 0.11, 3.2, -1.1), (392.0, 0.07, 4.0, 1.3),
    ):
        mix(buf, 0.0, 1.58, lambda t, p, f=freq, a=amp, d=decay, b=beat: a * math.sin(math.pi * min(1.0, t / 0.025)) * math.exp(-t * d) * (math.sin(TAU * f * t) + 0.5 * math.sin(TAU * (f + b) * t)))
    return buf


def sfx_victory() -> list[float]:
    buf = buffer(1.3)
    notes = ((0.0, 293.66, 0.3), (0.15, 369.99, 0.28), (0.3, 440.0, 0.28), (0.46, 587.33, 0.32), (0.62, 440.0, 0.2), (0.62, 587.33, 0.22))
    for start, freq, amp in notes:
        mix(buf, start, 0.85, lambda t, p, f=freq, a=amp: a * (math.sin(TAU * f * t) + 0.32 * math.sin(TAU * 2.0 * f * t) + 0.12 * math.sin(TAU * 3.0 * f * t)) * math.sin(math.pi * min(1.0, t / 0.008 + 0.05)) * math.exp(-t * 4.2))
    return buf


def sfx_defeat() -> list[float]:
    buf = buffer(1.15)
    notes = ((0.0, 220.0, 0.3), (0.27, 174.61, 0.28), (0.55, 146.83, 0.32))
    for start, freq, amp in notes:
        mix(buf, start, 0.7, lambda t, p, f=freq, a=amp: a * (math.sin(TAU * f * t) + 0.35 * math.sin(TAU * 0.5 * f * t)) * math.sin(math.pi * min(1.0, t / 0.012 + 0.05)) * math.exp(-t * 3.2))
    mix(buf, 0.0, 1.12, lambda t, p: 0.16 * math.sin(TAU * 73.42 * t) * math.sin(math.pi * min(1.0, t / 0.08)) * math.exp(-t * 1.4))
    return buf


def sfx_error() -> list[float]:
    buf = buffer(0.28)
    for start in (0.0, 0.115):
        mix(buf, start, 0.15, lambda t, p: 0.55 * (math.sin(TAU * 196.0 * t) + 0.3 * math.sin(TAU * 392.0 * t) + 0.15 * math.sin(TAU * 588.0 * t)) * math.exp(-t * 30.0))
    return buf


SOUNDS = {
    "ui_click": sfx_ui_click,
    "ui_hover": sfx_ui_hover,
    "card_play": sfx_card_play,
    "card_draw": sfx_card_draw,
    "sword_slash": sfx_sword_slash,
    "parry_clang": sfx_parry_clang,
    "wound": sfx_wound,
    "heal": sfx_heal,
    "honor": sfx_honor,
    "turn": sfx_turn,
    "gong": sfx_gong,
    "victory": sfx_victory,
    "defeat": sfx_defeat,
    "error": sfx_error,
}


def main() -> int:
    for name, fn in SOUNDS.items():
        write_wav(OUT_DIR / f"{name}.wav", fn(), TARGET_RMS[name])
    print(f"Generated {len(SOUNDS)} sound effects -> {OUT_DIR}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""Generates warm brass coin pusher sound effects as 16-bit mono WAV files."""

import math
import random
import struct
import wave

RATE = 44100


def write_wav(path: str, samples: list[float]) -> None:
    with wave.open(path, "w") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        frames = bytearray()
        for s in samples:
            v = int(max(-1.0, min(1.0, s)) * 0.85 * 32767)
            frames += struct.pack("<h", v)
        f.writeframes(frames)


def clink() -> list[float]:
    """Warm, brief brass-on-brass peg or coin ping with soft attack."""
    rng = random.Random(7)
    dur = 0.14
    n = int(RATE * dur)
    partials = [
        (1780.0, 0.50, 42.0),
        (2840.0, 0.30, 56.0),
        (4320.0, 0.14, 78.0),
    ]
    out = []
    for i in range(n):
        t = i / RATE
        attack = min(1.0, t / 0.0025)
        s = 0.0
        for freq, amp, decay in partials:
            s += amp * math.sin(2.0 * math.pi * freq * t) * math.exp(-decay * t)
        if t < 0.005:
            s += rng.uniform(-0.35, 0.35) * (1.0 - t / 0.005)
        out.append(s * attack * 0.52)
    return out


def launch() -> list[float]:
    """Tactile mechanical spring-plunger snap with a soft warm brass thump."""
    rng = random.Random(19)
    dur = 0.18
    n = int(RATE * dur)
    out = []
    phase = 0.0
    for i in range(n):
        t = i / RATE
        # Soft low brass thump dropping slightly in pitch
        freq = 190.0 * math.exp(-12.0 * t) + 75.0
        phase += 2.0 * math.pi * freq / RATE
        thump = math.sin(phase) * math.exp(-26.0 * t) * 0.65
        # Subtle spring ring
        spring = math.sin(2.0 * math.pi * 620.0 * t) * math.exp(-30.0 * t) * 0.18
        # Short mechanical release click
        click = rng.uniform(-0.4, 0.4) * math.exp(-260.0 * t) if t < 0.025 else 0.0
        attack = min(1.0, t / 0.002)
        out.append((thump + spring + click) * attack * 0.85)
    return out


def bell() -> list[float]:
    """Warm resonant brass parlor bell chime."""
    dur = 0.72
    n = int(RATE * dur)
    partials = [
        (880.0, 0.55, 5.2),
        (1764.0, 0.25, 7.5),
        (2648.0, 0.16, 11.0),
        (3540.0, 0.08, 16.0),
    ]
    out = []
    for i in range(n):
        t = i / RATE
        attack = min(1.0, t / 0.004)
        s = 0.0
        for freq, amp, decay in partials:
            s += amp * math.sin(2.0 * math.pi * freq * t) * math.exp(-decay * t)
        out.append(s * attack * 0.58)
    return out


def gate() -> list[float]:
    """Pleasant warm two-tone wooden/brass marimba chime for the bonus gate."""
    notes = [(659.25, 0.0, 0.34, 0.46), (987.77, 0.075, 0.44, 0.42)]
    out: list[float] = []
    for freq, start, dur, amp in notes:
        n = int(RATE * dur)
        for i in range(n):
            t = i / RATE
            attack = min(1.0, t / 0.005)
            body = math.sin(2.0 * math.pi * freq * t) * math.exp(-11.0 * t)
            overtone = 0.28 * math.sin(2.0 * math.pi * freq * 3.0 * t) * math.exp(-28.0 * t)
            idx = int(start * RATE) + i
            while len(out) <= idx:
                out.append(0.0)
            out[idx] += amp * attack * (body + overtone)
    return out


def payout() -> list[float]:
    """Warm ascending brass coin-in-tray ding."""
    notes = [(783.99, 0.0, 0.26, 0.38), (1174.66, 0.07, 0.36, 0.34)]
    out: list[float] = []
    for freq, start, dur, amp in notes:
        n = int(RATE * dur)
        for i in range(n):
            t = i / RATE
            attack = min(1.0, t / 0.004)
            body = math.sin(2.0 * math.pi * freq * t) * math.exp(-14.0 * t)
            shimmer = 0.22 * math.sin(2.0 * math.pi * freq * 2.0 * t) * math.exp(-22.0 * t)
            idx = int(start * RATE) + i
            while len(out) <= idx:
                out.append(0.0)
            out[idx] += amp * attack * (body + shimmer)
    return out


def jackpot() -> list[float]:
    """Rich warm 4-note brass/chime arpeggio for jackpot and bell shower."""
    notes = [
        (587.33, 0.00, 0.55, 0.32),
        (739.99, 0.07, 0.55, 0.30),
        (880.00, 0.14, 0.58, 0.32),
        (1174.66, 0.21, 0.72, 0.36),
    ]
    out: list[float] = []
    for freq, start, dur, amp in notes:
        n = int(RATE * dur)
        for i in range(n):
            t = i / RATE
            attack = min(1.0, t / 0.005)
            body = math.sin(2.0 * math.pi * freq * t) * math.exp(-6.5 * t)
            over = 0.26 * math.sin(2.0 * math.pi * freq * 2.0 * t) * math.exp(-12.0 * t)
            idx = int(start * RATE) + i
            while len(out) <= idx:
                out.append(0.0)
            out[idx] += amp * attack * (body + over)
    return out


def drain() -> list[float]:
    """Gentle, low hollow wood/brass descending clunk-thud for the out pocket."""
    notes = [(220.0, 0.0, 0.18, 0.48), (146.83, 0.075, 0.24, 0.44)]
    out: list[float] = []
    for freq, start, dur, amp in notes:
        n = int(RATE * dur)
        for i in range(n):
            t = i / RATE
            attack = min(1.0, t / 0.004)
            pitch = freq * (1.0 - 0.18 * min(1.0, t / dur))
            body = math.sin(2.0 * math.pi * pitch * t) * math.exp(-16.0 * t)
            wood = 0.22 * math.sin(2.0 * math.pi * pitch * 2.1 * t) * math.exp(-32.0 * t)
            idx = int(start * RATE) + i
            while len(out) <= idx:
                out.append(0.0)
            out[idx] += amp * attack * (body + wood)
    return out


if __name__ == "__main__":
    files = {
        "sounds/clink.wav": clink(),
        "sounds/launch.wav": launch(),
        "sounds/bell.wav": bell(),
        "sounds/gate.wav": gate(),
        "sounds/payout.wav": payout(),
        "sounds/jackpot.wav": jackpot(),
        "sounds/drain.wav": drain(),
    }
    for path, samples in files.items():
        write_wav(path, samples)
    print("wrote " + " ".join(files.keys()))

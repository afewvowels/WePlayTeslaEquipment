"""Procedural electrical discharge: a roaring, grating, popping wall of static.

Modelled on measurements of a reference recording (energy mostly 4-16 kHz, ~16 big pops per
second over dense fine crackle, ~80 Hz grating flutter, a faint buried hum, slow swells, heavy
compression). Everything is unpitched noise except the quiet hum, so nothing reads as a note.

Usage: make_discharge.py out_dir [seed]
Writes: tesla-fire-N.wav (one shot), tesla-jump-N.wav (chain jump), roar-9s.wav (continuous A/B)
"""
import os
import sys
import wave

import numpy as np
from scipy.signal import butter, sosfilt

SR = 44100
out = sys.argv[1]
seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
os.makedirs(out, exist_ok=True)

# Character (tuned against the reference)
HISS_BANDS = [            # (low Hz, high Hz, gain): shapes the noise spectrum
    (250, 1000, 0.32),
    (1000, 2000, 0.48),
    (2000, 4000, 0.75),
    (4000, 8000, 1.7),
    (8000, 15000, 0.55),
    (15000, 20000, 0.04),
]
GRATE_HZ = 80             # flutter rate of the grating
GRATE_DEPTH = 0.75
POPS_PER_S = 16           # big static pops
POP_GAIN = 5.5            # pop peak relative to the roar's RMS
CRACKLE_PER_S = 2500      # fine static
CRACKLE_GAIN = 1.2
HUM_HZ = 236              # buried hum, with overtones at ~473 and ~710 Hz
HUM_LEVEL = 0.26
SWELL_DEPTH = 0.22        # slow loudness swells
DRIVE = 1.0               # soft-clip compression
SIZZLE_BAND = (7000, 12000)   # intermittent high static
SIZZLE_ON_MS = (8, 45)        # each burst lasts this long
SIZZLE_OFF_MS = (15, 120)     # gaps between bursts
SIZZLE_GAIN = 1.1


def sos(kind, f, order=4):
    return butter(order, f, btype=kind, fs=SR, output="sos")


def shaped_noise(rng, n):
    w = rng.normal(0, 1, n)
    x = np.zeros(n)
    for lo, hi, g in HISS_BANDS:
        x += sosfilt(sos("band", [lo, min(hi, SR / 2 - 100)]), w) * g
    return x


def smooth_random(rng, n, rate_hz):
    """Slowly wandering random curve, mean 0, roughly unit spread."""
    k = max(2, int(n / SR * rate_hz) + 2)
    pts = rng.normal(0, 1, k)
    return np.interp(np.linspace(0, k - 1, n), np.arange(k), pts)


def grating(rng, n):
    """Rectified, jittery ~80 Hz flutter: the rasp of an arc."""
    # A new random period for every cycle: a ragged rasp. A smooth drift in rate is heard as a
    # sliding pitch ("wooo"), so there's none.
    periods = []
    total = 0
    while total < n:
        p = int(SR / (GRATE_HZ * rng.uniform(0.75, 1.3)))
        periods.append(p)
        total += p
    wave_ = np.concatenate([np.abs(np.sin(np.pi * np.arange(p) / p)) ** 0.6 for p in periods])[:n]
    wave_ += 0.25 * rng.normal(0, 1, n) * (wave_ > 0.7)      # ragged peaks
    return 1 - GRATE_DEPTH + GRATE_DEPTH * np.clip(wave_, 0, 1.3)


def crackle(rng, n, per_s, gain):
    """Fine static: sparse broadband impulses, a few samples long, no ringing."""
    x = np.zeros(n)
    count = rng.poisson(per_s * n / SR)
    pos = rng.integers(0, n - 4, count)
    amp = rng.uniform(0.2, 1, count) * rng.choice([-1, 1], count)
    for k, a in enumerate((1.0, -0.6, 0.3)):                 # tiny broadband blip
        np.add.at(x, pos + k, amp * a)
    return sosfilt(sos("high", 1200), x) * gain


def pops(rng, n, per_s, level):
    """Big static pops: short noise bursts (1-5 ms) with a fast decay, no pitch."""
    x = np.zeros(n)
    count = rng.poisson(per_s * n / SR)
    for p in rng.integers(0, n, count):
        length = int(rng.uniform(0.001, 0.005) * SR)
        burst = rng.normal(0, 1, length) * np.exp(-np.arange(length) / (length / 3))
        end = min(n, p + length)
        x[p:end] += burst[:end - p] * rng.uniform(0.5, 1.0) * rng.choice([-1, 1])
    x = sosfilt(sos("high", 800), x)
    return x * level


def sizzle(rng, n):
    """Intermittent high static: bursts of bright hiss that snap on and off at random."""
    gate = np.zeros(n)
    i = int(rng.uniform(0, SIZZLE_OFF_MS[1]) * SR / 1000)
    while i < n:
        on = int(rng.uniform(*SIZZLE_ON_MS) * SR / 1000)
        gate[i:i + on] = rng.uniform(0.5, 1.0)
        i += on + int(rng.uniform(*SIZZLE_OFF_MS) * SR / 1000)
    gate = sosfilt(sos("low", 600, 2), gate)                   # tiny edges, still snappy
    hiss = sosfilt(sos("band", list(SIZZLE_BAND)), rng.normal(0, 1, n))
    hiss /= rms(hiss)
    return hiss * gate * SIZZLE_GAIN


def hum(rng, n):
    """Quiet, rough harmonic hum, jittered and noisy so it never sings."""
    drift = 1 + 0.03 * smooth_random(rng, n, 90)          # fast jitter only: no audible glide
    phase = np.cumsum(HUM_HZ * drift) / SR
    saw = 2 * (phase % 1) - 1
    # amplitude ripped up by fast noise, so the hum is a rough growl rather than a tone
    grit = sosfilt(sos("low", 400), rng.normal(0, 1, n))
    rough = np.tanh(saw * 4) * (0.4 + 1.6 * np.abs(grit) / (rms(grit)))
    return sosfilt(sos("band", [200, 1200]), rough)


def rms(x):
    return np.sqrt(np.mean(x ** 2)) + 1e-12


def roar(rng, n, swell=True):
    """The sustained discharge, before any shot envelope."""
    base = shaped_noise(rng, n)
    base /= rms(base)
    body = base * grating(rng, n)
    body += crackle(rng, n, CRACKLE_PER_S, CRACKLE_GAIN)
    h = hum(rng, n)
    body += h / rms(h) * HUM_LEVEL
    if swell:
        body *= 1 + SWELL_DEPTH * smooth_random(rng, n, 2.5)
    body += sizzle(rng, n)
    body += pops(rng, n, POPS_PER_S, POP_GAIN)
    return body


def master(x, peak=0.9):
    x = np.tanh(x / rms(x) * 0.18 * DRIVE)                   # compress like the reference
    return x * (peak / np.max(np.abs(x)))


def envelope(n, hold_s, release_s, impact_s=0.035, impact=1.0, body=0.82):
    """0 to 100 instantly: full-level impact, settles to a flat body, then a fast cut."""
    t = np.arange(n) / SR
    e = np.where(t < impact_s, impact, body)
    e = np.where((t >= impact_s) & (t < impact_s + 0.015),
                 impact + (body - impact) * (t - impact_s) / 0.015, e)
    tail = np.clip(1 - (t - hold_s) / release_s, 0, 1)
    e = e * tail
    e[:int(0.0003 * SR)] *= np.linspace(0, 1, int(0.0003 * SR))  # 0.3 ms: just enough to avoid a click
    return e


THUMP_GAIN = 2.2          # low-end punch at the strike
THUMP_MS = 80


def thump(rng, n):
    """Deep discharge: a short burst of low-passed noise. Unpitched, so it punches without
    turning into a note."""
    k = min(n, int(THUMP_MS / 1000 * SR))
    burst = sosfilt(sos("band", [40, 150], 2), rng.normal(0, 1, k + 2000))[2000:]  # skip filter start-up
    burst *= np.exp(-np.arange(k) / (k / 3.5))
    out = np.zeros(n)
    out[:k] = burst / rms(burst) * THUMP_GAIN
    return out


BASE = dict(GRATE_HZ=GRATE_HZ, HUM_HZ=HUM_HZ, SIZZLE_GAIN=SIZZLE_GAIN, CRACKLE_PER_S=CRACKLE_PER_S,
            POPS_PER_S=POPS_PER_S, HISS_BANDS=[tuple(b) for b in HISS_BANDS])


def vary(rng):
    """Give this shot its own character: grating rate, hum pitch, sizzle, crackle, pops and
    brightness all shift a little, so repeated shots never sound identical."""
    g = globals()
    g["GRATE_HZ"] = BASE["GRATE_HZ"] * rng.uniform(0.85, 1.18)
    g["HUM_HZ"] = BASE["HUM_HZ"] * rng.uniform(0.9, 1.1)
    g["SIZZLE_GAIN"] = BASE["SIZZLE_GAIN"] * rng.uniform(0.7, 1.3)
    g["CRACKLE_PER_S"] = BASE["CRACKLE_PER_S"] * rng.uniform(0.75, 1.3)
    g["POPS_PER_S"] = BASE["POPS_PER_S"] * rng.uniform(0.8, 1.3)
    tilt = rng.uniform(0.85, 1.15)          # brighter or darker
    g["HISS_BANDS"] = [(lo, hi, gain * (tilt if lo >= 8000 else 1 / tilt if lo < 2000 else 1))
                       for lo, hi, gain in BASE["HISS_BANDS"]]


def shot(rng, length, hold, release, snap_pops, gain=1.0):
    vary(rng)
    n = int(length * SR)
    x = roar(rng, n, swell=False)
    # the strike: a harsh broadband blast plus a cluster of pops in the first few milliseconds
    k = int(0.035 * SR)
    blast = sosfilt(sos("high", 900), rng.normal(0, 1, k)) * np.exp(-np.arange(k) / (0.02 * SR))
    x[:k] += blast / rms(blast) * 1.6
    head = pops(rng, k, snap_pops / 0.035, POP_GAIN * 1.4)
    x[:k] += head
    x += thump(rng, n)
    x = master(x) * envelope(n, hold, release) * gain
    return x


# --- Charge-up shots ------------------------------------------------------------------------
# Built like the reference's zaps: the LOWS (hum + low rumble) charge up in ragged steps at a
# constant pitch, the strike releases them, and they drop out until they charge again. The highs
# (hiss, grating, static, sizzle) carry on throughout. In game each shot is one equipment
# cooldown long, so the end of one shot's charge-up leads straight into the next shot's strike.
CHARGE_LOW_PEAK = 1.55     # lows at the top of the charge, relative to their normal level
DISCHARGED_LOW = 0.25      # lows right after a strike
CHARGE_STEP_MS = (18, 45)  # the charge climbs in uneven steps this long
LULL = 0.55                # static density dip shortly before the strike (calm before it hits)


def step_curve(rng, n, start_s, start, end):
    """Ragged, stair-stepped rise from `start` to `end` between start_s and the end: each step
    holds for a random time and lands a little above or below the line, so it ratchets up
    instead of swelling smoothly. Constant pitch: only loudness and density change."""
    curve = np.full(n, start)
    i = int(start_s * SR)
    span = max(1, n - i)
    while i < n:
        k = int(rng.uniform(*CHARGE_STEP_MS) * SR / 1000)
        frac = (i + k / 2 - start_s * SR) / span
        level = start + (end - start) * np.clip(frac, 0, 1) ** 1.6
        curve[i:i + k] = level * rng.uniform(0.85, 1.15)
        i += k
    return sosfilt(sos("low", 120, 2), curve)  # round the step edges a touch (no clicks)


def low_layer(rng, n):
    """Hum plus low rumble: the part of the sound that charges and discharges."""
    h = hum(rng, n)
    rumble = sosfilt(sos("band", [150, 1500]), rng.normal(0, 1, n))
    return h / rms(h) * HUM_LEVEL * 1.6 + rumble / rms(rumble) * 0.35


def high_layer(rng, n):
    base = shaped_noise(rng, n)
    base /= rms(base)
    x = base * grating(rng, n) + crackle(rng, n, CRACKLE_PER_S, CRACKLE_GAIN) + sizzle(rng, n)
    return x


def charged_shot(rng, length=1.0, discharged_s=0.22, charge_from_s=0.3, gain=1.0):
    vary(rng)
    n = int(length * SR)
    t = np.arange(n) / SR
    # lows: spent right after the strike, then charge up in steps toward the next one
    low_env = step_curve(rng, n, charge_from_s, DISCHARGED_LOW, CHARGE_LOW_PEAK)
    low_env[:int(discharged_s * SR)] = DISCHARGED_LOW
    # static: steady, with a short lull ~250 ms before the end, then it crackles back up
    lull = 1 - (1 - LULL) * np.exp(-((t - (length - 0.25)) / 0.06) ** 2)
    hi = high_layer(rng, n) * lull
    lo = low_layer(rng, n) * low_env
    x = hi + lo
    # the strike at the start: blast, pop cluster and low thump
    k = int(0.035 * SR)
    blast = sosfilt(sos("high", 900), rng.normal(0, 1, k)) * np.exp(-np.arange(k) / (0.02 * SR))
    x[:k] += blast / rms(blast) * 1.6
    x[:k] += pops(rng, k, 6 / 0.035, POP_GAIN * 1.4)
    x += thump(rng, n)
    # crackle thickens over the last 150 ms of the charge
    tail = int(0.15 * SR)
    x[-tail:] += pops(rng, tail, POPS_PER_S * 3, POP_GAIN * 0.6)
    x += pops(rng, n, POPS_PER_S, POP_GAIN)
    x = master(x)
    # instant on; only a 20 ms fade at the very end so a last shot doesn't click
    x[:int(0.0003 * SR)] *= np.linspace(0, 1, int(0.0003 * SR))
    f = int(0.02 * SR)
    x[-f:] *= np.linspace(1, 0, f)
    return x * gain


def write_wav(name, x):
    data = (np.clip(x, -1, 1) * 32767).astype(np.int16)
    with wave.open(os.path.join(out, name), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data.tobytes())


rng = np.random.default_rng(seed)
# Main shot: the equipment fires once a second and the bolt lasts a second, so each shot is a
# ~1.1 s roar that overlaps the next one: steady fire becomes one continuous discharge.
for v in range(1, 6):
    length = rng.uniform(0.95, 1.2)
    write_wav(f"tesla-fire-{v}.wav", shot(rng, length, length - rng.uniform(0.12, 0.2), rng.uniform(0.12, 0.2), 6))
# Chain jumps: short bursts of the same texture (jumps last 30 ticks).
for v in range(1, 9):
    length = rng.uniform(0.3, 0.48)
    write_wav(f"tesla-jump-{v}.wav", shot(rng, length, length - 0.08, 0.08, 3, gain=0.8))
# Charge-up shots: exactly one cooldown (60 ticks = 1.0 s) long, so they chain seamlessly.
for v in range(1, 9):
    write_wav(f"tesla-charge-{v}.wav", charged_shot(rng, 1.0))
# A continuous 9 s roar for A/B against the reference.
n = int(9.4 * SR)
globals().update({k: (list(v) if k == "HISS_BANDS" else v) for k, v in BASE.items()})
write_wav("roar-9s.wav", master(roar(rng, n)))
print("written to", out)

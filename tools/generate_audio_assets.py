"""Generate the original ARENA ZERO audio assets using procedural synthesis.

Requires Python 3 and NumPy. Run from the project root:
    python tools/generate_audio_assets.py
The game itself only needs the generated WAV files; NumPy is not a runtime dependency.
"""
from __future__ import annotations

import math
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1] / "godot" / "audio"
SFX = ROOT / "sfx"
SR = 22050


def write_wav(path: Path, samples: np.ndarray, sample_rate: int = SR) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    audio = np.asarray(samples, dtype=np.float64)
    if audio.ndim == 1:
        audio = np.column_stack((audio, audio))
    audio = np.clip(audio, -0.98, 0.98)
    pcm = (audio * 32767.0).astype("<i2")
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(2)
        wav.setsampwidth(2)
        wav.setframerate(sample_rate)
        wav.writeframes(pcm.tobytes())


def smooth_noise(rng: np.random.Generator, count: int, cutoff: float) -> np.ndarray:
    """Simple one-pole low-pass noise, stable and dependency-free."""
    raw = rng.normal(0.0, 1.0, count)
    out = np.zeros(count, dtype=np.float64)
    alpha = max(0.001, min(0.99, cutoff))
    for i in range(1, count):
        out[i] = out[i - 1] + alpha * (raw[i] - out[i - 1])
    peak = np.max(np.abs(out)) or 1.0
    return out / peak


def envelope(t: np.ndarray, attack: float, decay: float) -> np.ndarray:
    return np.minimum(1.0, t / max(attack, 1e-4)) * np.exp(-t / max(decay, 1e-4))


def create_music() -> None:
    duration = 24.0
    count = int(SR * duration)
    t = np.arange(count, dtype=np.float64) / SR
    rng = np.random.default_rng(24024)

    # Original atmospheric electronic score in a minor-key progression.
    progression = [
        (65.406, 77.782, 98.000),       # C minor colour
        (51.913, 65.406, 77.782),       # Ab colour
        (58.270, 73.416, 87.307),       # Bb colour
        (43.654, 65.406, 77.782),       # F minor colour
    ]
    music = np.zeros(count, dtype=np.float64)
    section = 6.0
    for idx, chord in enumerate(progression):
        start = idx * section
        mask = (t >= start) & (t < start + section)
        local = t[mask] - start
        slow_breath = 0.76 + 0.24 * np.sin(2 * np.pi * local / 6.0 - math.pi / 2)
        pad = np.zeros(local.size, dtype=np.float64)
        for n, freq in enumerate(chord):
            phase = n * 0.7 + idx * 0.31
            pad += 0.11 * np.sin(2 * np.pi * freq * local + phase)
            pad += 0.038 * np.sin(2 * np.pi * (freq * 2.003) * local + phase * 0.6)
        music[mask] += pad * slow_breath

    # Gentle pulsing low end, four bars repeated around the loop.
    bass_notes = [32.703, 25.957, 29.135, 21.827]
    for beat in np.arange(0.0, duration, 1.5):
        block = int(beat // section) % 4
        start_i = int(beat * SR)
        length = min(int(0.85 * SR), count - start_i)
        if length <= 0:
            continue
        tt = np.arange(length) / SR
        env = np.exp(-tt * 3.4) * (0.5 + 0.5 * np.cos(np.pi * tt / 0.85))
        f = bass_notes[block]
        music[start_i:start_i + length] += 0.20 * np.sin(2 * np.pi * f * tt) * env

    # A quiet arpeggio gives the loop a sense of forward movement without clutter.
    scale = [130.813, 155.563, 196.0, 233.082, 196.0, 155.563]
    for step, beat in enumerate(np.arange(0.0, duration, 0.5)):
        start_i = int(beat * SR)
        length = min(int(0.34 * SR), count - start_i)
        tt = np.arange(length) / SR
        f = scale[step % len(scale)] * (1.0 if step // 12 in (0, 2) else 0.89)
        env = np.exp(-tt * 7.5) * np.minimum(1.0, tt / 0.012)
        pluck = np.sin(2 * np.pi * f * tt) + 0.23 * np.sin(2 * np.pi * f * 2.01 * tt)
        music[start_i:start_i + length] += 0.075 * pluck * env

    # Very soft noise accents, all deterministic and aligned with the loop grid.
    noise = smooth_noise(rng, count, 0.42)
    for beat in np.arange(0.0, duration, 3.0):
        start_i = int(beat * SR)
        length = min(int(0.16 * SR), count - start_i)
        tt = np.arange(length) / SR
        music[start_i:start_i + length] += noise[start_i:start_i + length] * np.exp(-tt * 29.0) * 0.018

    # Crossfade the loop boundary so the last buffer joins the first smoothly.
    fade = int(0.35 * SR)
    if fade > 1:
        tail = music[-fade:].copy()
        head = music[:fade].copy()
        blend = np.linspace(0.0, 1.0, fade, endpoint=False)
        music[-fade:] = tail * (1.0 - blend) + head * blend
        music[:fade] = head * (1.0 - blend) + tail * blend
    # The loop boundary is softened to zero at both ends to prevent a click
    # if the output device starts the next buffer exactly at the loop point.
    edge = int(0.08 * SR)
    edge_in = 0.5 - 0.5 * np.cos(np.linspace(0.0, np.pi, edge))
    music[:edge] *= edge_in
    music[-edge:] *= edge_in[::-1]

    peak = np.max(np.abs(music)) or 1.0
    music = music / peak * 0.42
    # Slight stereo width; mono-compatible centre remains dominant.
    left = music * (0.94 + 0.04 * np.sin(2 * np.pi * t / 12.0))
    right = music * (0.94 + 0.04 * np.sin(2 * np.pi * t / 12.0 + 1.2))
    write_wav(ROOT / "music_loop.wav", np.column_stack((left, right)))


def create_shot() -> None:
    duration = 0.16
    t = np.arange(int(SR * duration)) / SR
    rng = np.random.default_rng(1)
    noise = smooth_noise(rng, t.size, 0.28)
    sweep = np.sin(2 * np.pi * (180.0 * t - 440.0 * t**2))
    env = np.exp(-t * 25.0) * np.minimum(1.0, t / 0.003)
    audio = (0.36 * sweep + 0.20 * noise) * env
    write_wav(SFX / "shot.wav", audio)


def create_hit() -> None:
    duration = 0.22
    t = np.arange(int(SR * duration)) / SR
    rng = np.random.default_rng(2)
    noise = smooth_noise(rng, t.size, 0.55)
    env = np.exp(-t * 22.0) * np.minimum(1.0, t / 0.0015)
    metal = np.sin(2 * np.pi * 620.0 * t) + 0.48 * np.sin(2 * np.pi * 930.0 * t)
    audio = (0.20 * metal + 0.19 * noise) * env
    write_wav(SFX / "hit.wav", audio)


def create_elimination() -> None:
    duration = 0.52
    t = np.arange(int(SR * duration)) / SR
    rng = np.random.default_rng(3)
    noise = smooth_noise(rng, t.size, 0.15)
    freq = 100.0 - 52.0 * (t / duration)
    phase = 2 * np.pi * np.cumsum(freq) / SR
    boom = np.sin(phase) + 0.28 * np.sin(phase * 1.97)
    env = np.exp(-t * 7.2) * np.minimum(1.0, t / 0.004)
    audio = (0.46 * boom + 0.14 * noise) * env
    write_wav(SFX / "elimination.wav", audio)


def create_event() -> None:
    duration = 0.78
    t = np.arange(int(SR * duration)) / SR
    audio = np.zeros_like(t)
    for i, (freq, start) in enumerate([(440.0, 0.02), (587.33, 0.18), (783.99, 0.36)]):
        local = np.maximum(0.0, t - start)
        env = np.where(t >= start, np.exp(-local * 5.5), 0.0)
        audio += (0.20 / (i + 1) ** 0.2) * np.sin(2 * np.pi * freq * local) * env
    write_wav(SFX / "event.wav", audio)


def create_click() -> None:
    duration = 0.075
    t = np.arange(int(SR * duration)) / SR
    rng = np.random.default_rng(4)
    noise = smooth_noise(rng, t.size, 0.72)
    tone = np.sin(2 * np.pi * 1450.0 * t)
    env = np.exp(-t * 75.0) * np.minimum(1.0, t / 0.001)
    write_wav(SFX / "ui_click.wav", (0.16 * tone + 0.12 * noise) * env)


def create_respawn() -> None:
    duration = 0.34
    t = np.arange(int(SR * duration)) / SR
    freq = 260.0 + 460.0 * (t / duration)
    phase = 2 * np.pi * np.cumsum(freq) / SR
    env = np.sin(np.pi * np.clip(t / duration, 0.0, 1.0)) ** 1.5
    audio = 0.19 * np.sin(phase) * env
    write_wav(SFX / "respawn.wav", audio)


def create_orbital() -> None:
    duration = 0.9
    t = np.arange(int(SR * duration)) / SR
    rng = np.random.default_rng(5)
    noise = smooth_noise(rng, t.size, 0.12)
    freq = 66.0 - 38.0 * (t / duration)
    phase = 2 * np.pi * np.cumsum(freq) / SR
    env = np.exp(-t * 4.8) * np.minimum(1.0, t / 0.003)
    audio = (0.58 * np.sin(phase) + 0.17 * noise) * env
    write_wav(SFX / "orbital.wav", audio)


if __name__ == "__main__":
    ROOT.mkdir(parents=True, exist_ok=True)
    SFX.mkdir(parents=True, exist_ok=True)
    create_music()
    create_shot()
    create_hit()
    create_elimination()
    create_event()
    create_click()
    create_respawn()
    create_orbital()
    print(f"Generated original ARENA ZERO audio in: {ROOT}")

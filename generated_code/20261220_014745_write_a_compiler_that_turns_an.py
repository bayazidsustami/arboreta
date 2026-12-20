import math
import os
import re
import struct
import sys
import wave
from dataclasses import dataclass
from typing import Dict, List, Optional, Tuple


@dataclass
class IngredientVoice:
    """Represents a single ingredient compiled into a harmonic oscillator voice."""
    name: str
    raw_quantity: float
    unit: str
    normalized_weight: float
    base_freq: float
    harmonics: List[Tuple[int, float]]
    pan: float = 0.0


@dataclass
class FilterEvent:
    """Represents a time-scheduled filter sweep triggered by a cooking verb."""
    time_sec: float
    duration_sec: float
    verb: str
    start_cutoff: float
    end_cutoff: float
    resonance: float
    mode: str


@dataclass
class CompiledRecipe:
    """Intermediate representation linking harmonic voices and filter sweep events."""
    title: str
    voices: List[IngredientVoice]
    events: List[FilterEvent]
    total_duration: float


# Approximate gram/milliliter equivalents so quantities across units scale consistently.
UNIT_GRAMS: Dict[str, float] = {
    "g": 1.0, "gram": 1.0, "grams": 1.0,
    "kg": 1000.0, "kilogram": 1000.0, "kilograms": 1000.0,
    "mg": 0.001,
    "oz": 28.35, "ounce": 28.35, "ounces": 28.35,
    "lb": 453.6, "lbs": 453.6, "pound": 453.6, "pounds": 453.6,
    "tsp": 5.0, "teaspoon": 5.0, "teaspoons": 5.0,
    "tbsp": 15.0, "tablespoon": 15.0, "tablespoons": 15.0,
    "cup": 240.0, "cups": 240.0,
    "ml": 1.0, "milliliter": 1.0, "milliliters": 1.0,
    "l": 1000.0, "liter": 1000.0, "liters": 1000.0,
    "pinch": 0.5, "dash": 0.75,
    "clove": 5.0, "cloves": 5.0,
    "slice": 30.0, "slices": 30.0,
    "piece": 50.0, "pieces": 50.0,
    "": 25.0,
}

# Maps cooking verbs to (filter_mode, start_hz, end_hz, resonance_q, duration_scale).
VERB_PROFILES: Dict[str, Tuple[str, float, float, float, float]] = {
    "chop": ("bandpass", 400.0, 2600.0, 4.5, 0.45),
    "dice": ("bandpass", 600.0, 3400.0, 5.0, 0.40),
    "mince": ("highpass", 900.0, 4800.0, 4.0, 0.35),
    "slice": ("bandpass", 300.0, 1900.0, 3.5, 0.50),
    "whisk": ("bandpass", 500.0, 4200.0, 6.0, 0.85),
    "stir": ("lowpass", 320.0, 1400.0, 2.2, 0.90),
    "fold": ("lowpass", 900.0, 280.0, 2.5, 1.00),
    "saute": ("lowpass", 250.0, 3600.0, 3.8, 1.25),
    "sear": ("highpass", 450.0, 5200.0, 5.5, 1.10),
    "boil": ("bandpass", 180.0, 2400.0, 4.2, 1.30),
    "simmer": ("lowpass", 1400.0, 320.0, 3.0, 1.35),
    "roast": ("lowpass", 220.0, 2900.0, 3.2, 1.50),
    "bake": ("lowpass", 300.0, 2200.0, 2.0, 1.40),
    "blend": ("bandpass", 120.0, 5500.0, 7.0, 1.05),
    "crush": ("lowpass", 2800.0, 140.0, 6.5, 0.65),
    "grate": ("highpass", 1200.0, 6000.0, 5.2, 0.55),
    "pour": ("lowpass", 2200.0, 260.0, 1.8, 0.95),
    "melt": ("lowpass", 180.0, 1600.0, 2.4, 1.15),
    "season": ("highpass", 1500.0, 4500.0, 3.5, 0.45),
    "rest": ("lowpass", 700.0, 180.0, 1.2, 1.20),
}

# Harmonic/just-intonation intervals for consonant multi-voice recipe chords.
CHORD_RATIOS = [1.0, 9 / 8, 5 / 4, 3 / 2, 27 / 16, 2.0, 9 / 4, 5 / 2]
FRACTION_RE = re.compile(r"^(\d+)\s+(\d+)/(\d+)$|^(\d+)/(\d+)$|^(\d+(?:\.\d+)?)$")


def parse_number(token: str) -> Optional[float]:
    """Parse integers, decimals, fractions, or mixed numbers into a float."""
    match = FRACTION_RE.match(token.strip())
    if not match:
        return None
    if match.group(1) is not None:
        return float(match.group(1)) + float(match.group(2)) / float(match.group(3))
    if match.group(4) is not None:
        return float(match.group(4)) / float(match.group(5))
    return float(match.group(6))


def compile_recipe(text: str, root_hz: float = 110.0) -> CompiledRecipe:
    """Compile plain-text recipe ingredients and cooking verbs into synthesizer instructions."""
    lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
    title = (
        lines[0]
        if lines and not re.match(r"^[\d\-\*•]", lines[0]) and len(lines[0].split()) <= 8
        else "Untitled Dish"
    )

    ingredient_re = re.compile(
        r"^(?:[-*•]\s*)?(\d+\s+\d+/\d+|\d+/\d+|\d+(?:\.\d+)?)\s*"
        r"([a-zA-Z]+)?\s+(?:of\s+)?([a-zA-Z][a-zA-Z\s\-]{1,32})$"
    )
    voices: List[IngredientVoice] = []

    for idx, line in enumerate(lines):
        match = ingredient_re.match(line)
        if not match:
            continue
        qty = parse_number(match.group(1)) or 1.0
        raw_unit = (match.group(2) or "").lower()
        if raw_unit in UNIT_GRAMS:
            unit = raw_unit
            ing_name = match.group(3).strip()
        else:
            unit = ""
            ing_name = f"{raw_unit} {match.group(3)}".strip()

        grams = max(0.25, qty * UNIT_GRAMS.get(unit, 25.0))
        # Larger quantities unlock more upper harmonics and boost even/odd overtone balance.
        num_harmonics = min(10, max(2, int(2 + math.log2(grams + 1.0) * 1.15)))
        harmonics: List[Tuple[int, float]] = []
        even_boost = 0.45 + 0.55 * min(1.0, math.log10(grams + 10.0) / 3.0)

        for h in range(1, num_harmonics + 1):
            parity_weight = 1.0 if (h % 2 == 1) else even_boost
            amp = (parity_weight / (h ** 0.85)) * (1.0 + 0.15 * math.sin(qty * h))
            harmonics.append((h, amp))

        norm = sum(a for _, a in harmonics) or 1.0
        harmonics = [(h, a / norm) for h, a in harmonics]

        voices.append(
            IngredientVoice(
                name=ing_name,
                raw_quantity=qty,
                unit=unit,
                normalized_weight=grams,
                base_freq=root_hz * CHORD_RATIOS[len(voices) % len(CHORD_RATIOS)],
                harmonics=harmonics,
                pan=math.sin(idx * 1.3) * 0.75,
            )
        )

    if not voices:
        voices.append(
            IngredientVoice("pantry essence", 1.0, "cup", 240.0, root_hz, [(1, 0.6), (2, 0.25), (3, 0.15)], 0.0)
        )

    verb_re = re.compile(r"\b(" + "|".join(re.escape(v) for v in VERB_PROFILES) + r")\w*\b", re.IGNORECASE)
    events: List[FilterEvent] = []
    cursor_time = 0.0
    step_gap = 0.65
    mass_boost = 1.0 + min(0.6, math.log10(sum(v.normalized_weight for v in voices) + 10.0) * 0.18)

    for match in verb_re.finditer(text):
        word = match.group(0).lower()
        root_verb = next((v for v in VERB_PROFILES if word.startswith(v)), "stir")
        mode, f_start, f_end, reso, dur_scale = VERB_PROFILES[root_verb]
        events.append(
            FilterEvent(
                time_sec=cursor_time,
                duration_sec=0.85 * dur_scale,
                verb=word,
                start_cutoff=min(12000.0, f_start * mass_boost),
                end_cutoff=min(12000.0, f_end * mass_boost),
                resonance=reso,
                mode=mode,
            )
        )
        cursor_time += step_gap

    if not events:
        events.append(FilterEvent(0.0, 2.0, "simmer", 1200.0, 350.0, 2.5, "lowpass"))

    total_duration = max(cursor_time + 1.2, events[-1].time_sec + events[-1].duration_sec + 0.8)
    return CompiledRecipe(title=title, voices=voices, events=events, total_duration=total_duration)


class StateVariableFilter:
    """Chamberlin state-variable filter for smooth cutoff sweeps across modes."""

    def __init__(self, sample_rate: int):
        self.sr = sample_rate
        self.low = 0.0
        self.band = 0.0
        self.high = 0.0

    def process(self, x: float, cutoff_hz: float, resonance: float, mode: str) -> float:
        cutoff_hz = max(30.0, min(self.sr * 0.25, cutoff_hz))
        q = max(0.5, min(8.0, resonance))
        f = min(0.85, 2.0 * math.sin(math.pi * cutoff_hz / self.sr))
        damp = max(0.15, 1.0 / q)

        for _ in range(2):
            self.high = x - self.low - damp * self.band
            self.band += f * self.high
            self.low += f * self.band
            self.low = max(-8.0, min(8.0, self.low))
            self.band = max(-8.0, min(8.0, self.band))
            self.high = max(-8.0, min(8.0, self.high))

        if math.isnan(self.low) or math.isnan(self.band) or math.isnan(self.high):
            self.low = self.band = self.high = 0.0
            return 0.0

        if mode == "highpass":
            return self.high
        if mode == "bandpass":
            return self.band
        return self.low


def synthesize_recipe(compiled: CompiledRecipe, sample_rate: int = 22050) -> List[Tuple[float, float]]:
    """Render stereo audio samples from compiled harmonic voices and filter sweeps."""
    num_samples = int(compiled.total_duration * sample_rate)
    cutoffs = [450.0] * num_samples
    resonances = [2.0] * num_samples
    modes = ["lowpass"] * num_samples

    # Build sample-accurate cutoff, resonance, and filter-mode automation curves.
    for ev in compiled.events:
        i0 = max(0, min(num_samples - 1, int(ev.time_sec * sample_rate)))
        i1 = max(i0 + 1, min(num_samples, int((ev.time_sec + ev.duration_sec) * sample_rate)))
        span = max(1, i1 - i0)
        for i in range(i0, i1):
            ease = 0.5 - 0.5 * math.cos(math.pi * ((i - i0) / span))
            cutoffs[i] = ev.start_cutoff * ((ev.end_cutoff / max(20.0, ev.start_cutoff)) ** ease)
            resonances[i] = ev.resonance
            modes[i] = ev.mode
        for i in range(i1, num_samples):
            cutoffs[i] = ev.end_cutoff
            resonances[i] = ev.resonance
            modes[i] = ev.mode

    phases = [[0.0 for _ in v.harmonics] for v in compiled.voices]
    svf_l = StateVariableFilter(sample_rate)
    svf_r = StateVariableFilter(sample_rate)
    voice_gain = 0.45 / max(1, len(compiled.voices))
    two_pi_sr = 2.0 * math.pi / sample_rate
    stereo: List[Tuple[float, float]] = [(0.0, 0.0)] * num_samples

    for i in range(num_samples):
        t = i / sample_rate
        env = min(1.0, t / 0.08) * min(1.0, (compiled.total_duration - t) / 0.25)
        mix_l = 0.0
        mix_r = 0.0

        for v_idx, voice in enumerate(compiled.voices):
            lfo = 1.0 + 0.0025 * math.sin(2.0 * math.pi * (0.25 + 0.11 * v_idx) * t)
            sig = 0.0
            for h_idx, (h_order, h_amp) in enumerate(voice.harmonics):
                phases[v_idx][h_idx] += two_pi_sr * voice.base_freq * h_order * lfo
                if phases[v_idx][h_idx] > 2.0 * math.pi:
                    phases[v_idx][h_idx] -= 2.0 * math.pi
                sig += h_amp * math.sin(phases[v_idx][h_idx])

            sig *= voice_gain
            pan_angle = (voice.pan + 1.0) * 0.25 * math.pi
            mix_l += sig * math.cos(pan_angle)
            mix_r += sig * math.sin(pan_angle)

        out_l = svf_l.process(mix_l, cutoffs[i], resonances[i], modes[i]) * env
        out_r = svf_r.process(mix_r, cutoffs[i], resonances[i], modes[i]) * env
        stereo[i] = (math.tanh(out_l * 1.4), math.tanh(out_r * 1.4))

    return stereo


def write_wav(path: str, samples: List[Tuple[float, float]], sample_rate: int = 22050) -> None:
    """Write 16-bit stereo PCM samples to a WAV file."""
    with wave.open(path, "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        frames = bytearray()
        for l_val, r_val in samples:
            l_int = max(-32767, min(32767, int(l_val * 32767)))
            r_int = max(-32767, min(32767, int(r_val * 32767)))
            frames.extend(struct.pack("<hh", l_int, r_int))
        wf.writeframes(bytes(frames))


def try_play_live(samples: List[Tuple[float, float]], sample_rate: int = 22050) -> bool:
    """Play samples in real time if numpy and sounddevice are installed."""
    try:
        import numpy as np  # type: ignore
        import sounddevice as sd  # type: ignore

        sd.play(np.array(samples, dtype=np.float32), samplerate=sample_rate)
        sd.wait()
        return True
    except Exception:
        return False


SAMPLE_RECIPE = """Spicy Garlic Butter Noodles
- 250 g egg noodles
- 4 cloves garlic
- 3 tbsp unsalted butter
- 1 tsp chili flakes
- 0.5 cup parmesan cheese

Boil the noodles until tender. Mince the garlic and grate the parmesan.
Melt the butter in a skillet, then saute the garlic and chili flakes until fragrant.
Toss and stir the noodles into the pan, fold in the cheese, and season to taste."""


def main() -> None:
    piped = sys.stdin.read().strip() if not sys.stdin.isatty() else ""
    recipe_text = piped or SAMPLE_RECIPE
    compiled = compile_recipe(recipe_text)

    print(f"Compiled '{compiled.title}': {len(compiled.voices)} voices, {len(compiled.events)} sweeps ({compiled.total_duration:.2f}s)")
    for v in compiled.voices:
        print(f"  {v.name}: {v.raw_quantity} {v.unit or 'units'} -> {len(v.harmonics)} harmonics @ {v.base_freq:.1f}Hz")
    for ev in compiled.events:
        print(f"  @{ev.time_sec:.2f}s [{ev.mode}] '{ev.verb}': {ev.start_cutoff:.0f}Hz -> {ev.end_cutoff:.0f}Hz (Q={ev.resonance})")

    out_wav = "recipe_synth.wav"
    samples = synthesize_recipe(compiled)
    write_wav(out_wav, samples)
    print(f"Saved {out_wav} ({os.path.getsize(out_wav)} bytes)")

    if not try_play_live(samples):
        print("Live audio output unavailable; WAV file written.")


if __name__ == "__main__":
    main()
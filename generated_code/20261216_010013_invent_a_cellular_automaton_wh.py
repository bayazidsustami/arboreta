import random
from dataclasses import dataclass, field


# Consonance weights for intervals in semitones (mod 12): unisons, fifths, fourths, thirds, sixths
CONSONANCE_MAP = {
    0: 1.0,   # Unison / Octave
    7: 0.95,  # Perfect Fifth
    5: 0.85,  # Perfect Fourth
    4: 0.80,  # Major Third
    3: 0.75,  # Minor Third
    9: 0.75,  # Major Sixth
    8: 0.70,  # Minor Sixth
    2: 0.30,  # Major Second
    10: 0.35, # Minor Seventh
    1: 0.15,  # Minor Second
    11: 0.20, # Major Seventh
    6: 0.10,  # Tritone
}

INTERVAL_NAMES = {
    0: "P1", 1: "m2", 2: "M2", 3: "m3", 4: "M3", 5: "P4",
    6: "TT", 7: "P5", 8: "m6", 9: "M6", 10: "m7", 11: "M7",
}

MAX_STACK = 4
CONSONANCE_THRESHOLD = 0.72


@dataclass
class Cell:
    stack: list[int] = field(default_factory=list)
    # Local rule parameters: shift (semitone step added on push) and radius (1 or 2)
    shift: int = 2
    radius: int = 1
    prev_consonance: float = 0.0
    last_mutated: bool = False

    def push_interval(self, interval: int) -> None:
        self.stack.append(interval % 12)
        if len(self.stack) > MAX_STACK:
            self.stack.pop(0)

    def chord_consonance(self) -> float:
        # Compute average pairwise consonance across intervals currently in the stack
        if len(self.stack) < 2:
            return CONSONANCE_MAP.get(self.stack[0], 0.5) if self.stack else 0.0
        pairs = []
        for i in range(len(self.stack)):
            for j in range(i + 1, len(self.stack)):
                diff = abs(self.stack[i] - self.stack[j]) % 12
                pairs.append(CONSONANCE_MAP.get(diff, 0.25))
        return sum(pairs) / len(pairs)

    def chord_label(self) -> str:
        if not self.stack:
            return "[ . ]"
        return "[" + " ".join(INTERVAL_NAMES[s] for s in self.stack) + "]"


class HarmonicAutomaton:
    def __init__(self, width: int = 12, seed: int | None = 42):
        self.rng = random.Random(seed)
        self.width = width
        self.grid: list[Cell] = [
            Cell(
                stack=[self.rng.choice([0, 1, 2, 6, 7, 11]) for _ in range(self.rng.randint(2, 3))],
                shift=self.rng.choice([1, 2, 3, 4, 5, 7]),
                radius=self.rng.choice([1, 2]),
            )
            for _ in range(width)
        ]
        for c in self.grid:
            c.prev_consonance = c.chord_consonance()

    def neighbors(self, idx: int, radius: int) -> list[Cell]:
        # Wrap-around neighborhood within given radius
        result = []
        for offset in range(-radius, radius + 1):
            if offset != 0:
                result.append(self.grid[(idx + offset) % self.width])
        return result

    def step(self) -> int:
        mutations = 0
        # Snapshot incoming intervals so updates within a tick are synchronous
        incoming: list[list[int]] = [[] for _ in range(self.width)]

        for i, cell in enumerate(self.grid):
            for nb in self.neighbors(i, cell.radius):
                if nb.stack:
                    # Top of neighbor stack influences current cell's next interval
                    incoming[i].append((nb.stack[-1] + cell.shift) % 12)
            cell.last_mutated = False

        for i, cell in enumerate(self.grid):
            if incoming[i]:
                # Pick most consonant candidate relative to current stack top
                anchor = cell.stack[-1] if cell.stack else 0
                best_iv = max(
                    incoming[i],
                    key=lambda iv: CONSONANCE_MAP.get(abs(iv - anchor) % 12, 0.2),
                )
                cell.push_interval(best_iv)

            score = cell.chord_consonance()
            # Resolve into consonance: crossed threshold upward from a less consonant state
            resolved = (cell.prev_consonance < CONSONANCE_THRESHOLD) and (score >= CONSONANCE_THRESHOLD)
            cell.prev_consonance = score

            if resolved:
                cell.last_mutated = True
                # Mutate neighboring cells' rules (shift and neighborhood radius)
                for nb in self.neighbors(i, cell.radius):
                    nb.shift = ((nb.shift + cell.stack[-1]) % 11) + 1
                    nb.radius = 2 if nb.radius == 1 else 1
                    mutations += 1

        return mutations

    def render(self, tick: int, mutations: int) -> str:
        avg_c = sum(c.chord_consonance() for c in self.grid) / self.width
        cells_str = " ".join(
            f"{'*' if c.last_mutated else ' '}{c.chord_label():<14}(s={c.shift:2d},r={c.radius},c={c.chord_consonance():.2f})"
            for c in self.grid
        )
        return f"T{tick:02d} [avg_c={avg_c:.2f} mut={mutations:2d}] | {cells_str}"


def main() -> None:
    automaton = HarmonicAutomaton(width=6, seed=7)
    print(automaton.render(0, 0))
    for tick in range(1, 11):
        muts = automaton.step()
        print(automaton.render(tick, muts))


if __name__ == "__main__":
    main()
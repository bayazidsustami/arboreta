import random
from dataclasses import dataclass, field


@dataclass
class Cell:
    # Each syllable tuple is (text, action_code) where action_code drives behavior:
    # 'M' = move, 'S' = spawn neighbor, 'P' = pulse/stay, 'E' = erase neighbor
    syllables: list[tuple[str, str]] = field(default_factory=list)

    @property
    def alive(self) -> bool:
        return len(self.syllables) > 0

    def haiku(self) -> str:
        # Format remaining syllables into a compact 3-line micro-haiku
        words = [s[0] for s in self.syllables]
        if not words:
            return "..."
        l1 = " ".join(words[:2])
        l2 = " ".join(words[2:5])
        l3 = " ".join(words[5:])
        return " / ".join(line for line in (l1, l2, l3) if line)


HAIKU_TEMPLATES: list[list[tuple[str, str]]] = [
    [("soft", "P"), ("wind", "M"), ("cross", "M"), ("glass", "S"), ("lake", "P"), ("drifts", "M"), ("down", "E")],
    [("pale", "P"), ("moon", "S"), ("wakes", "M"), ("still", "P"), ("pond", "M"), ("frost", "E"), ("fades", "P")],
    [("red", "S"), ("leaf", "M"), ("falls", "M"), ("through", "P"), ("mist", "S"), ("quiet", "E"), ("earth", "P")],
    [("star", "P"), ("light", "S"), ("spills", "M"), ("on", "P"), ("stone", "M"), ("time", "E"), ("sleeps", "P")],
]


class ErasingAutomaton:
    def __init__(self, width: int = 12, height: int = 6, seed: int = 42):
        self.width = width
        self.height = height
        self.rng = random.Random(seed)
        self.grid: list[list[Cell]] = [[Cell() for _ in range(width)] for _ in range(height)]
        self.step_count = 0
        self._seed_cells()

    def _fresh_cell(self) -> Cell:
        template = self.rng.choice(HAIKU_TEMPLATES)
        return Cell(syllables=list(template))

    def _seed_cells(self) -> None:
        # Place an initial cluster of poetic cells near the center
        for r in range(1, self.height - 1):
            for c in range(2, self.width - 2):
                if self.rng.random() < 0.45:
                    self.grid[r][c] = self._fresh_cell()

    def _neighbors(self, r: int, c: int) -> list[tuple[int, int]]:
        dirs = [(-1, 0), (1, 0), (0, -1), (0, 1)]
        out = []
        for dr, dc in dirs:
            nr, nc = (r + dr) % self.height, (c + dc) % self.width
            out.append((nr, nc))
        return out

    def step(self) -> None:
        self.step_count += 1
        # Snapshot live coordinates so execution order is fair and deterministic per tick
        live_coords = [
            (r, c)
            for r in range(self.height)
            for c in range(self.width)
            if self.grid[r][c].alive
        ]
        self.rng.shuffle(live_coords)

        for r, c in live_coords:
            cell = self.grid[r][c]
            if not cell.alive:
                continue

            # Pop the first syllable: executing this rule permanently erases it
            _, action = cell.syllables.pop(0)
            nbs = self._neighbors(r, c)

            if action == "M":
                # Move remaining poem to a random adjacent cell if empty
                empty = [(nr, nc) for nr, nc in nbs if not self.grid[nr][nc].alive]
                if empty and cell.alive:
                    nr, nc = self.rng.choice(empty)
                    self.grid[nr][nc], self.grid[r][c] = cell, Cell()
            elif action == "S":
                # Birth a new cell in an empty neighbor carrying a fresh micro-haiku
                empty = [(nr, nc) for nr, nc in nbs if not self.grid[nr][nc].alive]
                if empty:
                    nr, nc = self.rng.choice(empty)
                    self.grid[nr][nc] = self._fresh_cell()
            elif action == "E":
                # Erase one syllable from a live neighbor, accelerating silence
                live_nbs = [(nr, nc) for nr, nc in nbs if self.grid[nr][nc].alive]
                if live_nbs:
                    nr, nc = self.rng.choice(live_nbs)
                    if self.grid[nr][nc].syllables:
                        self.grid[nr][nc].syllables.pop(0)
            # 'P' simply consumes the syllable and lets the cell rest in place

    def live_count(self) -> int:
        return sum(1 for row in self.grid for cell in row if cell.alive)

    def render(self) -> str:
        # Display remaining syllable count as a glyph; '.' marks silence
        rows = []
        for row in self.grid:
            chars = [str(len(c.syllables)) if c.alive else "." for c in row]
            rows.append(" ".join(chars))
        sample = next(
            (c.haiku() for row in self.grid for c in row if c.alive),
            "[all verses returned to silence]",
        )
        return (
            f"Step {self.step_count:02d} | Live: {self.live_count():02d} | "
            f"Sample rule: {sample}\n" + "\n".join(rows)
        )


def run_until_silence(max_steps: int = 80) -> None:
    sim = ErasingAutomaton(width=12, height=6, seed=7)
    print(sim.render())
    print("-" * 52)
    while sim.live_count() > 0 and sim.step_count < max_steps:
        sim.step()
        if sim.step_count % 5 == 0 or sim.live_count() == 0:
            print(sim.render())
            print("-" * 52)


if __name__ == "__main__":
    run_until_silence()
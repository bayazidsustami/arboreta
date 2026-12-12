import gc
import inspect
import math
import os
import sys
import time
from dataclasses import dataclass


def is_prime(n: int) -> bool:
    """Return True if n is a prime integer."""
    if n < 2:
        return False
    if n in (2, 3):
        return True
    if n % 2 == 0 or n % 3 == 0:
        return False
    i = 5
    while i * i <= n:
        if n % i == 0 or n % (i + 2) == 0:
            return False
        i += 6
    return True


BARNACLE_SHAPES = [
    [
        "  /\\  ",
        " /oo\\ ",
        " \\__/ ",
    ],
    [
        "  __  ",
        " /~ ~\\",
        "(____)",
    ],
    [
        "  /\\  ",
        " (><) ",
        "/____\\",
    ],
    [
        "  .-. ",
        " ( @ )",
        "  `-' ",
    ],
]


@dataclass
class Barnacle:
    """Represents a live call frame encrusted on the tide."""
    key: tuple[str, int, int]
    func_name: str
    lineno: int
    depth: int
    born_tick: int
    age: int = 0
    ttl: int = 5
    mutated: bool = False

    def mutate(self, prime_cycle: int) -> None:
        """Mutate shape/lifetime when a prime garbage-collection cycle sweeps."""
        self.mutated = True
        self.ttl = max(2, (prime_cycle % 7) + 2)

    def render(self, tick: int) -> list[str]:
        """Render the barnacle into a 3-line ASCII frame."""
        idx = (self.depth + self.age + (tick if self.mutated else 0)) % len(BARNACLE_SHAPES)
        base = [row[:] for row in BARNACLE_SHAPES[idx]]
        tag = f"{self.func_name[:4]}:{self.ttl}"
        base[1] = f"|{tag:^4}|" if self.mutated else base[1]
        return base


class TideRecorder:
    """Captures active call stack frames and renders them along a shifting tide."""

    def __init__(self, target_file: str) -> None:
        self.target_file = os.path.abspath(target_file)
        self.tick = 0
        self.prime_sweeps = 0
        self.barnacles: dict[tuple[str, int, int], Barnacle] = {}
        self.history: list[str] = []

    def snapshot_stack(self) -> None:
        """Read current Python call stack frames belonging to this script."""
        self.tick += 1
        frames = [
            f for f in inspect.stack()
            if os.path.abspath(f.filename) == self.target_file and f.function != "snapshot_stack"
        ]
        # Reverse so outer caller is shallower and inner callee is deeper.
        frames.reverse()

        active_keys: set[tuple[str, int, int]] = set()
        for depth, f_info in enumerate(frames):
            key = (f_info.function, f_info.lineno, id(f_info.frame))
            active_keys.add(key)
            if key not in self.barnacles:
                self.barnacles[key] = Barnacle(
                    key=key,
                    func_name=f_info.function,
                    lineno=f_info.lineno,
                    depth=depth,
                    born_tick=self.tick,
                    ttl=(depth % 4) + 3,
                )
            else:
                b = self.barnacles[key]
                b.depth = depth
                b.lineno = f_info.lineno
                b.age += 1
                b.ttl -= 1

        # Prime-number garbage collection cycle: sweep expired frames and mutate survivors.
        if is_prime(self.tick):
            self.prime_sweeps += 1
            gc.collect(0)
            for b in self.barnacles.values():
                if b.key in active_keys:
                    b.mutate(self.tick)

        # Prune barnacles whose frames exited and whose TTL expired.
        expired = [
            k for k, b in self.barnacles.items()
            if k not in active_keys and b.ttl <= 0
        ]
        for k in expired:
            del self.barnacles[k]

        self.render_tide()
        time.sleep(0.09)

    def render_tide(self) -> None:
        """Draw the shifting tide and active barnacles to stdout."""
        width = 72
        tide_phase = self.tick * 0.45
        waterline = int(4 + 2 * math.sin(tide_phase))

        grid = [[" " for _ in range(width)] for _ in range(11)]

        # Draw shifting wave crest and sea floor.
        for x in range(width):
            wave_y = int(waterline + math.sin(tide_phase + x * 0.18))
            wave_y = max(1, min(9, wave_y))
            grid[wave_y][x] = "~" if (x + self.tick) % 2 == 0 else "^"
            for y in range(wave_y + 1, 10):
                grid[y][x] = "." if (x + y + self.tick) % 5 == 0 else " "
            grid[10][x] = "#"

        # Place barnacles along the reef based on call depth and age.
        ordered = sorted(self.barnacles.values(), key=lambda item: (item.depth, item.born_tick))
        for idx, b in enumerate(ordered[-8:]):
            bx = 3 + idx * 8
            by = min(7, 4 + (b.depth % 4))
            sprite = b.render(self.tick)
            for r_offset, row_str in enumerate(sprite):
                for c_offset, ch in enumerate(row_str):
                    gx, gy = bx + c_offset, by + r_offset
                    if 0 <= gx < width and 0 <= gy < 10 and ch != " ":
                        grid[gy][gx] = ch

        prime_badge = "PRIME-GC!" if is_prime(self.tick) else "        "
        header = (
            f"Tide Tick: {self.tick:03d} | Prime Sweeps: {self.prime_sweeps:02d} | "
            f"Live Barnacles: {len(self.barnacles):02d} | {prime_badge}"
        )
        stack_line = "Stack: " + (" -> ".join(f"{b.func_name}()" for b in ordered) or "<empty>")

        lines = [header[:width], stack_line[:width]] + ["".join(row) for row in grid]
        sys.stdout.write("\x1b[H\x1b[J" + "\n".join(lines) + "\n")
        sys.stdout.flush()


def drift_kelp(recorder: TideRecorder, depth: int) -> int:
    """Recursive frame that sways with the current."""
    recorder.snapshot_stack()
    if depth <= 0:
        return 1
    val = drift_kelp(recorder, depth - 1) + 1
    recorder.snapshot_stack()
    return val


def probe_trench(recorder: TideRecorder, steps: int) -> int:
    """Iterative-stepping frame with nested kelp calls."""
    total = 0
    for s in range(steps):
        recorder.snapshot_stack()
        if s % 2 == 0:
            total += drift_kelp(recorder, 2)
        else:
            total += s
        recorder.snapshot_stack()
    return total


def ocean_cycle(recorder: TideRecorder) -> None:
    """Top-level tide orchestrator."""
    for cycle in range(1, 5):
        recorder.snapshot_stack()
        probe_trench(recorder, cycle + 1)
        drift_kelp(recorder, cycle % 3)
        recorder.snapshot_stack()


def main() -> None:
    recorder = TideRecorder(__file__)
    sys.stdout.write("\x1b[2J")
    ocean_cycle(recorder)
    # Final ebb ticks so lingering barnacles finish their prime-GC decay.
    for _ in range(10):
        recorder.snapshot_stack()


if __name__ == "__main__":
    main()
// Elementary 1D Cellular Automaton (toroidal) rendered with Unicode block glyphs.
// Run with: npx tsx automaton.ts  (or bun automaton.ts / deno run automaton.ts)

type Bit = 0 | 1;

interface AutomatonConfig {
  width: number;
  generations: number;
  ruleNumber: number;
  seedMode: "center" | "random";
  seed?: number;
}

// Deterministic PRNG (Mulberry32) so random seeds are reproducible without extra deps.
function createRng(seed: number): () => number {
  let state = seed >>> 0;
  return () => {
    state = (state + 0x6d2b79f5) | 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// Converts a rule index (0..255) into an 8-bit lookup table indexed by 3-bit neighborhood (0..7).
function compileRule(ruleNumber: number): readonly Bit[] {
  const clamped = ((Math.trunc(ruleNumber) % 256) + 256) % 256;
  return Array.from({ length: 8 }, (_, idx) => ((clamped >> idx) & 1) as Bit);
}

function createInitialRow(width: number, mode: "center" | "random", seed = 42): Bit[] {
  if (mode === "center") {
    const row: Bit[] = Array.from({ length: width }, () => 0);
    row[Math.floor(width / 2)] = 1;
    return row;
  }
  const nextRand = createRng(seed);
  return Array.from({ length: width }, () => (nextRand() >= 0.5 ? 1 : 0));
}

// Computes the next generation using wrap-around (toroidal) boundaries.
function stepRow(current: readonly Bit[], lookup: readonly Bit[]): Bit[] {
  const len = current.length;
  return Array.from({ length: len }, (_, i) => {
    const left = current[(i - 1 + len) % len];
    const self = current[i];
    const right = current[(i + 1) % len];
    const neighborhoodIndex = (left << 2) | (self << 1) | right;
    return lookup[neighborhoodIndex];
  });
}

function renderRow(row: readonly Bit[]): string {
  return row.map((cell) => (cell === 1 ? "█" : "·")).join("");
}

function simulateAutomaton(config: AutomatonConfig): string[] {
  const lookup = compileRule(config.ruleNumber);
  let row = createInitialRow(config.width, config.seedMode, config.seed);
  const frames: string[] = [renderRow(row)];

  for (let gen = 1; gen < config.generations; gen++) {
    row = stepRow(row, lookup);
    frames.push(renderRow(row));
  }

  return frames;
}

// Rule 110 is Turing-complete and produces rich localized structures ("gliders") from a single cell.
const output = simulateAutomaton({
  width: 79,
  generations: 40,
  ruleNumber: 110,
  seedMode: "center",
});

console.log(output.join("\n"));
import { execSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import { createServer } from "node:http";

interface CommitRecord {
  hash: string;
  author: string;
  timestamp: number;
  message: string;
  insertions: number;
  deletions: number;
  files: number;
}

interface Cell {
  species: number; // 0 = empty/nutrient pool, 1..N = commit lineage species
  energy: number; // 0..1 metabolic vitality
  driftX: number; // velocity X from offspring migration & commit vectors
  driftY: number; // velocity Y from offspring migration & commit vectors
  age: number;
}

const WIDTH = 160;
const HEIGHT = 90;
const MAX_SPECIES = 24;

// Deterministic PRNG so commit hashes & timestamps map consistently to spatial behavior
function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a |= 0;
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function hashToSeed(input: string): number {
  let h = 2166136261;
  for (let i = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

// Parse recent Git commits plus numstat churn metrics; fallback to synthetic history outside a repo
function readGitHistory(limit = MAX_SPECIES): CommitRecord[] {
  try {
    const raw = execSync(
      `git log -n ${limit} --pretty=format:"%H%x09%an%x09%at%x09%s" --shortstat`,
      { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }
    );
    const lines = raw.split(/\r?\n/);
    const records: CommitRecord[] = [];
    let current: CommitRecord | null = null;

    for (const line of lines) {
      if (!line.trim()) continue;
      if (line.includes("\t") && /^[0-9a-f]{7,40}\t/i.test(line)) {
        if (current) records.push(current);
        const [hash, author, ts, message] = line.split("\t");
        current = {
          hash: hash.trim(),
          author: (author || "anon").trim(),
          timestamp: Number(ts) || Math.floor(Date.now() / 1000),
          message: (message || "").trim(),
          insertions: 0,
          deletions: 0,
          files: 1,
        };
      } else if (current && /changed/.test(line)) {
        const fMatch = line.match(/(\d+)\s+file/);
        const iMatch = line.match(/(\d+)\s+insertion/);
        const dMatch = line.match(/(\d+)\s+deletion/);
        if (fMatch) current.files = Number(fMatch[1]);
        if (iMatch) current.insertions = Number(iMatch[1]);
        if (dMatch) current.deletions = Number(dMatch[1]);
      }
    }
    if (current) records.push(current);
    if (records.length > 0) return records.reverse(); // oldest -> newest
  } catch {
    // Non-git directory or git unavailable: synthesize a rich seed history
  }

  const now = Math.floor(Date.now() / 1000);
  return Array.from({ length: 8 }, (_, idx) => ({
    hash: `seed-${idx}-${(idx * 2654435761).toString(16)}`,
    author: idx % 2 === 0 ? "weaver" : "architect",
    timestamp: now - (8 - idx) * 3600,
    message: `Evolve tapestry stratum ${idx + 1}`,
    insertions: 12 + idx * 9,
    deletions: 3 + (idx % 5) * 4,
    files: 1 + (idx % 4),
  }));
}

interface SpeciesRule {
  id: number;
  birthMin: number;
  birthMax: number;
  surviveMin: number;
  surviveMax: number;
  baseDriftX: number;
  baseDriftY: number;
  offspringChance: number;
  color: [number, number, number];
  commit: CommitRecord;
}

function buildSpeciesRules(commits: CommitRecord[]): SpeciesRule[] {
  return commits.slice(-MAX_SPECIES).map((commit, i) => {
    const id = i + 1;
    const rng = mulberry32(hashToSeed(`${commit.hash}:${commit.timestamp}`));
    const angle = rng() * Math.PI * 2;
    const churnBoost = Math.min(0.65, (commit.insertions + commit.deletions) / 250);

    // Derive cellular automaton birth/survival thresholds & drift vector from commit entropy
    const b1 = 2 + Math.floor(rng() * 2); // 2 or 3
    const b2 = b1 + 1 + Math.floor(rng() * 2); // up to 5
    const s1 = 1 + Math.floor(rng() * 2); // 1 or 2
    const s2 = Math.max(s1 + 1, 3 + Math.floor(rng() * 3)); // 3..6

    // Hue shifts along golden angle so each commit family has a distinct woven pigment
    const hue = ((i * 137.508 + (rng() - 0.5) * 28) % 360 + 360) % 360;
    const [r, g, b] = hslToRgb(hue, 0.72, 0.56);

    return {
      id,
      birthMin: b1,
      birthMax: b2,
      surviveMin: s1,
      surviveMax: s2,
      baseDriftX: Math.cos(angle) * (0.25 + churnBoost),
      baseDriftY: Math.sin(angle) * (0.25 + churnBoost),
      offspringChance: 0.08 + Math.min(0.32, commit.files * 0.04) + rng() * 0.08,
      color: [r, g, b],
      commit,
    };
  });
}

function hslToRgb(h: number, s: number, l: number): [number, number, number] {
  const c = (1 - Math.abs(2 * l - 1)) * s;
  const x = c * (1 - Math.abs(((h / 60) % 2) - 1));
  const m = l - c / 2;
  let rp = 0, gp = 0, bp = 0;
  if (h < 60) { rp = c; gp = x; }
  else if (h < 120) { rp = x; gp = c; }
  else if (h < 180) { gp = c; bp = x; }
  else if (h < 240) { gp = x; bp = c; }
  else if (h < 300) { rp = x; bp = c; }
  else { rp = c; bp = x; }
  return [
    Math.round((rp + m) * 255),
    Math.round((gp + m) * 255),
    Math.round((bp + m) * 255),
  ];
}

class TapestryEcosystem {
  public readonly width = WIDTH;
  public readonly height = HEIGHT;
  public rules: SpeciesRule[] = [];
  private grid: Cell[];
  private nextGrid: Cell[];
  private nutrients: Float32Array;
  private tickCount = 0;
  private lastHeadHash = "";
  private rng = mulberry32(0x5eed1234);

  constructor() {
    this.grid = this.createEmptyGrid();
    this.nextGrid = this.createEmptyGrid();
    this.nutrients = new Float32Array(this.width * this.height).fill(0.5);
    this.syncWithGit(true);
  }

  private createEmptyGrid(): Cell[] {
    return Array.from({ length: this.width * this.height }, () => ({
      species: 0,
      energy: 0,
      driftX: 0,
      driftY: 0,
      age: 0,
    }));
  }

  private idx(x: number, y: number): number {
    const wx = ((x % this.width) + this.width) % this.width;
    const wy = ((y % this.height) + this.height) % this.height;
    return wy * this.width + wx;
  }

  // Detect new commits and seed fresh offspring colonies into the living tapestry
  public syncWithGit(initial = false): boolean {
    const commits = readGitHistory(MAX_SPECIES);
    const headHash = commits[commits.length - 1]?.hash ?? "";
    if (!initial && headHash === this.lastHeadHash) return false;

    const prevCount = this.rules.length;
    this.lastHeadHash = headHash;
    this.rules = buildSpeciesRules(commits);

    const startIdx = initial ? 0 : Math.max(0, prevCount - 1);
    for (let s = startIdx; s < this.rules.length; s++) {
      const rule = this.rules[s];
      const seedRng = mulberry32(hashToSeed(rule.commit.hash));
      const cx = Math.floor(seedRng() * this.width);
      const cy = Math.floor(seedRng() * this.height);
      const radius = initial ? 3 : 5;

      // Plant a small founding cluster for this commit species
      for (let dy = -radius; dy <= radius; dy++) {
        for (let dx = -radius; dx <= radius; dx++) {
          if (dx * dx + dy * dy <= radius * radius && seedRng() < 0.65) {
            const i = this.idx(cx + dx, cy + dy);
            this.grid[i] = {
              species: rule.id,
              energy: 0.9,
              driftX: rule.baseDriftX,
              driftY: rule.baseDriftY,
              age: 0,
            };
            this.nutrients[i] = 1.0;
          }
        }
      }
    }
    return true;
  }

  // Advance one generation: local competition + offspring drift across the woven canvas
  public step(): void {
    this.tickCount++;
    const ruleMap = new Map<number, SpeciesRule>();
    for (const r of this.rules) ruleMap.set(r.id, r);

    for (let y = 0; y < this.height; y++) {
      for (let x = 0; x < this.width; x++) {
        const i = this.idx(x, y);
        const cell = this.grid[i];

        // Gentle nutrient regeneration so ecosystems never permanently starve
        this.nutrients[i] = Math.min(1, this.nutrients[i] + 0.015);

        // Count same-species and competing neighbors in Moore neighborhood
        const rivalCounts = new Map<number, number>();
        let sameCount = 0;
        let totalLivingNeighbors = 0;

        for (let oy = -1; oy <= 1; oy++) {
          for (let ox = -1; ox <= 1; ox++) {
            if (ox === 0 && oy === 0) continue;
            const n = this.grid[this.idx(x + ox, y + oy)];
            if (n.species > 0) {
              totalLivingNeighbors++;
              if (cell.species > 0 && n.species === cell.species) {
                sameCount++;
              } else {
                rivalCounts.set(n.species, (rivalCounts.get(n.species) ?? 0) + 1);
              }
            }
          }
        }

        if (cell.species > 0) {
          const rule = ruleMap.get(cell.species);
          const survives =
            rule && sameCount >= rule.surviveMin && sameCount <= rule.surviveMax;
          const strongestRival = [...rivalCounts.entries()].sort((a, b) => b[1] - a[1])[0];
          const outcompeted =
            strongestRival && strongestRival[1] > sameCount + 1 && this.rng() < 0.35;

          if (survives && !outcompeted && cell.energy > 0.05) {
            const nextEnergy = Math.max(
              0,
              Math.min(1, cell.energy + (this.nutrients[i] - 0.35) * 0.14 - rivalCounts.size * 0.03)
            );
            this.nutrients[i] = Math.max(0, this.nutrients[i] - 0.08);

            // Keep existing resident unless an energetic offspring drifts onto this pixel
            const existingNext = this.nextGrid[i];
            if (existingNext.species === 0 || existingNext.energy < nextEnergy) {
              this.nextGrid[i] = {
                species: cell.species,
                energy: nextEnergy,
                driftX: (cell.driftX * 0.92 + (rule?.baseDriftX ?? 0) * 0.08),
                driftY: (cell.driftY * 0.92 + (rule?.baseDriftY ?? 0) * 0.08),
                age: cell.age + 1,
              };
            }

            // Spawn drifting offspring that slowly migrate across the tapestry
            if (rule && nextEnergy > 0.45 && this.rng() < rule.offspringChance) {
              const jitterX = (this.rng() - 0.5) * 1.4;
              const jitterY = (this.rng() - 0.5) * 1.4;
              const vx = cell.driftX + jitterX;
              const vy = cell.driftY + jitterY;
              const stepX = Math.round(Math.max(-2, Math.min(2, vx)));
              const stepY = Math.round(Math.max(-2, Math.min(2, vy)));
              const targetIdx = this.idx(x + stepX, y + stepY);
              const targetCell = this.nextGrid[targetIdx];

              // Offspring colonizes empty pixels or displaces weaker rivals
              if (
                targetCell.species === 0 ||
                (targetCell.species !== cell.species && nextEnergy * 0.7 > targetCell.energy)
              ) {
                this.nextGrid[targetIdx] = {
                  species: cell.species,
                  energy: Math.min(0.85, nextEnergy * 0.75),
                  driftX: vx * 0.85,
                  driftY: vy * 0.85,
                  age: 0,
                };
              }
            }
          } else {
            // Cell dies and returns organic matter to the pixel's nutrient pool
            this.nutrients[i] = Math.min(1, this.nutrients[i] + cell.energy * 0.25);
            if (this.nextGrid[i].species === 0) {
              this.nextGrid[i] = { species: 0, energy: 0, driftX: 0, driftY: 0, age: 0 };
            }
          }
        } else {
          // Empty pixel: check if neighboring species can germinate here via CA birth rules
          let winner: SpeciesRule | null = null;
          let bestScore = -1;

          for (const [spId, count] of rivalCounts.entries()) {
            const rule = ruleMap.get(spId);
            if (!rule) continue;
            if (count >= rule.birthMin && count <= rule.birthMax && this.nutrients[i] > 0.2) {
              const score = count + this.nutrients[i] + this.rng() * 0.4;
              if (score > bestScore) {
                bestScore = score;
                winner = rule;
              }
            }
          }

          if (winner && totalLivingNeighbors <= 7) {
            this.nextGrid[i] = {
              species: winner.id,
              energy: 0.55 + this.nutrients[i] * 0.3,
              driftX: winner.baseDriftX,
              driftY: winner.baseDriftY,
              age: 0,
            };
            this.nutrients[i] = Math.max(0, this.nutrients[i] - 0.12);
          } else if (this.nextGrid[i].species === 0) {
            this.nextGrid[i] = { species: 0, energy: 0, driftX: 0, driftY: 0, age: 0 };
          }
        }
      }
    }

    // Swap buffers and clear staging buffer for next tick
    const tmp = this.grid;
    this.grid = this.nextGrid;
    this.nextGrid = tmp;
    for (let i = 0; i < this.nextGrid.length; i++) {
      this.nextGrid[i].species = 0;
      this.nextGrid[i].energy = 0;
      this.nextGrid[i].driftX = 0;
      this.nextGrid[i].driftY = 0;
      this.nextGrid[i].age = 0;
    }
  }

  // Render RGB byte array (3 * width * height) for canvas streaming or PPM export
  public renderRgb(): Uint8Array {
    const out = new Uint8Array(this.width * this.height * 3);
    const ruleMap = new Map<number, SpeciesRule>();
    for (const r of this.rules) ruleMap.set(r.id, r);

    for (let i = 0; i < this.grid.length; i++) {
      const cell = this.grid[i];
      const base = i * 3;
      if (cell.species === 0) {
        // Subtle woven substrate tinted by local nutrient richness
        const n = this.nutrients[i];
        const warpWeft = ((i % this.width) + Math.floor(i / this.width)) % 2 === 0 ? 4 : 0;
        out[base] = Math.round(14 + n * 18 + warpWeft);
        out[base + 1] = Math.round(16 + n * 22 + warpWeft);
        out[base + 2] = Math.round(22 + n * 26 + warpWeft);
      } else {
        const rule = ruleMap.get(cell.species);
        const [cr, cg, cb] = rule ? rule.color : [180, 180, 180];
        const shade = 0.35 + cell.energy * 0.65;
        out[base] = Math.min(255, Math.round(cr * shade));
        out[base + 1] = Math.min(255, Math.round(cg * shade));
        out[base + 2] = Math.min(255, Math.round(cb * shade));
      }
    }
    return out;
  }

  public toPpm(): string {
    const rgb = this.renderRgb();
    const header = `P6\n${this.width} ${this.height}\n255\n`;
    return header + Buffer.from(rgb).toString("latin1");
  }

  public snapshotMeta() {
    return {
      tick: this.tickCount,
      width: this.width,
      height: this.height,
      speciesCount: this.rules.length,
      latestCommit: this.rules[this.rules.length - 1]?.commit ?? null,
      lineage: this.rules.map((r) => ({
        id: r.id,
        hash: r.commit.hash.slice(0, 7),
        message: r.commit.message,
        color: `rgb(${r.color[0]}, ${r.color[1]}, ${r.color[2]})`,
        drift: [Number(r.baseDriftX.toFixed(2)), Number(r.baseDriftY.toFixed(2))],
      })),
    };
  }
}

const HTML_VIEW = `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <title>Git Commit Tapestry Ecosystem</title>
  <style>
    body { margin: 0; background: #0b0d12; color: #e6e9f2; font-family: ui-sans-serif, system-ui, sans-serif; display: flex; gap: 20px; padding: 20px; align-items: flex-start; }
    canvas { image-rendering: pixelated; width: 960px; height: 540px; border: 1px solid #252b3b; border-radius: 6px; background: #0e1017; }
    .panel { width: 320px; max-height: 540px; overflow: auto; background: #121620; border: 1px solid #252b3b; border-radius: 6px; padding: 14px; font-size: 13px; }
    .swatch { display: inline-block; width: 11px; height: 11px; border-radius: 2px; margin-right: 8px; vertical-align: middle; }
    .item { margin-bottom: 8px; line-height: 1.35; }
    .meta { color: #8c96ad; font-size: 12px; margin-bottom: 12px; }
  </style>
</head>
<body>
  <canvas id="c" width="${WIDTH}" height="${HEIGHT}"></canvas>
  <div class="panel">
    <div id="stats" class="meta">Connecting...</div>
    <div id="legend"></div>
  </div>
  <script>
    const canvas = document.getElementById("c");
    const ctx = canvas.getContext("2d");
    const img = ctx.createImageData(canvas.width, canvas.height);

    async function refresh() {
      const res = await fetch("/frame");
      const data = await res.json();
      const raw = atob(data.rgbBase64);
      for (let i = 0, p = 0; i < raw.length; i += 3, p += 4) {
        img.data[p] = raw.charCodeAt(i);
        img.data[p + 1] = raw.charCodeAt(i + 1);
        img.data[p + 2] = raw.charCodeAt(i + 2);
        img.data[p + 3] = 255;
      }
      ctx.putImageData(img, 0, 0);

      document.getElementById("stats").textContent =
        "Tick " + data.meta.tick + " · " + data.meta.speciesCount + " commit species" +
        (data.meta.latestCommit ? " · HEAD " + data.meta.latestCommit.hash.slice(0, 7) : "");

      document.getElementById("legend").innerHTML = data.meta.lineage
        .slice().reverse()
        .map(s => '<div class="item"><span class="swatch" style="background:' + s.color + '"></span><strong>' + s.hash + '</strong> ' + s.message.replace(/</g, "&lt;") + '</div>')
        .join("");
    }

    setInterval(refresh, 120);
    refresh();
  </script>
</body>
</html>`;

function startServer(ecosystem: TapestryEcosystem, port = 4173): void {
  const server = createServer((req, res) => {
    if (req.url === "/frame") {
      const rgb = ecosystem.renderRgb();
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          rgbBase64: Buffer.from(rgb).toString("base64"),
          meta: ecosystem.snapshotMeta(),
        })
      );
      return;
    }
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    res.end(HTML_VIEW);
  });

  server.listen(port, () => {
    console.log(`Living Git Tapestry running at http://localhost:${port}`);
  });
}

// Entrypoint: supports `--ppm out.ppm` for headless export or live HTTP canvas server
const ecosystem = new TapestryEcosystem();
const ppmArgIdx = process.argv.indexOf("--ppm");

if (ppmArgIdx !== -1 && process.argv[ppmArgIdx + 1]) {
  for (let i = 0; i < 60; i++) ecosystem.step();
  writeFileSync(process.argv[ppmArgIdx + 1], ecosystem.toPpm(), "latin1");
  console.log(`Wrote tapestry snapshot to ${process.argv[ppmArgIdx + 1]}`);
} else {
  startServer(ecosystem);
  setInterval(() => {
    ecosystem.syncWithGit(false);
    ecosystem.step();
  }, 120);
}
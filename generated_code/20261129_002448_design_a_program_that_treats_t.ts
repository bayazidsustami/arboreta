// Run with: npx tsx plate_weather.ts (or compile with tsc and run with node)
// Treats typing cadence as tectonic plate energy: fast/rhythmic bursts build
// stress and shift plates, uplifting terrain and spawning weather fronts.

import readline from "node:readline";

interface Plate {
  id: number;
  x: number;
  y: number;
  vx: number;
  vy: number;
  stress: number;
  glyph: string;
  color: string;
}

interface WeatherCell {
  moisture: number; // 0..1
  windX: number;
  windY: number;
  frontAge: number;
}

const COLS = Math.min(Math.max((process.stdout.columns || 88) - 2, 48), 110);
const ROWS = Math.min(Math.max((process.stdout.rows || 28) - 7, 14), 34);
const FPS_MS = 85;

const ANSI = {
  reset: "\x1b[0m",
  hideCursor: "\x1b[?25l",
  showCursor: "\x1b[?25h",
  home: "\x1b[H",
  clear: "\x1b[2J",
  dim: "\x1b[2m",
  bold: "\x1b[1m",
  ocean: "\x1b[38;5;24m",
  shelf: "\x1b[38;5;31m",
  plains: "\x1b[38;5;71m",
  hills: "\x1b[38;5;142m",
  mountain: "\x1b[38;5;222m",
  peak: "\x1b[38;5;255m",
  rain: "\x1b[38;5;81m",
  storm: "\x1b[38;5;203m",
  hud: "\x1b[38;5;110m",
};

// Create tectonic plates seeded across the world grid
function createPlates(): Plate[] {
  const specs = [
    { x: COLS * 0.22, y: ROWS * 0.35, glyph: "#", color: ANSI.plains },
    { x: COLS * 0.55, y: ROWS * 0.28, glyph: "%", color: ANSI.hills },
    { x: COLS * 0.78, y: ROWS * 0.65, glyph: "@", color: ANSI.mountain },
    { x: COLS * 0.38, y: ROWS * 0.74, glyph: "&", color: ANSI.shelf },
  ];
  return specs.map((s, id) => {
    const angle = (id * Math.PI) / 2 + 0.4;
    return {
      id,
      x: s.x,
      y: s.y,
      vx: Math.cos(angle) * 0.14,
      vy: Math.sin(angle) * 0.09,
      stress: 0.15,
      glyph: s.glyph,
      color: s.color,
    };
  });
}

function createWeatherGrid(): WeatherCell[][] {
  return Array.from({ length: ROWS }, () =>
    Array.from({ length: COLS }, () => ({
      moisture: 0,
      windX: 0.25,
      windY: -0.05,
      frontAge: 0,
    }))
  );
}

// Compute elevation field from plate influence and boundary convergence
function computeElevation(plates: Plate[]): number[][] {
  const elev: number[][] = Array.from({ length: ROWS }, () =>
    Array.from({ length: COLS }, () => -0.35)
  );

  for (let y = 0; y < ROWS; y++) {
    for (let x = 0; x < COLS; x++) {
      let bestDist = Infinity;
      let secondDist = Infinity;
      let bestPlate = plates[0];
      let secondPlate = plates[0];

      for (const p of plates) {
        const dx = x - p.x;
        const dy = (y - p.y) * 1.65; // Aspect correction for terminal cells
        const d = Math.hypot(dx, dy);
        if (d < bestDist) {
          secondDist = bestDist;
          secondPlate = bestPlate;
          bestDist = d;
          bestPlate = p;
        } else if (d < secondDist) {
          secondDist = d;
          secondPlate = p;
        }
      }

      // Continental core falls off with distance from plate center
      const radius = Math.min(COLS, ROWS) * 0.42;
      const continent = Math.max(0, 1 - bestDist / radius) * 1.15;

      // Plate boundary proximity creates convergent uplift or rift troughs
      const boundaryGap = Math.abs(secondDist - bestDist);
      const convergence =
        (bestPlate.vx - secondPlate.vx) * (bestPlate.x - secondPlate.x) +
        (bestPlate.vy - secondPlate.vy) * (bestPlate.y - secondPlate.y);
      const boundaryBand = Math.exp(-boundaryGap * 0.55);
      const stressFactor = (bestPlate.stress + secondPlate.stress) * 0.65;
      const orogeny = boundaryBand * Math.sign(convergence || 1) * (0.35 + stressFactor);

      // Subtle organic detail using deterministic wave harmonics
      const ripple =
        Math.sin(x * 0.27 + bestPlate.id) * Math.cos(y * 0.34 - bestPlate.id) * 0.08;

      elev[y][x] = -0.45 + continent + orogeny + ripple;
    }
  }

  return elev;
}

// Spawn a weather front where elevated terrain lifts moist air or keystrokes strike
function spawnWeatherFront(
  weather: WeatherCell[][],
  elev: number[][],
  cx: number,
  cy: number,
  intensity: number
): void {
  const rad = Math.max(2, Math.min(6, Math.round(2 + intensity * 3)));
  for (let dy = -rad; dy <= rad; dy++) {
    for (let dx = -rad * 2; dx <= rad * 2; dx++) {
      const nx = (Math.floor(cx) + dx + COLS) % COLS;
      const ny = (Math.floor(cy) + dy + ROWS) % ROWS;
      const dist = Math.hypot(dx * 0.6, dy);
      if (dist <= rad) {
        const falloff = 1 - dist / (rad + 0.5);
        const upliftBoost = elev[ny][nx] > 0.25 ? 0.35 : 0.05;
        const cell = weather[ny][nx];
        cell.moisture = Math.min(1, cell.moisture + falloff * (0.35 * intensity + upliftBoost));
        cell.windX = cell.windX * 0.6 + (dx === 0 ? 0.4 : Math.sign(dx) * 0.35);
        cell.windY = cell.windY * 0.6 + (dy === 0 ? -0.15 : Math.sign(dy) * 0.25);
        cell.frontAge = Math.max(cell.frontAge, Math.round(8 + intensity * 12));
      }
    }
  }
}

// Advect weather fronts across the grid and condense precipitation on high terrain
function stepWeather(weather: WeatherCell[][], elev: number[][], globalStress: number): void {
  const next: WeatherCell[][] = createWeatherGrid();

  for (let y = 0; y < ROWS; y++) {
    for (let x = 0; x < COLS; x++) {
      const cur = weather[y][x];
      const e = elev[y][x];

      // Orographic lift: moist air rises over mountains and cools into fronts
      let moist = cur.moisture * 0.965;
      if (e > 0.35 && moist > 0.18) {
        moist = Math.min(1, moist + 0.06 + globalStress * 0.04);
      }

      const tx = (Math.round(x + cur.windX) + COLS) % COLS;
      const ty = (Math.round(y + cur.windY) + ROWS) % ROWS;
      const age = cur.frontAge > 0 ? cur.frontAge - 1 : 0;

      next[ty][tx].moisture = Math.min(1, next[ty][tx].moisture + moist);
      next[ty][tx].windX = cur.windX * 0.95 + 0.02 * (0.5 + globalStress);
      next[ty][tx].windY = cur.windY * 0.95 + Math.sin((x + age) * 0.2) * 0.04;
      next[ty][tx].frontAge = Math.max(next[ty][tx].frontAge, age);
    }
  }

  for (let y = 0; y < ROWS; y++) {
    for (let x = 0; x < COLS; x++) {
      weather[y][x] = next[y][x];
    }
  }
}

// Update tectonic plate velocities and positions from keystroke rhythm
function stepPlates(plates: Plate[], cadenceHz: number, stress: number): void {
  const speedScale = 0.06 + cadenceHz * 0.045 + stress * 0.14;

  for (const p of plates) {
    // Rotate velocity slightly with stress to create curved subduction arcs
    const turn = (stress - 0.3) * 0.08 * Math.sin(p.id * 1.7 + p.x * 0.1);
    const cosT = Math.cos(turn);
    const sinT = Math.sin(turn);
    const nvx = p.vx * cosT - p.vy * sinT;
    const nvy = p.vx * sinT + p.vy * cosT;

    const mag = Math.hypot(nvx, nvy) || 1;
    p.vx = (nvx / mag) * speedScale;
    p.vy = (nvy / mag) * speedScale * 0.72;

    p.x = (p.x + p.vx + COLS) % COLS;
    p.y = (p.y + p.vy + ROWS) % ROWS;
    p.stress = Math.max(0.05, Math.min(1, p.stress * 0.96 + stress * 0.05));
  }
}

function renderFrame(
  elev: number[][],
  weather: WeatherCell[][],
  plates: Plate[],
  cadenceHz: number,
  stress: number,
  keyCount: number,
  lastChar: string
): string {
  const lines: string[] = [];

  for (let y = 0; y < ROWS; y++) {
    let row = "";
    for (let x = 0; x < COLS; x++) {
      const e = elev[y][x];
      const w = weather[y][x];

      // Active weather fronts overlay terrain with rain/storm glyphs
      if (w.moisture > 0.62 && w.frontAge > 0) {
        row += `${ANSI.storm}~${ANSI.reset}`;
        continue;
      }
      if (w.moisture > 0.38 && w.frontAge > 0) {
        row += `${ANSI.rain}:${ANSI.reset}`;
        continue;
      }

      if (e < -0.25) {
        row += `${ANSI.ocean}~${ANSI.reset}`;
      } else if (e < -0.05) {
        row += `${ANSI.shelf}.${ANSI.reset}`;
      } else if (e < 0.18) {
        row += `${ANSI.plains},${ANSI.reset}`;
      } else if (e < 0.42) {
        row += `${ANSI.hills}^${ANSI.reset}`;
      } else if (e < 0.68) {
        row += `${ANSI.mountain}A${ANSI.reset}`;
      } else {
        row += `${ANSI.peak}${ANSI.bold}^${ANSI.reset}`;
      }
    }
    lines.push(row);
  }

  const barLen = 20;
  const filled = Math.min(barLen, Math.round(stress * barLen));
  const stressBar = `[${"#".repeat(filled)}${"-".repeat(barLen - filled)}]`;
  const plateTags = plates
    .map((p) => `${p.color}${p.glyph}${ANSI.reset}(${p.stress.toFixed(2)})`)
    .join(" ");

  const header = `${ANSI.hud}${ANSI.bold}TECTONIC KEYSTROKE WORLD${ANSI.reset}  Keys: ${keyCount}  Last: '${lastChar}'  Rate: ${cadenceHz.toFixed(1)} k/s  Stress: ${stressBar}${ANSI.reset}`;
  const footer = `${ANSI.dim}Legend: ~ ocean  . shelf  , plains  ^/A/^^ ranges  :/~ fronts  |  Plates: ${plateTags}  |  Ctrl+C or ESC to quit${ANSI.reset}`;

  return `${ANSI.home}${header}\n${lines.join("\n")}\n${footer}`;
}

function main(): void {
  if (!process.stdin.isTTY) {
    console.error("Interactive TTY required to capture live keystrokes.");
    process.exit(1);
  }

  readline.emitKeypressEvents(process.stdin);
  process.stdin.setRawMode(true);
  process.stdout.write(ANSI.clear + ANSI.hideCursor);

  const plates = createPlates();
  const weather = createWeatherGrid();

  let lastKeyTime = performance.now();
  let smoothedIntervalMs = 450;
  let stress = 0.2;
  let keyCount = 0;
  let lastChar = " ";
  let targetPlateIdx = 0;

  const cleanup = () => {
    process.stdout.write(ANSI.showCursor + ANSI.reset + "\n");
    process.stdin.setRawMode(false);
    process.stdin.pause();
    process.exit(0);
  };

  process.on("SIGINT", cleanup);
  process.on("SIGTERM", cleanup);

  process.stdin.on("keypress", (str: string, key: readline.Key) => {
    if (key?.name === "escape" || (key?.ctrl && key?.name === "c")) {
      cleanup();
    }

    const now = performance.now();
    const dt = Math.max(25, Math.min(2000, now - lastKeyTime));
    lastKeyTime = now;

    // Exponentially smooth inter-keystroke interval to track typing rhythm
    const prevInterval = smoothedIntervalMs;
    smoothedIntervalMs = smoothedIntervalMs * 0.72 + dt * 0.28;
    const rhythmJitter = Math.min(1, Math.abs(dt - prevInterval) / 350);
    const speedBurst = Math.max(0, Math.min(1, (650 - smoothedIntervalMs) / 550));

    stress = Math.max(0.08, Math.min(1, stress * 0.8 + speedBurst * 0.28 + rhythmJitter * 0.14));
    keyCount += 1;
    lastChar = str && str.length === 1 && str >= " " ? str : (key?.name || "?").slice(0, 1);

    // Apply a directional impulse to the active plate based on character code
    const plate = plates[targetPlateIdx % plates.length];
    targetPlateIdx += 1;
    const code = str && str.length === 1 ? str.charCodeAt(0) : keyCount * 17;
    const angle = (code % 360) * (Math.PI / 180);
    plate.vx += Math.cos(angle) * (0.04 + stress * 0.12);
    plate.vy += Math.sin(angle) * (0.03 + stress * 0.09);
    plate.stress = Math.min(1, plate.stress + 0.08 + speedBurst * 0.12);

    // High-energy keystrokes or syncopated rhythms spawn weather fronts
    if (stress > 0.35 || keyCount % 4 === 0) {
      const elevNow = computeElevation(plates);
      spawnWeatherFront(weather, elevNow, plate.x, plate.y, 0.35 + stress * 0.85);
    }
  });

  const timer = setInterval(() => {
    const idleMs = performance.now() - lastKeyTime;
    if (idleMs > 300) {
      smoothedIntervalMs = Math.min(1500, smoothedIntervalMs * 0.95 + 600 * 0.05);
      stress = Math.max(0.05, stress * 0.94);
    }

    const cadenceHz = 1000 / Math.max(60, smoothedIntervalMs);
    stepPlates(plates, cadenceHz, stress);
    const elev = computeElevation(plates);
    stepWeather(weather, elev, stress);

    process.stdout.write(
      renderFrame(elev, weather, plates, cadenceHz, stress, keyCount, lastChar)
    );
  }, FPS_MS);

  timer.unref();
}

main();
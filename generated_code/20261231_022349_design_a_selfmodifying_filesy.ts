import * as fs from "fs";
import * as path from "path";
import * as os from "os";

// Configuration for the self-modifying ambient filesystem
const ROOT_DIR = path.join(os.tmpdir(), "ambient-fs-score");
const SAMPLE_RATE = 44100;
const STEP_MS = 240;
const SCALE_SEMITONES = [0, 2, 3, 5, 7, 9, 10, 12, 14, 15, 17, 19]; // D Dorian ambient scale
const BASE_FREQ = 146.83; // D3

interface VoiceState {
  dirPath: string;
  relName: string;
  freq: number;
  gateSteps: number;
  activeStep: number;
  density: number;
  pan: number;
  lastMtimeMs: number;
}

// Convert a semitone offset from BASE_FREQ into Hertz
function semitoneToHz(semitone: number): number {
  return BASE_FREQ * Math.pow(2, semitone / 12);
}

// Generate a Euclidean rhythm mask of length `steps` with `pulses` active hits
function euclideanGate(steps: number, pulses: number): boolean[] {
  const safeSteps = Math.max(2, Math.min(16, steps));
  const safePulses = Math.max(1, Math.min(safeSteps, pulses));
  const pattern: boolean[] = [];
  let bucket = 0;
  for (let i = 0; i < safeSteps; i++) {
    bucket += safePulses;
    if (bucket >= safeSteps) {
      bucket -= safeSteps;
      pattern.push(true);
    } else {
      pattern.push(false);
    }
  }
  return pattern;
}

// Compute recursive byte size and latest mtime for a directory
function inspectDirectory(dirPath: string): { totalBytes: number; latestMtimeMs: number; mode: number } {
  const stat = fs.statSync(dirPath);
  let totalBytes = 0;
  let latestMtimeMs = stat.mtimeMs;

  for (const entry of fs.readdirSync(dirPath, { withFileTypes: true })) {
    const fullPath = path.join(dirPath, entry.name);
    try {
      const entryStat = fs.statSync(fullPath);
      if (entryStat.mtimeMs > latestMtimeMs) latestMtimeMs = entryStat.mtimeMs;
      if (entry.isDirectory()) {
        const sub = inspectDirectory(fullPath);
        totalBytes += sub.totalBytes;
        if (sub.latestMtimeMs > latestMtimeMs) latestMtimeMs = sub.latestMtimeMs;
      } else if (entry.isFile()) {
        totalBytes += entryStat.size;
      }
    } catch {
      // Ignore transient files during edits
    }
  }

  return { totalBytes, latestMtimeMs, mode: stat.mode & 0o777 };
}

// Derive musical parameters from permissions (pitch), byte size (gate length), and mtime (rhythm density)
function deriveVoice(dirPath: string, root: string): VoiceState {
  const { totalBytes, latestMtimeMs, mode } = inspectDirectory(dirPath);
  const ownerBits = (mode >> 6) & 0b111;
  const groupBits = (mode >> 3) & 0b111;
  const otherBits = mode & 0b111;

  // Permissions map to a harmonic degree in the Dorian scale
  const scaleIndex = ((ownerBits * 3 + groupBits + otherBits) % SCALE_SEMITONES.length + SCALE_SEMITONES.length) % SCALE_SEMITONES.length;
  const freq = semitoneToHz(SCALE_SEMITONES[scaleIndex]);

  // Byte size shapes rhythmic subdivision (4 to 16 steps) and stereo pan
  const gateSteps = 4 + (totalBytes % 13);
  const pan = ((totalBytes % 200) / 100) - 1; // -1.0 (left) to +1.0 (right)

  // Recent timestamp proximity increases rhythmic density
  const ageSec = Math.max(0, (Date.now() - latestMtimeMs) / 1000);
  const recencyBoost = ageSec < 5 ? 4 : ageSec < 20 ? 2 : 0;
  const basePulses = 1 + (Math.floor(latestMtimeMs / 1000) % 4);
  const density = Math.min(gateSteps, basePulses + recencyBoost);

  const relName = path.relative(root, dirPath) || ".";
  return { dirPath, relName, freq, gateSteps, activeStep: 0, density, pan, lastMtimeMs: latestMtimeMs };
}

// Synthesize a stereo PCM buffer for one step across all active directory voices
function renderStepBuffer(voices: VoiceState[], durationSec: number): Buffer {
  const numSamples = Math.floor(SAMPLE_RATE * durationSec);
  const buf = Buffer.alloc(numSamples * 4); // 16-bit stereo = 4 bytes/sample

  const activeVoices = voices.filter((v) => {
    const mask = euclideanGate(v.gateSteps, v.density);
    return mask[v.activeStep % mask.length];
  });

  const gain = activeVoices.length > 0 ? 0.35 / Math.sqrt(activeVoices.length) : 0;

  for (let i = 0; i < numSamples; i++) {
    const t = i / SAMPLE_RATE;
    // Soft attack/release envelope per step to avoid clicks
    const env = Math.sin(Math.min(1, i / (SAMPLE_RATE * 0.02)) * (Math.PI / 2)) *
                Math.cos(Math.min(1, (numSamples - 1 - i) / (SAMPLE_RATE * 0.04)) * (Math.PI / 2));

    let left = 0;
    let right = 0;

    for (const v of activeVoices) {
      // Warm fundamental + fifth harmonic shimmer
      const wave = 0.75 * Math.sin(2 * Math.PI * v.freq * t) + 0.25 * Math.sin(2 * Math.PI * v.freq * 1.5 * t);
      const sample = wave * env * gain;
      const panAngle = ((v.pan + 1) * Math.PI) / 4;
      left += sample * Math.cos(panAngle);
      right += sample * Math.sin(panAngle);
    }

    const lInt = Math.max(-32768, Math.min(32767, Math.round(left * 32767)));
    const rInt = Math.max(-32768, Math.min(32767, Math.round(right * 32767)));
    buf.writeInt16LE(lInt, i * 4);
    buf.writeInt16LE(rInt, i * 4 + 2);
  }

  return buf;
}

// Wrap raw PCM samples in a standard RIFF WAV header
function toWav(pcm: Buffer): Buffer {
  const header = Buffer.alloc(44);
  const byteRate = SAMPLE_RATE * 4;
  header.write("RIFF", 0);
  header.writeUInt32LE(36 + pcm.length, 4);
  header.write("WAVE", 8);
  header.write("fmt ", 12);
  header.writeUInt32LE(16, 16);
  header.writeUInt16LE(1, 20); // PCM
  header.writeUInt16LE(2, 22); // Stereo
  header.writeUInt32LE(SAMPLE_RATE, 24);
  header.writeUInt32LE(byteRate, 28);
  header.writeUInt16LE(4, 32); // Block align
  header.writeUInt16LE(16, 34); // Bits per sample
  header.write("data", 36);
  header.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([header, pcm]);
}

// Bootstrap initial directories and files with varied permissions and content
function initFilesystem(root: string): void {
  fs.rmSync(root, { recursive: true, force: true });
  const specs: Array<{ rel: string; mode: number; content: string }> = [
    { rel: "pad-drone/seed.txt", mode: 0o755, content: "ambient harmonic foundation ".repeat(12) },
    { rel: "arpeggio/pulse.txt", mode: 0o750, content: "rhythmic gate sequence ".repeat(27) },
    { rel: "overtone/shimmer.txt", mode: 0o700, content: "high fifth overtone drift ".repeat(43) },
    { rel: "sub-bass/anchor.txt", mode: 0o555, content: "deep root anchor ".repeat(64) },
  ];

  for (const item of specs) {
    const fullFile = path.join(root, item.rel);
    const dir = path.dirname(fullFile);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(fullFile, item.content, "utf8");
    try {
      fs.chmodSync(dir, item.mode);
    } catch {
      // Ignore permission restrictions on platform
    }
  }
}

// Collect all directories recursively
function getAllDirs(dirPath: string): string[] {
  const dirs = [dirPath];
  for (const entry of fs.readdirSync(dirPath, { withFileTypes: true })) {
    if (entry.isDirectory()) {
      dirs.push(...getAllDirs(path.join(dirPath, entry.name)));
    }
  }
  return dirs;
}

// Self-modify the filesystem so browsing/editing organically alters permissions, sizes, and motifs
function selfModifyFilesystem(root: string, tick: number, voices: VoiceState[]): void {
  if (voices.length === 0) return;
  const target = voices[tick % voices.length];
  const motifFile = path.join(target.dirPath, "motif.log");

  // Append a motif entry, changing byte size and mtime timestamp
  const line = `[tick=${tick}] freq=${target.freq.toFixed(1)}Hz gate=${target.density}/${target.gateSteps}\n`;
  fs.appendFileSync(motifFile, line, "utf8");

  // Periodically cycle directory permissions to shift musical scale degrees
  if (tick % 6 === 0) {
    const nextModes = [0o755, 0o750, 0o700, 0o744, 0o711];
    const nextMode = nextModes[(tick / 6) % nextModes.length];
    try {
      fs.chmodSync(target.dirPath, nextMode);
    } catch {
      // Ignore if unsupported
    }
  }

  // Write live composition manifest at root
  const manifest = {
    tick,
    updatedAt: new Date().toISOString(),
    voices: voices.map((v) => ({
      dir: v.relName,
      freqHz: Number(v.freq.toFixed(2)),
      gate: `${v.density}/${v.gateSteps}`,
      step: v.activeStep,
    })),
  };
  fs.writeFileSync(path.join(root, "composition.json"), JSON.stringify(manifest, null, 2), "utf8");
}

function main(): void {
  initFilesystem(ROOT_DIR);

  const recordedChunks: Buffer[] = [];
  let tick = 0;
  let voices: VoiceState[] = getAllDirs(ROOT_DIR).map((d) => deriveVoice(d, ROOT_DIR));

  // Watch filesystem edits and directory listings to refresh voice parameters in real time
  fs.watch(ROOT_DIR, { recursive: true }, () => {
    const currentDirs = getAllDirs(ROOT_DIR);
    voices = currentDirs.map((d) => {
      const fresh = deriveVoice(d, ROOT_DIR);
      const prev = voices.find((v) => v.dirPath === d);
      if (prev) fresh.activeStep = prev.activeStep;
      return fresh;
    });
  });

  const interval = setInterval(() => {
    tick += 1;

    // Refresh voice metrics and advance each directory's Euclidean rhythm step
    voices = getAllDirs(ROOT_DIR).map((d) => {
      const fresh = deriveVoice(d, ROOT_DIR);
      const prev = voices.find((v) => v.dirPath === d);
      fresh.activeStep = prev ? (prev.activeStep + 1) % fresh.gateSteps : 0;
      return fresh;
    });

    // Self-modify filesystem every 3 ticks to evolve the ambient composition
    if (tick % 3 === 0) {
      selfModifyFilesystem(ROOT_DIR, tick, voices);
    }

    const stepBuf = renderStepBuffer(voices, STEP_MS / 1000);
    recordedChunks.push(stepBuf);

    const summary = voices
      .map((v) => `${v.relName}:${v.freq.toFixed(0)}Hz[${v.activeStep + 1}/${v.gateSteps}]`)
      .join(" | ");
    process.stdout.write(`\r[tick ${String(tick).padStart(2, "0")}] ${summary}`);

    // Render final WAV composition after 40 ticks (~9.6s) and exit cleanly
    if (tick >= 40) {
      clearInterval(interval);
      const wavPath = path.join(ROOT_DIR, "ambient-composition.wav");
      fs.writeFileSync(wavPath, toWav(Buffer.concat(recordedChunks)));
      process.stdout.write(`\nSaved self-composed WAV to: ${wavPath}\n`);
    }
  }, STEP_MS);
}

main();
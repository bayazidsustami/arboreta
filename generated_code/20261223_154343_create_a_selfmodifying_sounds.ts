import { execSync } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";

interface CommitScoreEvent {
  hash: string;
  subject: string;
  isMerge: boolean;
  notes: { freq: number; sustainSec: number; velocity: number }[];
  glitches: { offsetSec: number; freq: number; decaySec: number }[];
  dissonanceSwells: number;
}

interface EngineState {
  generation: number;
  lastRenderedHash: string | null;
  pitchTransposeSemitones: number;
  chaosFactor: number;
  totalNotesRendered: number;
}

const SAMPLE_RATE = 44100;
const STATE_FILE = path.resolve(process.cwd(), ".soundscape-state.json");
const SCORE_FILE = path.resolve(process.cwd(), "soundscape-score.json");
const OUTPUT_WAV = path.resolve(process.cwd(), "git-soundscape.wav");

// Pentatonic scale frequencies (C4 to A5) for melodic commit mapping
const SCALE_HZ = [
  261.63, 293.66, 329.63, 392.0, 440.0, 523.25, 587.33, 659.25, 783.99, 880.0,
];

// Dissonant intervals (minor 2nd, tritone, major 7th) for merge conflict swells
const DISSONANCE_RATIOS = [1, 16 / 15, 45 / 32, 15 / 8];

function loadOrEvolveState(latestHash: string | null): EngineState {
  let state: EngineState = {
    generation: 1,
    lastRenderedHash: null,
    pitchTransposeSemitones: 0,
    chaosFactor: 0.15,
    totalNotesRendered: 0,
  };

  if (fs.existsSync(STATE_FILE)) {
    state = { ...state, ...JSON.parse(fs.readFileSync(STATE_FILE, "utf8")) };
  }

  // Self-modification: evolve harmonic pitch and chaos when repo history advances
  if (latestHash && latestHash !== state.lastRenderedHash) {
    state.generation += 1;
    state.pitchTransposeSemitones = ((state.generation * 3) % 12) - 5;
    state.chaosFactor = Math.min(0.85, Number((state.chaosFactor + 0.07).toFixed(2)));
    state.lastRenderedHash = latestHash;
  }

  fs.writeFileSync(STATE_FILE, JSON.stringify(state, null, 2));
  return state;
}

function getGitCommits(limit = 24): { hash: string; subject: string; parents: string[] }[] {
  try {
    const raw = execSync(`git log -n ${limit} --format="%H%x1f%P%x1f%s%x1e"`, {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "ignore"],
    });
    return raw
      .split("\x1e")
      .map((entry) => entry.trim())
      .filter(Boolean)
      .map((entry) => {
        const [hash, parentsStr, subject] = entry.split("\x1f");
        return {
          hash: hash ?? "0000000",
          parents: (parentsStr ?? "").split(" ").filter(Boolean),
          subject: subject ?? "silent commit",
        };
      })
      .reverse();
  } catch {
    // Fallback score if executed outside a git repository
    return [
      { hash: "a1b2c3d", parents: ["0000000"], subject: "initiiate oooopen soundscape" },
      { hash: "e4f5g6h", parents: ["a1b2c3d", "0000000"], subject: "merge strkng brnch" },
    ];
  }
}

function detectMergeConflictsInRepo(): number {
  let conflictCount = 0;
  const scanDir = (dir: string, depth = 0) => {
    if (depth > 3) return;
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      if (entry.name === ".git" || entry.name === "node_modules") continue;
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        scanDir(full, depth + 1);
      } else if (entry.isFile()) {
        try {
          const content = fs.readFileSync(full, "utf8");
          const matches = content.match(/^<{7}|^={7}|^>{7}/gm);
          if (matches) conflictCount += matches.length;
        } catch {
          // Ignore binary files
        }
      }
    }
  };
  scanDir(process.cwd());
  return conflictCount;
}

function parseCommitToScore(
  commit: { hash: string; subject: string; parents: string[] },
  state: EngineState,
  conflictCount: number
): CommitScoreEvent {
  const transposeMult = Math.pow(2, state.pitchTransposeSemitones / 12);
  const notes: CommitScoreEvent["notes"] = [];
  const glitches: CommitScoreEvent["glitches"] = [];

  let cursorSec = 0;
  let vowelRun = 0;
  let consonantRun = 0;

  const flushVowels = () => {
    if (vowelRun > 0) {
      const pitchIndex = (vowelRun + commit.subject.length) % SCALE_HZ.length;
      const freq = SCALE_HZ[pitchIndex] * transposeMult;
      // Longer consecutive vowels sustain longer notes
      const sustainSec = Math.min(1.6, 0.14 * vowelRun);
      notes.push({ freq, sustainSec, velocity: Math.min(0.45, 0.14 + vowelRun * 0.05) });
      cursorSec += sustainSec * 0.65;
      vowelRun = 0;
    }
  };

  const flushConsonants = () => {
    // Consonant clusters of 2+ letters trigger sharp percussive glitches
    if (consonantRun >= 2) {
      const burstCount = Math.min(4, consonantRun - 1);
      for (let i = 0; i < burstCount; i++) {
        glitches.push({
          offsetSec: cursorSec + i * 0.045,
          freq: 1100 + ((consonantRun * 370 + i * 530) % 3400),
          decaySec: 0.035,
        });
      }
      cursorSec += burstCount * 0.045;
    } else if (consonantRun === 1) {
      cursorSec += 0.06;
    }
    consonantRun = 0;
  };

  for (const ch of commit.subject.toLowerCase()) {
    if (/[aeiou]/.test(ch)) {
      flushConsonants();
      vowelRun += 1;
    } else if (/[bcdfghjklmnpqrstvwxyz]/.test(ch)) {
      flushVowels();
      consonantRun += 1;
    } else {
      flushVowels();
      flushConsonants();
      cursorSec += 0.08;
    }
  }
  flushVowels();
  flushConsonants();

  const isMerge = commit.parents.length > 1 || /merge|conflict/i.test(commit.subject);
  const dissonanceSwells = (isMerge ? 1 : 0) + (conflictCount > 0 ? Math.min(3, conflictCount) : 0);

  return {
    hash: commit.hash.slice(0, 7),
    subject: commit.subject,
    isMerge,
    notes,
    glitches,
    dissonanceSwells,
  };
}

function synthesizeWav(events: CommitScoreEvent[], state: EngineState, outputPath: string): void {
  const totalNotes = events.reduce((acc, e) => acc + e.notes.length, 0);
  state.totalNotesRendered += totalNotes;
  fs.writeFileSync(STATE_FILE, JSON.stringify(state, null, 2));

  const durationSec = Math.max(4, events.length * 0.95 + 2.0);
  const totalSamples = Math.floor(durationSec * SAMPLE_RATE);
  const left = new Float64Array(totalSamples);
  const right = new Float64Array(totalSamples);

  let eventCursorSec = 0.2;

  for (let eIdx = 0; eIdx < events.length; eIdx++) {
    const ev = events[eIdx];
    const pan = (eIdx % 2 === 0 ? -0.35 : 0.35) * (0.5 + state.chaosFactor * 0.5);

    for (const note of ev.notes) {
      const startSample = Math.floor(eventCursorSec * SAMPLE_RATE);
      const lenSamples = Math.max(1, Math.floor(note.sustainSec * SAMPLE_RATE));
      for (let i = 0; i < lenSamples && startSample + i < totalSamples; i++) {
        const t = i / SAMPLE_RATE;
        const env = Math.sin(Math.PI * Math.min(1, i / lenSamples)) * Math.exp(-t * 1.4);
        // Warm triangle + subtle overtone
        const wave =
          (2 / Math.PI) * Math.asin(Math.sin(2 * Math.PI * note.freq * t)) * 0.75 +
          Math.sin(2 * Math.PI * note.freq * 2 * t) * 0.15;
        const sample = wave * env * note.velocity;
        left[startSample + i] += sample * (1 - Math.max(0, pan));
        right[startSample + i] += sample * (1 + Math.min(0, pan));
      }
      eventCursorSec += note.sustainSec * 0.55;
    }

    for (const glitch of ev.glitches) {
      const startSample = Math.floor((eventCursorSec + glitch.offsetSec) * SAMPLE_RATE);
      const lenSamples = Math.max(1, Math.floor(glitch.decaySec * SAMPLE_RATE));
      for (let i = 0; i < lenSamples && startSample + i < totalSamples; i++) {
        const t = i / SAMPLE_RATE;
        const env = Math.exp(-t * 95);
        // Deterministic pseudo-random metallic glitch burst
        const noise = Math.sin(i * 12.9898 + glitch.freq) * 43758.5453;
        const frac = noise - Math.floor(noise);
        const bitCrushed = Math.round((frac * 2 - 1) * (4 + state.chaosFactor * 12)) / 16;
        const tone = Math.sin(2 * Math.PI * glitch.freq * t) * 0.35;
        const sample = (bitCrushed + tone) * env * 0.35;
        left[startSample + i] += sample;
        right[startSample + i] -= sample * 0.7;
      }
    }

    // Dissonant harmonic swells for merge commits or active conflict markers
    if (ev.dissonanceSwells > 0) {
      const swellStart = Math.floor(eventCursorSec * SAMPLE_RATE);
      const swellDurSec = 1.1 * ev.dissonanceSwells;
      const swellLen = Math.floor(swellDurSec * SAMPLE_RATE);
      const baseFreq = 130.81 * Math.pow(2, state.pitchTransposeSemitones / 12);

      for (let i = 0; i < swellLen && swellStart + i < totalSamples; i++) {
        const t = i / SAMPLE_RATE;
        const norm = i / swellLen;
        const swellEnv = Math.sin(Math.PI * norm) * 0.22;
        let chord = 0;
        for (const ratio of DISSONANCE_RATIOS) {
          const detune = 1 + (state.chaosFactor * 0.015 * ratio);
          chord += Math.sin(2 * Math.PI * baseFreq * ratio * detune * t);
        }
        const sample = (chord / DISSONANCE_RATIOS.length) * swellEnv;
        left[swellStart + i] += sample;
        right[swellStart + i] += sample * 0.92;
      }
      eventCursorSec += swellDurSec * 0.6;
    }

    eventCursorSec += 0.35;
  }

  // Normalize peak to prevent clipping and write 16-bit PCM stereo WAV
  let peak = 1e-6;
  for (let i = 0; i < totalSamples; i++) {
    peak = Math.max(peak, Math.abs(left[i]), Math.abs(right[i]));
  }
  const gain = Math.min(0.92, 0.85 / peak);

  const dataBytes = totalSamples * 4;
  const header = Buffer.alloc(44);
  header.write("RIFF", 0);
  header.writeUInt32LE(36 + dataBytes, 4);
  header.write("WAVE", 8);
  header.write("fmt ", 12);
  header.writeUInt32LE(16, 16);
  header.writeUInt16LE(1, 20); // PCM
  header.writeUInt16LE(2, 22); // Stereo
  header.writeUInt32LE(SAMPLE_RATE, 24);
  header.writeUInt32LE(SAMPLE_RATE * 4, 28);
  header.writeUInt16LE(4, 32);
  header.writeUInt16LE(16, 34);
  header.write("data", 36);
  header.writeUInt32LE(dataBytes, 40);

  const pcm = Buffer.alloc(dataBytes);
  for (let i = 0; i < totalSamples; i++) {
    const lSample = Math.max(-1, Math.min(1, left[i] * gain));
    const rSample = Math.max(-1, Math.min(1, right[i] * gain));
    pcm.writeInt16LE(Math.round(lSample * 32767), i * 4);
    pcm.writeInt16LE(Math.round(rSample * 32767), i * 4 + 2);
  }

  fs.writeFileSync(outputPath, Buffer.concat([header, pcm]));
}

function main(): void {
  const commits = getGitCommits(24);
  const latestHash = commits.length > 0 ? commits[commits.length - 1].hash : null;
  const state = loadOrEvolveState(latestHash);
  const conflictCount = detectMergeConflictsInRepo();

  const scoreEvents = commits.map((c) => parseCommitToScore(c, state, conflictCount));
  synthesizeWav(scoreEvents, state, OUTPUT_WAV);

  // Persist generated score artifact so the engine mutates its own musical score on disk
  const scoreArtifact = {
    generatedAt: new Date().toISOString(),
    engineGeneration: state.generation,
    pitchTransposeSemitones: state.pitchTransposeSemitones,
    chaosFactor: state.chaosFactor,
    detectedConflictMarkers: conflictCount,
    outputAudioFile: path.basename(OUTPUT_WAV),
    events: scoreEvents,
  };
  fs.writeFileSync(SCORE_FILE, JSON.stringify(scoreArtifact, null, 2));

  console.log(
    `Gen ${state.generation} | Commits: ${scoreEvents.length} | Conflicts: ${conflictCount} | Wrote ${path.basename(OUTPUT_WAV)} & ${path.basename(SCORE_FILE)}`
  );
}

main();
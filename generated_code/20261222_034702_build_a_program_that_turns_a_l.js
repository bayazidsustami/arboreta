<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Radio Static Architectural Blueprint</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    html, body {
      width: 100%;
      height: 100%;
      overflow: hidden;
      background: #07192d;
      font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
      color: #d8ecff;
    }
    canvas { display: block; width: 100vw; height: 100vh; }
    #hud {
      position: fixed;
      top: 16px;
      left: 16px;
      display: flex;
      flex-wrap: wrap;
      gap: 10px;
      align-items: center;
      padding: 10px 14px;
      background: rgba(6, 22, 42, 0.76);
      border: 1px solid rgba(130, 198, 255, 0.28);
      backdrop-filter: blur(8px);
      z-index: 10;
    }
    button, input[type="text"] {
      background: rgba(16, 48, 84, 0.85);
      color: #e6f4ff;
      border: 1px solid rgba(145, 208, 255, 0.35);
      padding: 6px 10px;
      font-family: inherit;
      font-size: 12px;
      outline: none;
    }
    button { cursor: pointer; transition: background 0.15s ease; }
    button:hover { background: rgba(28, 76, 128, 0.95); }
    button.active { background: #1d6fa5; border-color: #8fd3ff; }
    input[type="text"] { width: 220px; }
    #telemetry {
      font-size: 11px;
      letter-spacing: 0.04em;
      color: #9ecdf7;
      margin-left: 4px;
    }
  </style>
</head>
<body>
  <div id="hud">
    <button id="btnSynth" class="active">Synth Radio Static</button>
    <button id="btnMic">Mic / Line-In</button>
    <input id="streamUrl" type="text" placeholder="Optional audio stream URL..." />
    <button id="btnStream">Load URL</button>
    <button id="btnReset">Redraft Grid</button>
    <span id="telemetry">STANDBY · CLICK ANY CONTROL TO INITIALIZE AUDIO</span>
  </div>
  <canvas id="blueprint"></canvas>

  <script>
    // Self-contained architectural blueprint engine driven by live/synthesized radio static
    const canvas = document.getElementById("blueprint");
    const ctx = canvas.getContext("2d");
    const telemetryEl = document.getElementById("telemetry");
    const btnSynth = document.getElementById("btnSynth");
    const btnMic = document.getElementById("btnMic");
    const btnStream = document.getElementById("btnStream");
    const btnReset = document.getElementById("btnReset");
    const streamUrlInput = document.getElementById("streamUrl");

    const GRID = 28;
    let width = 0, height = 0, cols = 0, rows = 0;

    // Audio state
    let audioCtx = null;
    let analyser = null;
    let freqData = null;
    let timeData = null;
    let sourceNode = null;
    let mediaEl = null;
    let micStream = null;
    let activeMode = "synth";

    // Architectural structures
    let walls = [];
    let cantilevers = [];
    let sparks = [];
    let scanY = 0;
    let lastTime = performance.now();

    function resize() {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      width = window.innerWidth;
      height = window.innerHeight;
      canvas.width = Math.floor(width * dpr);
      canvas.height = Math.floor(height * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      cols = Math.max(8, Math.floor(width / GRID));
      rows = Math.max(6, Math.floor(height / GRID));
      if (!walls.length) seedBlueprint();
    }

    function snap(v) {
      return Math.round(v / GRID) * GRID;
    }

    // Seed initial structural walls with integrity values that decay under noise bursts
    function seedBlueprint() {
      walls = [];
      cantilevers = [];
      sparks = [];

      const marginX = GRID * 3;
      const marginY = GRID * 3;
      const spanW = Math.max(GRID * 4, snap(width - marginX * 2));
      const spanH = Math.max(GRID * 4, snap(height - marginY * 2));

      // Outer perimeter & orthogonal bays
      const baysX = Math.max(2, Math.floor(spanW / (GRID * 5)));
      const baysY = Math.max(2, Math.floor(spanH / (GRID * 5)));
      const stepX = snap(spanW / baysX) || GRID * 5;
      const stepY = snap(spanH / baysY) || GRID * 5;

      for (let i = 0; i <= baysX; i++) {
        const x = marginX + i * stepX;
        walls.push({
          x1: x, y1: marginY,
          x2: x, y2: marginY + baysY * stepY,
          integrity: 1.0,
          thickness: i === 0 || i === baysX ? 3.2 : 2.0,
          erosion: 0
        });
      }

      for (let j = 0; j <= baysY; j++) {
        const y = marginY + j * stepY;
        walls.push({
          x1: marginX, y1: y,
          x2: marginX + baysX * stepX, y2: y,
          integrity: 1.0,
          thickness: j === 0 || j === baysY ? 3.2 : 2.0,
          erosion: 0
        });
      }
    }

    // Synthesize shifting shortwave radio static, carrier whistles, and squelch bursts
    function buildStaticSynth(ctx) {
      const bufferSize = ctx.sampleRate * 3;
      const noiseBuffer = ctx.createBuffer(1, bufferSize, ctx.sampleRate);
      const data = noiseBuffer.getChannelData(0);

      let b0 = 0, b1 = 0, b2 = 0;
      for (let i = 0; i < bufferSize; i++) {
        const white = Math.random() * 2 - 1;
        // Pink-ish crackle blend + impulse pops
        b0 = 0.997 * b0 + white * 0.029;
        b1 = 0.985 * b1 + white * 0.032;
        b2 = 0.950 * b2 + white * 0.048;
        const pop = Math.random() < 0.0018 ? (Math.random() * 2 - 1) * 2.6 : 0;
        data[i] = (b0 + b1 + b2 + white * 0.25) * 0.45 + pop;
      }

      const noise = ctx.createBufferSource();
      noise.buffer = noiseBuffer;
      noise.loop = true;

      const bandpass = ctx.createBiquadFilter();
      bandpass.type = "bandpass";
      bandpass.frequency.value = 1400;
      bandpass.Q.value = 1.4;

      // Sweeping tuning dial LFO
      const sweepLfo = ctx.createOscillator();
      sweepLfo.type = "sine";
      sweepLfo.frequency.value = 0.23;
      const sweepDepth = ctx.createGain();
      sweepDepth.gain.value = 1150;
      sweepLfo.connect(sweepDepth);
      sweepDepth.connect(bandpass.frequency);

      // Burst envelope LFO to create rhythmic static surges
      const burstGain = ctx.createGain();
      burstGain.gain.value = 0.45;
      const burstLfo = ctx.createOscillator();
      burstLfo.type = "sawtooth";
      burstLfo.frequency.value = 1.7;
      const burstDepth = ctx.createGain();
      burstDepth.gain.value = 0.35;
      burstLfo.connect(burstDepth);
      burstDepth.connect(burstGain.gain);

      // Subtle heterodyne carrier whistle
      const whistle = ctx.createOscillator();
      whistle.type = "triangle";
      whistle.frequency.value = 820;
      const whistleGain = ctx.createGain();
      whistleGain.gain.value = 0.03;

      noise.connect(bandpass);
      bandpass.connect(burstGain);
      whistle.connect(whistleGain);

      const master = ctx.createGain();
      master.gain.value = 0.35;
      burstGain.connect(master);
      whistleGain.connect(master);

      noise.start();
      sweepLfo.start();
      burstLfo.start();
      whistle.start();

      return {
        node: master,
        stop: () => {
          try { noise.stop(); sweepLfo.stop(); burstLfo.stop(); whistle.stop(); } catch (_) {}
          noise.disconnect(); sweepLfo.disconnect(); burstLfo.disconnect(); whistle.disconnect(); master.disconnect();
        }
      };
    }

    async function initAudio(mode) {
      if (!audioCtx) {
        audioCtx = new (window.AudioContext || window.webkitAudioContext)();
        analyser = audioCtx.createAnalyser();
        analyser.fftSize = 512;
        analyser.smoothingTimeConstant = 0.78;
        freqData = new Uint8Array(analyser.frequencyBinCount);
        timeData = new Uint8Array(analyser.fftSize);
        analyser.connect(audioCtx.destination);
      }
      if (audioCtx.state === "suspended") {
        await audioCtx.resume();
      }

      // Tear down previous source cleanly
      if (sourceNode && sourceNode.stop) {
        sourceNode.stop();
      } else if (sourceNode && sourceNode.node) {
        sourceNode.node.disconnect();
      }
      if (micStream) {
        micStream.getTracks().forEach(t => t.stop());
        micStream = null;
      }
      if (mediaEl) {
        mediaEl.pause();
        mediaEl.src = "";
        mediaEl = null;
      }

      activeMode = mode;
      [btnSynth, btnMic, btnStream].forEach(b => b.classList.remove("active"));

      if (mode === "synth") {
        btnSynth.classList.add("active");
        const synth = buildStaticSynth(audioCtx);
        synth.node.connect(analyser);
        sourceNode = synth;
        telemetryEl.textContent = "MODE: SYNTH STATIC · ERODING & DRAFTING";
      } else if (mode === "mic") {
        btnMic.classList.add("active");
        micStream = await navigator.mediaDevices.getUserMedia({ audio: true, video: false });
        const micNode = audioCtx.createMediaStreamSource(micStream);
        micNode.connect(analyser);
        sourceNode = { node: micNode };
        telemetryEl.textContent = "MODE: LIVE INPUT · ERODING & DRAFTING";
      } else if (mode === "stream") {
        const url = streamUrlInput.value.trim();
        if (!url) {
          telemetryEl.textContent = "ENTER A STREAM URL OR USE SYNTH STATIC";
          return;
        }
        btnStream.classList.add("active");
        mediaEl = new Audio();
        mediaEl.crossOrigin = "anonymous";
        mediaEl.src = url;
        await mediaEl.play();
        const elNode = audioCtx.createMediaElementSource(mediaEl);
        elNode.connect(analyser);
        sourceNode = { node: elNode };
        telemetryEl.textContent = "MODE: REMOTE STREAM · ERODING & DRAFTING";
      }
    }

    // Compute RMS energy and spectral band centroids/peaks
    function analyzeSpectrum() {
      if (!analyser) {
        // Gentle idle pulse before audio starts
        const t = performance.now() * 0.002;
        return {
          rms: 0.14 + 0.08 * Math.sin(t),
          burst: Math.max(0, Math.sin(t * 2.3) - 0.65) * 2.2,
          low: 0.2,
          mid: 0.25,
          high: 0.15,
          peakBin: 32,
          peakNorm: 0.25
        };
      }

      analyser.getByteFrequencyData(freqData);
      analyser.getByteTimeDomainData(timeData);

      let sumSq = 0;
      for (let i = 0; i < timeData.length; i++) {
        const v = (timeData[i] - 128) / 128;
        sumSq += v * v;
      }
      const rms = Math.min(1, Math.sqrt(sumSq / timeData.length) * 2.6);

      const len = freqData.length;
      const lowEnd = Math.floor(len * 0.2);
      const midEnd = Math.floor(len * 0.6);

      let lowSum = 0, midSum = 0, highSum = 0;
      let peakVal = 0, peakBin = 1;

      for (let i = 0; i < len; i++) {
        const val = freqData[i] / 255;
        if (val > peakVal) { peakVal = val; peakBin = i; }
        if (i < lowEnd) lowSum += val;
        else if (i < midEnd) midSum += val;
        else highSum += val;
      }

      const low = lowSum / Math.max(1, lowEnd);
      const mid = midSum / Math.max(1, midEnd - lowEnd);
      const high = highSum / Math.max(1, len - midEnd);
      const burst = Math.max(0, rms - 0.34) * 2.4;

      return { rms, burst, low, mid, high, peakBin, peakNorm: peakBin / len };
    }

    // Erode existing walls when a burst of static hits
    function erodeWalls(dt, spec) {
      if (spec.burst <= 0.02 && spec.rms < 0.25) return;

      for (let i = walls.length - 1; i >= 0; i--) {
        const w = walls[i];
        const wear = (spec.burst * 0.42 + spec.high * 0.14) * dt;
        w.integrity -= wear;
        w.erosion = Math.min(1, w.erosion + wear * 1.6);

        // Emit blueprint sparks along eroding segments
        if (spec.burst > 0.25 && Math.random() < spec.burst * 0.35) {
          const t = Math.random();
          const px = w.x1 + (w.x2 - w.x1) * t;
          const py = w.y1 + (w.y2 - w.y1) * t;
          sparks.push({
            x: px, y: py,
            vx: (Math.random() - 0.5) * 90,
            vy: (Math.random() - 0.5) * 90,
            life: 0.45 + Math.random() * 0.35
          });
        }

        // Split severely eroded walls into smaller broken segments or remove them
        if (w.integrity <= 0) {
          const segLen = Math.hypot(w.x2 - w.x1, w.y2 - w.y1);
          if (segLen > GRID * 3 && Math.random() < 0.45) {
            const mx = snap((w.x1 + w.x2) * 0.5);
            const my = snap((w.y1 + w.y2) * 0.5);
            walls.splice(i, 1,
              { x1: w.x1, y1: w.y1, x2: mx, y2: my, integrity: 0.45, thickness: 1.4, erosion: 0.5 },
              { x1: mx, y1: my, x2: w.x2, y2: w.y2, integrity: 0.45, thickness: 1.4, erosion: 0.5 }
            );
          } else {
            walls.splice(i, 1);
          }
        }
      }

      // Replenish baseline structural walls slowly so the blueprint never vanishes completely
      if (walls.length < 6) {
        seedBlueprint();
      }
    }

    // Draft new cantilevers anchored to surviving walls or grid nodes based on spectrum
    function draftCantilevers(dt, spec) {
      if (spec.rms < 0.16 && spec.burst <= 0.05) return;

      const spawnChance = (spec.rms * 0.85 + spec.burst * 1.4) * dt * 7.5;
      if (Math.random() < spawnChance && cantilevers.length < 64) {
        let anchorX, anchorY;
        if (walls.length > 0 && Math.random() < 0.78) {
          const anchorWall = walls[Math.floor(Math.random() * walls.length)];
          const frac = Math.random();
          anchorX = snap(anchorWall.x1 + (anchorWall.x2 - anchorWall.x1) * frac);
          anchorY = snap(anchorWall.y1 + (anchorWall.y2 - anchorWall.y1) * frac);
        } else {
          anchorX = (1 + Math.floor(Math.random() * Math.max(1, cols - 2))) * GRID;
          anchorY = (1 + Math.floor(Math.random() * Math.max(1, rows - 2))) * GRID;
        }

        // Map spectral bands to cantilever angle, reach, and strut style
        const angleSteps = [0, Math.PI / 2, Math.PI, -Math.PI / 2, Math.PI / 4, -Math.PI / 4];
        const bandIndex = Math.floor(spec.peakNorm * angleSteps.length) % angleSteps.length;
        const angle = angleSteps[bandIndex];
        const spanUnits = Math.max(2, Math.round(2 + spec.low * 5 + spec.mid * 4));
        const length = spanUnits * GRID;

        cantilevers.push({
          x: anchorX,
          y: anchorY,
          angle,
          targetLength: length,
          currentLength: GRID * 0.4,
          truss: spec.high > 0.28 || spec.burst > 0.35,
          life: 1.0,
          decayRate: 0.08 + spec.burst * 0.14
        });
      }

      for (let i = cantilevers.length - 1; i >= 0; i--) {
        const c = cantilevers[i];
        c.currentLength += (c.targetLength - c.currentLength) * Math.min(1, dt * 8);
        c.life -= c.decayRate * dt;
        if (c.life <= 0) {
          // Occasionally lock a mature cantilever into a permanent structural wall
          if (c.currentLength > GRID * 2.5 && Math.random() < 0.25) {
            const ex = snap(c.x + Math.cos(c.angle) * c.currentLength);
            const ey = snap(c.y + Math.sin(c.angle) * c.currentLength);
            walls.push({
              x1: c.x, y1: c.y, x2: ex, y2: ey,
              integrity: 0.72, thickness: 2.0, erosion: 0.15
            });
          }
          cantilevers.splice(i, 1);
        }
      }
    }

    function drawBlueprintGrid() {
      ctx.fillStyle = "#07192d";
      ctx.fillRect(0, 0, width, height);

      // Fine sub-grid
      ctx.strokeStyle = "rgba(110, 185, 255, 0.06)";
      ctx.lineWidth = 1;
      ctx.beginPath();
      for (let x = 0; x <= width; x += GRID) {
        ctx.moveTo(x, 0);
        ctx.lineTo(x, height);
      }
      for (let y = 0; y <= height; y += GRID) {
        ctx.moveTo(0, y);
        ctx.lineTo(width, y);
      }
      ctx.stroke();

      // Major architectural grid crosshairs every 4 cells
      const major = GRID * 4;
      ctx.strokeStyle = "rgba(145, 210, 255, 0.14)";
      ctx.beginPath();
      for (let x = 0; x <= width; x += major) {
        for (let y = 0; y <= height; y += major) {
          ctx.moveTo(x - 4, y);
          ctx.lineTo(x + 4, y);
          ctx.moveTo(x, y - 4);
          ctx.lineTo(x, y + 4);
        }
      }
      ctx.stroke();
    }

    function drawWalls() {
      for (const w of walls) {
        const alpha = Math.max(0.18, Math.min(1, w.integrity));
        ctx.save();
        ctx.strokeStyle = `rgba(218, 240, 255, ${alpha})`;
        ctx.lineWidth = w.thickness;
        ctx.lineCap = "square";

        // Dashed erosion fracture lines as integrity drops
        if (w.integrity < 0.75) {
          ctx.setLineDash([Math.max(3, w.integrity * 14), 5 + (1 - w.integrity) * 10]);
        }

        ctx.beginPath();
        ctx.moveTo(w.x1, w.y1);
        ctx.lineTo(w.x2, w.y2);
        ctx.stroke();

        // Corner node markers
        ctx.setLineDash([]);
        ctx.fillStyle = `rgba(140, 212, 255, ${alpha * 0.85})`;
        ctx.fillRect(w.x1 - 2.5, w.y1 - 2.5, 5, 5);
        ctx.fillRect(w.x2 - 2.5, w.y2 - 2.5, 5, 5);
        ctx.restore();
      }
    }

    function drawCantilevers() {
      for (const c of cantilevers) {
        const ex = c.x + Math.cos(c.angle) * c.currentLength;
        const ey = c.y + Math.sin(c.angle) * c.currentLength;
        const alpha = Math.max(0.1, Math.min(1, c.life));

        ctx.save();
        ctx.strokeStyle = `rgba(112, 224, 255, ${alpha})`;
        ctx.lineWidth = 2.2;
        ctx.beginPath();
        ctx.moveTo(c.x, c.y);
        ctx.lineTo(ex, ey);
        ctx.stroke();

        // Structural truss bracing for high-frequency bursts
        if (c.truss && c.currentLength > GRID) {
          const steps = Math.max(1, Math.floor(c.currentLength / GRID));
          const nx = -Math.sin(c.angle) * 7;
          const ny = Math.cos(c.angle) * 7;
          ctx.lineWidth = 1;
          ctx.strokeStyle = `rgba(165, 236, 255, ${alpha * 0.65})`;
          ctx.beginPath();
          for (let s = 0; s < steps; s++) {
            const t0 = (s / steps) * c.currentLength;
            const t1 = ((s + 1) / steps) * c.currentLength;
            const x0 = c.x + Math.cos(c.angle) * t0;
            const y0 = c.y + Math.sin(c.angle) * t0;
            const x1 = c.x + Math.cos(c.angle) * t1;
            const y1 = c.y + Math.sin(c.angle) * t1;
            const dir = s % 2 === 0 ? 1 : -1;
            ctx.moveTo(x0, y0);
            ctx.lineTo(x1 + nx * dir, y1 + ny * dir);
            ctx.lineTo(x1, y1);
          }
          ctx.stroke();
        }

        // Tip reticle
        ctx.strokeStyle = `rgba(255, 244, 175, ${alpha * 0.85})`;
        ctx.lineWidth = 1.2;
        ctx.strokeRect(ex - 3.5, ey - 3.5, 7, 7);
        ctx.restore();
      }
    }

    function drawSpectrumOverlay(dt, spec) {
      // Live frequency spectrum along bottom edge acting as an elevation datum
      if (freqData) {
        const barCount = Math.min(freqData.length, Math.floor(width / 4));
        const barW = width / barCount;
        for (let i = 0; i < barCount; i++) {
          const v = freqData[i] / 255;
          const h = v * 56;
          ctx.fillStyle = v > 0.65
            ? `rgba(255, 224, 130, ${0.35 + v * 0.5})`
            : `rgba(120, 205, 255, ${0.15 + v * 0.45})`;
          ctx.fillRect(i * barW, height - h, Math.max(1, barW - 1), h);
        }
      }

      // Scanning drafting line modulated by RMS
      scanY = (scanY + (35 + spec.rms * 180) * dt) % height;
      ctx.strokeStyle = `rgba(140, 215, 255, ${0.06 + spec.burst * 0.14})`;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(0, scanY);
      ctx.lineTo(width, scanY);
      ctx.stroke();

      // Erosion sparks
      for (let i = sparks.length - 1; i >= 0; i--) {
        const p = sparks[i];
        p.x += p.vx * dt;
        p.y += p.vy * dt;
        p.life -= dt;
        if (p.life <= 0) {
          sparks.splice(i, 1);
          continue;
        }
        ctx.fillStyle = `rgba(255, 232, 150, ${Math.min(1, p.life * 2)})`;
        ctx.fillRect(p.x - 1.5, p.y - 1.5, 3, 3);
      }
    }

    function loop(now) {
      const dt = Math.min(0.05, (now - lastTime) / 1000);
      lastTime = now;

      const spec = analyzeSpectrum();
      erodeWalls(dt, spec);
      draftCantilevers(dt, spec);

      drawBlueprintGrid();
      drawWalls();
      drawCantilevers();
      drawSpectrumOverlay(dt, spec);

      if (audioCtx && audioCtx.state === "running") {
        const statusTag = spec.burst > 0.35 ? "BURST EROSION" : "DRAFTING";
        telemetryEl.textContent =
          `${activeMode.toUpperCase()} · ${statusTag} · RMS ${(spec.rms * 100).toFixed(0)}% · WALLS ${walls.length} · CANTILEVERS ${cantilevers.length}`;
      }

      requestAnimationFrame(loop);
    }

    btnSynth.addEventListener("click", () => initAudio("synth"));
    btnMic.addEventListener("click", () => initAudio("mic").catch(() => {
      telemetryEl.textContent = "MIC PERMISSION DENIED · FALLING BACK TO SYNTH";
      initAudio("synth");
    }));
    btnStream.addEventListener("click", () => initAudio("stream").catch(() => {
      telemetryEl.textContent = "STREAM ERROR (CORS OR UNREACHABLE) · USING SYNTH";
      initAudio("synth");
    }));
    btnReset.addEventListener("click", () => {
      seedBlueprint();
      telemetryEl.textContent = "BLUEPRINT GRID REDRAFTED";
    });

    window.addEventListener("resize", resize);
    resize();
    requestAnimationFrame(loop);
  </script>
</body>
</html>
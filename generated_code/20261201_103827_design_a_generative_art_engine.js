// Self-contained Generative Topographic City Map Engine (HTML5 Canvas + Live News/Sentiment/Prime Factorization)
// Save as .html or paste into a browser console on a blank page to run immediately.

(() => {
  // --- 1. DOM & Canvas Setup ---
  document.body.style.margin = '0';
  document.body.style.overflow = 'hidden';
  document.body.style.backgroundColor = '#0a0e14';
  document.body.style.fontFamily = 'monospace';

  const canvas = document.createElement('canvas');
  const ctx = canvas.getContext('2d');
  document.body.appendChild(canvas);

  const hud = document.createElement('div');
  Object.assign(hud.style, {
    position: 'fixed', bottom: '16px', left: '16px', color: '#8be9fd',
    background: 'rgba(10, 14, 20, 0.85)', padding: '12px 16px',
    border: '1px solid rgba(139, 233, 253, 0.3)', borderRadius: '4px',
    pointerEvents: 'none', maxWidth: '520px', fontSize: '12px', lineHeight: '1.5'
  });
  document.body.appendChild(hud);

  let width, height, cols, rows;
  const RES = 14; // Grid resolution in pixels

  const resize = () => {
    width = canvas.width = window.innerWidth;
    height = canvas.height = window.innerHeight;
    cols = Math.ceil(width / RES) + 1;
    rows = Math.ceil(height / RES) + 1;
  };
  window.addEventListener('resize', resize);
  resize();

  // --- 2. Mathematical & Linguistic Engines ---

  // Compute prime factors of an integer
  const primeFactors = (n) => {
    const factors = [];
    let d = 2;
    let num = Math.max(2, Math.floor(Math.abs(n)));
    while (num >= d * d) {
      if (num % d === 0) {
        factors.push(d);
        num /= d;
      } else {
        d++;
      }
    }
    if (num > 1) factors.push(num);
    return factors;
  };

  // Lightweight emotional sentiment analyzer (-1.0 to +1.0)
  const LEXICON = {
    breakthrough: 0.9, peace: 0.8, surge: 0.5, hope: 0.7, discovery: 0.8,
    triumph: 0.9, growth: 0.6, unite: 0.7, miracle: 0.9, green: 0.4,
    crisis: -0.8, collapse: -0.9, war: -1.0, fear: -0.7, crash: -0.8,
    threat: -0.6, storm: -0.5, loss: -0.6, riot: -0.8, deficit: -0.5
  };

  const analyzeSentiment = (text) => {
    const words = text.toLowerCase().replace(/[^a-z\s]/g, '').split(/\s+/);
    let score = 0, hits = 0;
    for (const w of words) {
      if (LEXICON[w] !== undefined) {
        score += LEXICON[w];
        hits++;
      }
    }
    return hits === 0 ? (Math.sin(text.length) * 0.25) : Math.max(-1, Math.min(1, score / Math.sqrt(hits)));
  };

  // --- 3. Live News Stream & Harmonic Wave State ---

  const FALLBACK_HEADLINES = [
    "Quantum breakthrough sparks global hope for clean energy grid",
    "Market crash triggers fear of sudden economic collapse",
    "Deep sea discovery reveals ancient bioluminescent city",
    "Solar storm threatens satellite networks across northern hemisphere",
    "Historic peace treaty signed to unite rival coastal nations",
    "Urban architects unveil vertical forest triumph in mega-metropolis"
  ];

  let headlineQueue = [...FALLBACK_HEADLINES];
  let activeWaves = []; // Stores harmonic emitters derived from headlines
  let currentHeadline = "Initializing telemetry...";
  let currentSentiment = 0;
  let currentPrimes = [2, 3, 5];

  // Fetch live headlines from Reddit WorldNews JSON (CORS-friendly) with seamless fallback
  const fetchLiveNews = async () => {
    try {
      const res = await fetch('[https://www.reddit.com/r/worldnews/hot.json?limit=15](https://www.reddit.com/r/worldnews/hot.json?limit=15)');
      const json = await res.json();
      const titles = json.data.children.map(c => c.data.title).filter(Boolean);
      if (titles.length) headlineQueue = titles;
    } catch (_) {
      // Retain fallback queue silently if offline or rate-limited
    }
  };
  fetchLiveNews();
  setInterval(fetchLiveNews, 60000);

  // Convert a headline into topographic wave emitters via prime factorization & sentiment
  const ingestHeadline = () => {
    currentHeadline = headlineQueue.shift();
    headlineQueue.push(currentHeadline);

    // Hash string into a large integer for prime factorization
    const hash = currentHeadline.split('').reduce((acc, ch, i) => acc + ch.charCodeAt(0) * (i + 7), 1000);
    currentPrimes = primeFactors(hash);
    currentSentiment = analyzeSentiment(currentHeadline);

    // Spawn a new harmonic wave emitter for each prime factor
    const newEmitters = currentPrimes.slice(0, 6).map((prime, idx) => ({
      x: ((prime * 137.5) % 100) / 100, // Golden-angle spatial distribution
      y: ((prime * 293.3 + idx * 41) % 100) / 100,
      freq: Math.log2(prime + 1) * 4.5,
      amp: (0.4 + (idx % 3) * 0.2) * (currentSentiment >= 0 ? 1 : -1),
      phase: prime * 0.5,
      life: 1.0
    }));

    activeWaves.push(...newEmitters);
    if (activeWaves.length > 24) activeWaves.splice(0, activeWaves.length - 24);
  };

  ingestHeadline();
  setInterval(ingestHeadline, 4500);

  // --- 4. Topographic Elevation Field & Marching Squares ---

  // Compute elevation z at normalized coordinates (nx, ny) and time t
  const getElevation = (nx, ny, t) => {
    // Base urban grid structure (avenues & districts)
    let z = Math.sin(nx * Math.PI * 6) * Math.cos(ny * Math.PI * 6) * 0.15;

    // Superimpose prime-harmonic news waves
    for (let i = 0; i < activeWaves.length; i++) {
      const w = activeWaves[i];
      const dx = nx - w.x;
      const dy = ny - w.y;
      const dist = Math.sqrt(dx * dx + dy * dy) + 0.001;
      const decay = Math.exp(-dist * 3.2) * w.life;
      z += Math.sin(dist * w.freq * Math.PI - t * 1.5 + w.phase) * w.amp * decay;
    }
    return z;
  };

  // Linear interpolation for smooth contour vertices
  const lerp = (a, b, t) => a + (b - a) * t;

  // --- 5. Main Render Loop ---

  let time = 0;
  const render = () => {
    time += 0.015;

    // Decay older wave emitters gently
    for (let i = activeWaves.length - 1; i >= 0; i--) {
      activeWaves[i].life *= 0.996;
      if (activeWaves[i].life < 0.05) activeWaves.splice(i, 1);
    }

    // Subtle trail fade for cartographic persistence
    ctx.fillStyle = 'rgba(10, 14, 20, 0.35)';
    ctx.fillRect(0, 0, width, height);

    // Sample scalar elevation grid
    const grid = new Float32Array(cols * rows);
    for (let y = 0; y < rows; y++) {
      for (let x = 0; x < cols; x++) {
        grid[y * cols + x] = getElevation(x / cols, y / rows, time);
      }
    }

    // Draw elevation contour isolines using Marching Squares
    const LEVELS = 14;
    for (let l = 0; l < LEVELS; l++) {
      const threshold = -0.8 + (l / (LEVELS - 1)) * 1.6;
      const isMajor = l % 3 === 0;

      // Color shifts between cool cyan/indigo (negative/abyssal) and warm amber/emerald (positive/peaks)
      const hue = threshold > 0
        ? lerp(165, 38, Math.min(1, threshold + currentSentiment * 0.3))
        : lerp(210, 280, Math.min(1, Math.abs(threshold)));

      ctx.strokeStyle = `hsla(${hue}, 85%, ${isMajor ? 62 : 42}%, ${isMajor ? 0.85 : 0.35})`;
      ctx.lineWidth = isMajor ? 1.5 : 0.75;
      ctx.beginPath();

      for (let y = 0; y < rows - 1; y++) {
        for (let x = 0; x < cols - 1; x++) {
          const i0 = y * cols + x;
          const v0 = grid[i0];
          const v1 = grid[i0 + 1];
          const v2 = grid[i0 + cols + 1];
          const v3 = grid[i0 + cols];

          const state = (v0 > threshold ? 8 : 0) |
                        (v1 > threshold ? 4 : 0) |
                        (v2 > threshold ? 2 : 0) |
                        (v3 > threshold ? 1 : 0);

          if (state === 0 || state === 15) continue;

          const px = x * RES;
          const py = y * RES;

          const a = [px + RES * ((threshold - v0) / (v1 - v0)), py];
          const b = [px + RES, py + RES * ((threshold - v1) / (v2 - v1))];
          const c = [px + RES * ((threshold - v3) / (v2 - v3)), py + RES];
          const d = [px, py + RES * ((threshold - v0) / (v3 - v0))];

          const line = (p1, p2) => {
            ctx.moveTo(p1[0], p1[1]);
            ctx.lineTo(p2[0], p2[1]);
          };

          switch (state) {
            case 1: case 14: line(c, d); break;
            case 2: case 13: line(b, c); break;
            case 3: case 12: line(b, d); break;
            case 4: case 11: line(a, b); break;
            case 5: line(a, d); line(b, c); break;
            case 6: case 9: line(a, c); break;
            case 7: case 8: line(a, d); break;
            case 10: line(a, b); line(c, d); break;
          }
        }
      }
      ctx.stroke();
    }

    // Render city district beacons at active prime epicenters
    for (const w of activeWaves) {
      if (w.life > 0.4) {
        const bx = w.x * width;
        const by = w.y * height;
        ctx.fillStyle = w.amp > 0 ? `rgba(255, 184, 108, ${w.life})` : `rgba(139, 233, 253, ${w.life})`;
        ctx.fillRect(bx - 2, by - 2, 4, 4);
      }
    }

    // Update Telemetry HUD
    const sentimentLabel = currentSentiment > 0.15 ? 'EUPHORIC (+)' : currentSentiment < -0.15 ? 'TURBULENT (-)' : 'NEUTRAL (~)';
    hud.innerHTML = `
      <div style="color:#50fa7b;font-weight:bold;margin-bottom:4px;">CHRONO-TOPOGRAPHY // LIVE PULSE</div>
      <div style="color:#f8f8f2;margin-bottom:6px;">"${currentHeadline}"</div>
      <div>SENTIMENT: <span style="color:#ffb86c">${sentimentLabel} [${currentSentiment.toFixed(2)}]</span></div>
      <div>PRIME HARMONICS: <span style="color:#bd93f9">[${currentPrimes.join(' × ')}]</span></div>
    `;

    requestAnimationFrame(render);
  };

  render();
})();
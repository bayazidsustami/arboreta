// Topological Membrane Routing Engine: packets slide along elevation gradients
// under gravity and friction, stretching and tearing mesh links under heavy
// traffic until administrators weld across tears or fold distant shortcuts.

interface Vec2 {
  x: number;
  y: number;
}

interface Node {
  id: number;
  gx: number;
  gy: number;
  pos: Vec2;
  /** Elevation / gravitational potential (lower = deeper well / stronger pull) */
  elevation: number;
  /** Sink / destination node id if this node acts as a gravity well sink */
  isSink?: boolean;
  /** Administrative fold shortcut target node id */
  foldedTo?: number;
}

interface Link {
  a: number;
  b: number;
  restLength: number;
  strain: number;
  load: number;
  torn: boolean;
  welded: boolean;
}

interface Packet {
  id: number;
  nodeId: number;
  destId: number;
  vel: Vec2;
  pos: Vec2;
  hops: number;
  delivered: boolean;
  dropped: boolean;
}

interface AdminAction {
  tick: number;
  kind: "WELD" | "FOLD";
  description: string;
}

export class MembraneRoutingEngine {
  readonly cols: number;
  readonly rows: number;
  readonly gravity: number;
  readonly friction: number;
  readonly tearThreshold: number;

  nodes: Node[] = [];
  links: Link[] = [];
  packets: Packet[] = [];
  actions: AdminAction[] = [];
  tick = 0;

  private nextPacketId = 1;
  private rngState = 0x5f3759df;

  constructor(options?: {
    cols?: number;
    rows?: number;
    gravity?: number;
    friction?: number;
    tearThreshold?: number;
  }) {
    this.cols = options?.cols ?? 6;
    this.rows = options?.rows ?? 5;
    this.gravity = options?.gravity ?? 1.4;
    this.friction = options?.friction ?? 0.22;
    this.tearThreshold = options?.tearThreshold ?? 1.85;
    this.initMesh();
  }

  private rand(): number {
    // Deterministic fast PRNG (xorshift32) for reproducible runs
    let x = this.rngState;
    x ^= x << 13;
    x ^= x >>> 17;
    x ^= x << 5;
    this.rngState = x >>> 0;
    return this.rngState / 0xffffffff;
  }

  private initMesh(): void {
    this.nodes = [];
    this.links = [];
    const spacing = 10.0;

    for (let y = 0; y < this.rows; y++) {
      for (let x = 0; x < this.cols; x++) {
        const id = y * this.cols + x;
        const isSink = x === this.cols - 1 && y === this.rows - 1;
        // Gentle baseline slope toward the bottom-right sink well
        const baseSlope = (this.cols - 1 - x + (this.rows - 1 - y)) * 0.35;
        this.nodes.push({
          id,
          gx: x,
          gy: y,
          pos: { x: x * spacing, y: y * spacing },
          elevation: isSink ? -6.0 : baseSlope,
          isSink,
        });
      }
    }

    const idx = (x: number, y: number) => y * this.cols + x;
    for (let y = 0; y < this.rows; y++) {
      for (let x = 0; x < this.cols; x++) {
        const a = idx(x, y);
        if (x + 1 < this.cols) {
          this.links.push({
            a,
            b: idx(x + 1, y),
            restLength: spacing,
            strain: 0,
            load: 0,
            torn: false,
            welded: false,
          });
        }
        if (y + 1 < this.rows) {
          this.links.push({
            a,
            b: idx(x, y + 1),
            restLength: spacing,
            strain: 0,
            load: 0,
            torn: false,
            welded: false,
          });
        }
      }
    }
  }

  /** Injects a burst of packets and depresses source/destination wells on the membrane */
  injectTrafficBurst(count: number, sourceId = 0, destId?: number): void {
    const target = destId ?? this.nodes.length - 1;
    for (let i = 0; i < count; i++) {
      const src = this.nodes[sourceId];
      // Traffic weight creates local membrane sag around active sources
      src.elevation -= 0.12;
      this.packets.push({
        id: this.nextPacketId++,
        nodeId: sourceId,
        destId: target,
        pos: { ...src.pos },
        vel: { x: 0, y: 0 },
        hops: 0,
        delivered: false,
        dropped: false,
      });
    }
  }

  private findLink(u: number, v: number): Link | undefined {
    return this.links.find(
      (l) => (l.a === u && l.b === v) || (l.a === v && l.b === u)
    );
  }

  private activeNeighbors(nodeId: number): { neighborId: number; link?: Link; folded?: boolean }[] {
    const out: { neighborId: number; link?: Link; folded?: boolean }[] = [];
    const node = this.nodes[nodeId];

    if (node.foldedTo !== undefined) {
      out.push({ neighborId: node.foldedTo, folded: true });
    }

    for (const l of this.links) {
      if (l.torn) continue;
      if (l.a === nodeId) out.push({ neighborId: l.b, link: l });
      else if (l.b === nodeId) out.push({ neighborId: l.a, link: l });
    }
    return out;
  }

  /** Moves packets along gravitational slope minus friction, stretching links under load */
  private stepPackets(): void {
    for (const link of this.links) {
      link.load *= 0.65; // decay previous tick traffic load
    }

    for (const pkt of this.packets) {
      if (pkt.delivered || pkt.dropped) continue;

      if (pkt.nodeId === pkt.destId || this.nodes[pkt.nodeId].isSink) {
        pkt.delivered = true;
        continue;
      }

      const curr = this.nodes[pkt.nodeId];
      const candidates = this.activeNeighbors(pkt.nodeId);

      if (candidates.length === 0) {
        // Isolated island with no active edges or fold shortcuts
        pkt.dropped = true;
        continue;
      }

      // Pick neighbor with steepest downward gravitational pull toward destination
      let bestChoice = candidates[0];
      let bestScore = -Infinity;

      for (const c of candidates) {
        const nb = this.nodes[c.neighborId];
        const drop = curr.elevation - nb.elevation;
        const dxDest = this.nodes[pkt.destId].pos.x - nb.pos.x;
        const dyDest = this.nodes[pkt.destId].pos.y - nb.pos.y;
        const distToDest = Math.hypot(dxDest, dyDest) + 1e-5;
        const progress = (Math.hypot(this.nodes[pkt.destId].pos.x - curr.pos.x, this.nodes[pkt.destId].pos.y - curr.pos.y) - distToDest);

        // Gravity pulls downhill; sink/destination attraction biases slope; tiny jitter breaks ties
        const score = drop * this.gravity + progress * 0.45 + this.rand() * 0.08;
        if (score > bestScore) {
          bestScore = score;
          bestChoice = c;
        }
      }

      const next = this.nodes[bestChoice.neighborId];
      const dx = next.pos.x - curr.pos.x;
      const dy = next.pos.y - curr.pos.y;
      const dist = Math.hypot(dx, dy) || 1;
      const dirX = dx / dist;
      const dirY = dy / dist;

      const slopeForce = Math.max(0.15, (curr.elevation - next.elevation) * this.gravity + 0.6);
      // Apply friction opposing current velocity
      pkt.vel.x = (pkt.vel.x + dirX * slopeForce) * (1 - this.friction);
      pkt.vel.y = (pkt.vel.y + dirY * slopeForce) * (1 - this.friction);

      pkt.pos.x += pkt.vel.x;
      pkt.pos.y += pkt.vel.y;
      pkt.hops += 1;

      // Record traffic load and stretch the traversed link
      if (bestChoice.link) {
        bestChoice.link.load += 0.35;
        bestChoice.link.strain += bestChoice.link.load * 0.22;
      }

      // Advance logical node once packet crosses midpoint toward neighbor
      if (Math.hypot(pkt.pos.x - curr.pos.x, pkt.pos.y - curr.pos.y) >= dist * 0.5) {
        pkt.nodeId = next.id;
        pkt.pos = { ...next.pos };
        // Heavy traffic subtly warps the membrane downward
        next.elevation -= 0.04;
      }

      if (pkt.hops > this.cols * this.rows * 6) {
        pkt.dropped = true;
      }
    }
  }

  /** Relaxes elastic strain and tears links that exceed the membrane yield threshold */
  private deformAndTearMesh(): void {
    for (const link of this.links) {
      if (link.torn) continue;

      // Welded seams are reinforced with higher tear resistance
      const limit = link.welded ? this.tearThreshold * 1.85 : this.tearThreshold;
      if (link.strain >= limit) {
        link.torn = true;
        // Snap node positions slightly outward around the tear
        const na = this.nodes[link.a];
        const nb = this.nodes[link.b];
        const dx = nb.pos.x - na.pos.x;
        const dy = nb.pos.y - na.pos.y;
        const len = Math.hypot(dx, dy) || 1;
        na.pos.x -= (dx / len) * 0.8;
        na.pos.y -= (dy / len) * 0.8;
        nb.pos.x += (dx / len) * 0.8;
        nb.pos.y += (dy / len) * 0.8;
      } else {
        // Gentle elastic recovery when unloaded
        link.strain = Math.max(0, link.strain - 0.05);
      }
    }
  }

  /**
   * Administrator intervention:
   * - Welds torn edges so packets can cross gaps again.
   * - Folds distant or congested regions together to create topological shortcuts.
   */
  adminWeldAndFold(): void {
    for (const link of this.links) {
      if (link.torn) {
        link.torn = false;
        link.welded = true;
        link.strain = 0.2;
        link.load = 0;

        // Pull torn endpoints back together
        const na = this.nodes[link.a];
        const nb = this.nodes[link.b];
        const midX = (na.pos.x + nb.pos.x) * 0.5;
        const midY = (na.pos.y + nb.pos.y) * 0.5;
        na.pos.x = na.pos.x * 0.4 + midX * 0.6;
        na.pos.y = na.pos.y * 0.4 + midY * 0.6;
        nb.pos.x = nb.pos.x * 0.4 + midX * 0.6;
        nb.pos.y = nb.pos.y * 0.4 + midY * 0.6;

        this.actions.push({
          tick: this.tick,
          kind: "WELD",
          description: `Welded torn link (${link.a} <-> ${link.b}) with reinforced seam`,
        });
      }
    }

    // Fold top-left ingress zone toward a deeper mid-lower shortcut node if torn paths exist
    const tornCount = this.links.filter((l) => l.torn).length;
    const hasFold = this.nodes.some((n) => n.foldedTo !== undefined);
    if (!hasFold && tornCount === 0 && this.tick >= 6) {
      const foldFrom = this.nodes[1];
      const foldTo = this.nodes[this.nodes.length - 2];
      foldFrom.foldedTo = foldTo.id;
      // Bring folded coordinates closer in topological space to represent a crease/fold
      foldFrom.pos.x = foldTo.pos.x - 4.0;
      foldFrom.pos.y = foldTo.pos.y - 4.0;
      foldFrom.elevation = foldTo.elevation + 1.5;

      this.actions.push({
        tick: this.tick,
        kind: "FOLD",
        description: `Folded membrane node ${foldFrom.id} shortcut -> node ${foldTo.id}`,
      });
    }
  }

  step(): void {
    this.tick += 1;
    this.stepPackets();
    this.deformAndTearMesh();
  }

  summary(): string {
    const delivered = this.packets.filter((p) => p.delivered).length;
    const dropped = this.packets.filter((p) => p.dropped).length;
    const inflight = this.packets.length - delivered - dropped;
    const torn = this.links.filter((l) => l.torn).length;
    const welded = this.links.filter((l) => l.welded).length;
    const folded = this.nodes.filter((n) => n.foldedTo !== undefined).length;
    return (
      `t=${String(this.tick).padStart(2, "0")} | ` +
      `pkts: ${delivered} ok, ${inflight} moving, ${dropped} drop | ` +
      `mesh: ${torn} torn, ${welded} welded, ${folded} folded`
    );
  }
}

function runSimulation(): void {
  const engine = new MembraneRoutingEngine({
    cols: 6,
    rows: 5,
    gravity: 1.35,
    friction: 0.2,
    tearThreshold: 1.75,
  });

  for (let t = 1; t <= 24; t++) {
    // Spike traffic early and mid-run to stretch and tear the membrane
    if (t === 1) engine.injectTrafficBurst(28, 0, engine.nodes.length - 1);
    if (t === 4) engine.injectTrafficBurst(32, 0, engine.nodes.length - 1);
    if (t === 13) engine.injectTrafficBurst(24, 2, engine.nodes.length - 1);

    engine.step();

    // Administrators weld tears at t=6, and fold a shortcut at t=11
    if (t === 6 || t === 11) {
      engine.adminWeldAndFold();
    }

    console.log(engine.summary());
  }

  console.log("\n--- Administrative Interventions ---");
  for (const act of engine.actions) {
    console.log(`[t=${act.tick}] ${act.kind}: ${act.description}`);
  }
}

runSimulation();
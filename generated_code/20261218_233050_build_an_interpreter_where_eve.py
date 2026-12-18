import math
import random
from dataclasses import dataclass, field


# A spatial token in a 2D code canvas that holds both a source instruction and coordinates.
@dataclass
class CodeToken:
    op: str
    arg: object
    x: float
    y: float
    mutations: int = 0

    def __repr__(self) -> str:
        mut = f"~{self.mutations}" if self.mutations else ""
        return f"[{self.op} {self.arg} @({self.x:.1f},{self.y:.1f}){mut}]"


# A particle moving through the 2D canvas under the current variable-induced gravity field.
@dataclass
class Particle:
    x: float
    y: float
    vx: float = 0.0
    vy: float = 0.0
    mass: float = 1.0
    trail: list[tuple[float, float]] = field(default_factory=list)

    def step(self, gx: float, gy: float, dt: float = 0.1, damping: float = 0.99) -> None:
        # Apply gravity acceleration and velocity damping to keep orbits lively.
        self.vx = (self.vx + gx * dt) * damping
        self.vy = (self.vy + gy * dt) * damping
        self.x += self.vx * dt
        self.y += self.vy * dt
        self.trail.append((round(self.x, 2), round(self.y, 2)))


class GravityCodeInterpreter:
    # Allowed instructions that colliding particles can mutate nearby tokens into.
    MUTATION_POOL: list[tuple[str, object]] = [
        ("INC", 1),
        ("DEC", 1),
        ("MUL", 2),
        ("ADD", 3),
        ("SPAWN", 1),
        ("NOP", 0),
    ]

    def __init__(self, collision_radius: float = 2.2) -> None:
        self.vars: dict[str, float] = {}
        # Gravity vector (gx, gy) on the 2D canvas; defaults to gentle downward pull.
        self.gx: float = 0.0
        self.gy: float = -1.0
        self.collision_radius = collision_radius
        self.tokens: list[CodeToken] = []
        self.particles: list[Particle] = [Particle(x=0.0, y=5.0, vx=1.2, vy=0.0, mass=1.5)]
        self.pc: int = 0
        self.trace: list[str] = []

    def load_program(self, raw_instructions: list[tuple[str, object, float, float]]) -> None:
        # Populate the 2D canvas with positioned instructions.
        self.tokens = [CodeToken(op=op, arg=arg, x=x, y=y) for op, arg, x, y in raw_instructions]
        self.pc = 0

    def _recompute_gravity(self) -> None:
        # Every variable assignment warps the 2D gravity field using its name and numeric value.
        gx = 0.0
        gy = -1.0
        for idx, (name, val) in enumerate(sorted(self.vars.items())):
            angle = sum(ord(ch) * (i + 1) for i, ch in enumerate(name)) * 0.37 + idx
            magnitude = math.tanh(val / 10.0) * 4.5
            gx += math.cos(angle) * magnitude
            gy += math.sin(angle) * magnitude
        self.gx = round(gx, 4)
        self.gy = round(gy, 4)

    def assign(self, name: str, value: float) -> None:
        # Bind or update a variable and immediately alter canvas gravity.
        self.vars[name] = float(value)
        self._recompute_gravity()
        self.trace.append(f"VAR {name}={self.vars[name]:g} -> gravity=({self.gx}, {self.gy})")

    def _mutate_nearby_tokens(self, particle: Particle, rng: random.Random) -> None:
        # Particles within collision_radius of a token collide and potentially mutate its instruction.
        for token in self.tokens:
            dist = math.hypot(particle.x - token.x, particle.y - token.y)
            if dist <= self.collision_radius:
                # Elastic-like deflection on impact.
                nx = (particle.x - token.x) / max(dist, 1e-5)
                ny = (particle.y - token.y) / max(dist, 1e-5)
                particle.vx = abs(particle.vx) * nx * 1.4 + 0.5
                particle.vy = abs(particle.vy) * ny * 1.4 + 0.5

                # Mutation probability scales with particle speed and local gravity strength.
                speed = math.hypot(particle.vx, particle.vy)
                grav_mag = math.hypot(self.gx, self.gy)
                if rng.random() < min(0.85, 0.25 + 0.12 * speed + 0.05 * grav_mag):
                    new_op, new_arg = rng.choice(self.MUTATION_POOL)
                    old_repr = repr(token)
                    token.op = new_op
                    token.arg = new_arg
                    token.mutations += 1
                    self.trace.append(f"COLLISION mutated {old_repr} -> {repr(token)}")

    def _step_physics_and_mutations(self, rng: random.Random) -> None:
        # Advance all particles under current gravity and check for token collisions.
        for p in list(self.particles):
            p.step(self.gx, self.gy)
            self._mutate_nearby_tokens(p, rng)

    def run(self, max_steps: int = 30, seed: int = 42) -> None:
        rng = random.Random(seed)
        steps = 0

        while self.tokens and steps < max_steps:
            self.pc %= len(self.tokens)
            tok = self.tokens[self.pc]
            self._step_physics_and_mutations(rng)

            # Re-fetch token in case a collision just mutated it.
            op, arg = tok.op, tok.arg
            self.trace.append(f"STEP {steps:02d} pc={self.pc} exec {repr(tok)}")

            if op == "SET":
                var_name, val = arg  # type: ignore[misc]
                self.assign(str(var_name), float(val))
            elif op == "ADD":
                target = str(arg)
                self.assign(target, self.vars.get(target, 0.0) + 1.0)
            elif op == "INC":
                target = str(arg) if isinstance(arg, str) else next(iter(self.vars), "x")
                self.assign(target, self.vars.get(target, 0.0) + float(arg if isinstance(arg, (int, float)) else 1.0))
            elif op == "DEC":
                target = str(arg) if isinstance(arg, str) else next(iter(self.vars), "x")
                self.assign(target, self.vars.get(target, 0.0) - float(arg if isinstance(arg, (int, float)) else 1.0))
            elif op == "MUL":
                factor = float(arg) if isinstance(arg, (int, float)) else 2.0
                for k in list(self.vars):
                    self.assign(k, self.vars[k] * factor)
            elif op == "SPAWN":
                # Spawn a new particle near the token's coordinates.
                if len(self.particles) < 8:
                    self.particles.append(
                        Particle(
                            x=tok.x + rng.uniform(-0.8, 0.8),
                            y=tok.y + rng.uniform(-0.8, 0.8),
                            vx=rng.uniform(-2.0, 2.0),
                            vy=rng.uniform(0.5, 2.5),
                            mass=1.0,
                        )
                    )
                    self.trace.append(f"SPAWN particle # {len(self.particles)} at ({tok.x:.1f}, {tok.y:.1f})")
            elif op == "JUMP":
                self.pc = int(arg) % len(self.tokens)
                steps += 1
                continue
            # "NOP" does nothing.

            self.pc += 1
            steps += 1


if __name__ == "__main__":
    # Sample 2D program: (opcode, argument, x, y)
    program = [
        ("SET", ("alpha", 4.0), 1.0, 4.0),
        ("SET", ("beta", -6.0), 3.0, 2.0),
        ("ADD", "alpha", 0.5, 1.5),
        ("SPAWN", 1, -1.5, 3.0),
        ("SET", ("gamma", 9.0), 2.5, -1.0),
        ("JUMP", 0, 0.0, 0.0),
    ]

    interp = GravityCodeInterpreter(collision_radius=2.5)
    interp.load_program(program)
    interp.run(max_steps=18, seed=7)

    print("=== EXECUTION & MUTATION LOG ===")
    for line in interp.trace:
        print(line)

    print("\n=== FINAL VARIABLES & GRAVITY ===")
    print("Variables:", interp.vars)
    print(f"Gravity: ({interp.gx}, {interp.gy})")

    print("\n=== FINAL 2D TOKEN CANVAS ===")
    for idx, t in enumerate(interp.tokens):
        print(f"  [{idx}] {t}")

    print("\n=== PARTICLES ===")
    for idx, p in enumerate(interp.particles):
        print(f"  Particle {idx}: pos=({p.x:.2f}, {p.y:.2f}) vel=({p.vx:.2f}, {p.vy:.2f}) trail_len={len(p.trail)}")
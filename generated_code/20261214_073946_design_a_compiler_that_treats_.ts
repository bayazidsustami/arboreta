// Tidal Compiler: treats indentation depth as tidal height and pauses execution
// whenever the simulated tide rises above an active variable's name elevation.

type Expr =
  | { kind: "num"; value: number }
  | { kind: "var"; name: string }
  | { kind: "bin"; op: "+" | "-" | "*" | "/"; left: Expr; right: Expr };

type Stmt =
  | { kind: "let"; name: string; expr: Expr; indent: number }
  | { kind: "print"; expr: Expr; indent: number }
  | { kind: "return"; expr: Expr; indent: number };

interface FnDecl {
  name: string;
  params: string[];
  body: Stmt[];
}

interface Program {
  fns: Map<string, FnDecl>;
  topLevel: Stmt[];
}

type PauseReason = {
  variable: string;
  varElevation: number;
  tideHeight: number;
  indent: number;
};

type StepResult =
  | { status: "stepped"; output?: string; tideHeight: number }
  | { status: "paused"; reason: PauseReason; tideHeight: number }
  | { status: "halted"; returnValue?: number; tideHeight: number };

// Maps a variable name to a deterministic elevation (higher = more buoyant / resistant to submergence).
function variableElevation(name: string): number {
  let score = 0;
  for (let i = 0; i < name.length; i++) {
    score += (name.charCodeAt(i) - 96) * 0.35 + (i + 1) * 0.6;
  }
  return Number(Math.max(1.0, score % 12 + 1.5).toFixed(2));
}

// Converts indentation spaces into base tidal height, modulated by a gentle harmonic swell.
function computeTideHeight(indentSpaces: number, tick: number, swellAmp = 1.2): number {
  const indentLevel = indentSpaces / 2;
  const swell = Math.sin(tick * 0.85) * swellAmp;
  return Number(Math.max(0, indentLevel * 2.2 + swell).toFixed(2));
}

// --- Lexer & Parser ---

function parseProgram(source: string): Program {
  const lines = source
    .split(/\r?\n/)
    .filter((line) => line.trim().length > 0 && !line.trim().startsWith("#"));

  const fns = new Map<string, FnDecl>();
  const topLevel: Stmt[] = [];
  let currentFn: FnDecl | null = null;

  for (const rawLine of lines) {
    const indent = rawLine.match(/^[ ]*/)?.[0].length ?? 0;
    const trimmed = rawLine.trim();

    const fnMatch = trimmed.match(/^fn\s+([a-zA-Z_]\w*)\s*\(([^)]*)\)\s*:$/);
    if (fnMatch) {
      const params = fnMatch[2]
        .split(",")
        .map((p) => p.trim())
        .filter(Boolean);
      currentFn = { name: fnMatch[1], params, body: [] };
      fns.set(currentFn.name, currentFn);
      continue;
    }

    if (currentFn && indent === 0) {
      currentFn = null;
    }

    const stmt = parseStmt(trimmed, indent);
    if (currentFn) {
      currentFn.body.push(stmt);
    } else {
      topLevel.push(stmt);
    }
  }

  return { fns, topLevel };
}

function parseStmt(text: string, indent: number): Stmt {
  const letMatch = text.match(/^let\s+([a-zA-Z_]\w*)\s*=\s*(.+)$/);
  if (letMatch) {
    return { kind: "let", name: letMatch[1], expr: parseExpr(letMatch[2]), indent };
  }
  if (text.startsWith("print ")) {
    return { kind: "print", expr: parseExpr(text.slice(6).trim()), indent };
  }
  if (text.startsWith("return ")) {
    return { kind: "return", expr: parseExpr(text.slice(7).trim()), indent };
  }
  throw new Error(`Syntax error at indent ${indent}: "${text}"`);
}

function parseExpr(input: string): Expr {
  const tokens = input.match(/\d+(?:\.\d+)?|[a-zA-Z_]\w*|[+\-*/()]/g) ?? [];
  let pos = 0;

  const peek = () => tokens[pos];
  const consume = () => tokens[pos++];

  function parseAddSub(): Expr {
    let left = parseMulDiv();
    while (peek() === "+" || peek() === "-") {
      const op = consume() as "+" | "-";
      left = { kind: "bin", op, left, right: parseMulDiv() };
    }
    return left;
  }

  function parseMulDiv(): Expr {
    let left = parsePrimary();
    while (peek() === "*" || peek() === "/") {
      const op = consume() as "*" | "/";
      left = { kind: "bin", op, left, right: parsePrimary() };
    }
    return left;
  }

  function parsePrimary(): Expr {
    const tok = consume();
    if (!tok) throw new Error("Unexpected end of expression");
    if (/^\d+(?:\.\d+)?$/.test(tok)) return { kind: "num", value: Number(tok) };
    if (/^[a-zA-Z_]\w*$/.test(tok)) return { kind: "var", name: tok };
    if (tok === "(") {
      const expr = parseAddSub();
      if (consume() !== ")") throw new Error("Expected ')'");
      return expr;
    }
    throw new Error(`Unexpected token "${tok}"`);
  }

  return parseAddSub();
}

// --- Tidal Virtual Machine ---

interface Frame {
  fnName: string;
  stmts: Stmt[];
  pc: number;
  locals: Map<string, number>;
  trackedNames: string[];
}

class TidalVM {
  private frames: Frame[] = [];
  private tick = 0;
  private lastReturn: number | undefined;

  constructor(private program: Program) {
    this.frames.push({
      fnName: "<main>",
      stmts: program.topLevel,
      pc: 0,
      locals: new Map(),
      trackedNames: [],
    });
  }

  private evalExpr(expr: Expr, locals: Map<string, number>): number {
    switch (expr.kind) {
      case "num":
        return expr.value;
      case "var":
        return locals.get(expr.name) ?? 0;
      case "bin": {
        const l = this.evalExpr(expr.left, locals);
        const r = this.evalExpr(expr.right, locals);
        if (expr.op === "+") return l + r;
        if (expr.op === "-") return l - r;
        if (expr.op === "*") return l * r;
        if (r === 0) throw new Error("Division by zero");
        return l / r;
      }
    }
  }

  // Checks if current tidal height submerges any variable name in the active function frame.
  private findSubmergedVariable(frame: Frame, tideHeight: number): PauseReason | null {
    if (frame.fnName === "<main>") return null;
    for (const varName of frame.trackedNames) {
      const elev = variableElevation(varName);
      if (tideHeight > elev) {
        return {
          variable: varName,
          varElevation: elev,
          tideHeight,
          indent: frame.stmts[frame.pc]?.indent ?? 0,
        };
      }
    }
    return null;
  }

  step(): StepResult {
    this.tick++;
    const frame = this.frames[this.frames.length - 1];
    if (!frame) {
      return { status: "halted", returnValue: this.lastReturn, tideHeight: 0 };
    }

    if (frame.pc >= frame.stmts.length) {
      this.frames.pop();
      if (this.frames.length === 0) {
        return { status: "halted", returnValue: this.lastReturn, tideHeight: 0 };
      }
      return { status: "stepped", tideHeight: 0 };
    }

    const stmt = frame.stmts[frame.pc];
    const tideHeight = computeTideHeight(stmt.indent, this.tick);

    // Pause execution without advancing pc if tide rises above a function variable's name elevation.
    const submerged = this.findSubmergedVariable(frame, tideHeight);
    if (submerged) {
      return { status: "paused", reason: submerged, tideHeight };
    }

    frame.pc++;

    if (stmt.kind === "let") {
      const val = this.evalExpr(stmt.expr, frame.locals);
      frame.locals.set(stmt.name, val);
      if (!frame.trackedNames.includes(stmt.name)) {
        frame.trackedNames.push(stmt.name);
      }
      return { status: "stepped", tideHeight };
    }

    if (stmt.kind === "print") {
      const val = this.evalExpr(stmt.expr, frame.locals);
      return { status: "stepped", output: `${val}`, tideHeight };
    }

    if (stmt.kind === "return") {
      this.lastReturn = this.evalExpr(stmt.expr, frame.locals);
      this.frames.pop();
      return { status: "stepped", output: `=> ${this.lastReturn}`, tideHeight };
    }

    return { status: "stepped", tideHeight };
  }

  run(maxSteps = 40): void {
    let pauses = 0;
    for (let i = 0; i < maxSteps; i++) {
      const res = this.step();
      if (res.status === "paused") {
        pauses++;
        console.log(
          `[PAUSED  | tide=${res.tideHeight.toFixed(2)}] Tide rose above fn var "${res.reason.variable}" (elev=${res.reason.varElevation.toFixed(2)}) at indent ${res.reason.indent}`
        );
      } else if (res.status === "stepped") {
        if (res.output !== undefined) {
          console.log(`[OUTPUT  | tide=${res.tideHeight.toFixed(2)}] ${res.output}`);
        }
      } else if (res.status === "halted") {
        console.log(`[HALTED  | pauses=${pauses}] Final value: ${res.returnValue ?? "none"}`);
        return;
      }
    }
    console.log(`[MAX_STEPS reached after ${pauses} tidal pauses]`);
  }
}

// --- Demo ---

const sampleCode = `
fn waveCalc(a, b):
  let x = a + b
    let z = x * 2
      print z
  return x + z

let seed = 4
print seed
`;

// Inject a synthetic function call frame by seeding locals & body directly for standalone execution.
const program = parseProgram(sampleCode);
const vm = new TidalVM(program);
const fn = program.fns.get("waveCalc")!;
(vm as unknown as { frames: Frame[] }).frames.push({
  fnName: fn.name,
  stmts: fn.body,
  pc: 0,
  locals: new Map([
    ["a", 3],
    ["b", 5],
  ]),
  trackedNames: [...fn.params],
});

vm.run();
// Filesystem Virtual Machine (FSVM)
// - Directories act as named registers (holding numeric values via child count or stamped entry).
// - Symlinks act as jump instructions (e.g., "JMP:/path", "JZ:/path", "JNZ:/path").
// - Executing a file mutates its inode timestamps (atime, mtime, ctime), and the
//   delta/tick of its inode clock advances the program counter (PC).

class Inode {
  constructor(id, kind, { target = null, initialTick = 1000 } = {}) {
    this.id = id;
    this.kind = kind; // "dir" | "file" | "symlink"
    this.target = target;
    this.atime = initialTick; // last access -> PC step source
    this.mtime = initialTick; // last modification -> mutation epoch
    this.ctime = initialTick; // inode status change -> execution counter
    this.execCount = 0;
  }

  // Executing a file mutates its own inode timestamps and returns the advance step
  execute(clockStep = 1) {
    this.execCount += 1;
    const step = Math.max(1, clockStep);
    this.atime += step;
    this.mtime += step * this.execCount;
    this.ctime += 1;
    return step;
  }
}

class FilesystemVM {
  constructor() {
    this.nextInodeId = 1;
    this.nodes = new Map(); // path -> Inode
    this.children = new Map(); // dirPath -> Set<childPath>
    this.pc = 0;
    this.halted = false;
    this.output = [];
    this.mkdir("/");
  }

  norm(p) {
    if (!p.startsWith("/")) p = "/" + p;
    const parts = [];
    for (const seg of p.split("/")) {
      if (!seg || seg === ".") continue;
      if (seg === "..") parts.pop();
      else parts.push(seg);
    }
    return "/" + parts.join("/");
  }

  parentOf(p) {
    const n = this.norm(p);
    if (n === "/") return null;
    const idx = n.lastIndexOf("/");
    return idx === 0 ? "/" : n.slice(0, idx);
  }

  attachChild(childPath) {
    const parent = this.parentOf(childPath);
    if (parent && this.children.has(parent)) {
      this.children.get(parent).add(childPath);
    }
  }

  mkdir(path) {
    const p = this.norm(path);
    if (!this.nodes.has(p)) {
      this.nodes.set(p, new Inode(this.nextInodeId++, "dir"));
      this.children.set(p, new Set());
      this.attachChild(p);
    }
    return p;
  }

  mkfile(path, initialTick = 1000) {
    const p = this.norm(path);
    this.mkdir(this.parentOf(p) || "/");
    const node = new Inode(this.nextInodeId++, "file", { initialTick });
    this.nodes.set(p, node);
    this.attachChild(p);
    return node;
  }

  symlink(linkPath, target) {
    const p = this.norm(linkPath);
    this.mkdir(this.parentOf(p) || "/");
    const node = new Inode(this.nextInodeId++, "symlink", { target });
    this.nodes.set(p, node);
    this.attachChild(p);
    return node;
  }

  // Directory register value is the count of entries inside it
  readReg(regPath) {
    const p = this.norm(regPath);
    const set = this.children.get(p);
    return set ? set.size : 0;
  }

  // Mutate a directory register to hold value `n` by adding/removing register slot entries
  writeReg(regPath, n) {
    const p = this.norm(regPath);
    this.mkdir(p);
    const targetVal = Math.max(0, Math.floor(n));
    const set = this.children.get(p);
    while (set.size < targetVal) {
      const slot = `${p === "/" ? "" : p}/_bit_${this.nextInodeId}`;
      this.nodes.set(slot, new Inode(this.nextInodeId++, "file"));
      set.add(slot);
    }
    while (set.size > targetVal) {
      const first = set.values().next().value;
      set.delete(first);
      this.nodes.delete(first);
    }
  }

  addReg(regPath, delta) {
    this.writeReg(regPath, this.readReg(regPath) + delta);
  }

  // Resolve instruction at current PC (addresses live under /code/<pc>)
  fetchInstruction(pc) {
    const prefix = `/code/${pc}`;
    for (const [path, node] of this.nodes) {
      if (path === prefix || path.startsWith(prefix + "_")) {
        return { path, node };
      }
    }
    return null;
  }

  // Follow a symbolic link instruction: e.g. "JMP:/code/4", "JZ:/reg/acc:/code/6", "HALT"
  evalSymlink(symNode) {
    const spec = symNode.target || "HALT";
    symNode.atime += 1;
    symNode.ctime += 1;

    if (spec === "HALT") {
      this.halted = true;
      return null;
    }
    if (spec.startsWith("JMP:")) {
      return Number(spec.slice(4));
    }
    if (spec.startsWith("JZ:") || spec.startsWith("JNZ:")) {
      const isZeroJump = spec.startsWith("JZ:");
      const rest = spec.slice(isZeroJump ? 3 : 4);
      const colon = rest.indexOf(":");
      const reg = rest.slice(0, colon);
      const dest = Number(rest.slice(colon + 1));
      const val = this.readReg(reg);
      const cond = isZeroJump ? val === 0 : val !== 0;
      return cond ? dest : null;
    }
    return null;
  }

  step() {
    if (this.halted) return false;
    const inst = this.fetchInstruction(this.pc);
    if (!inst) {
      this.halted = true;
      return false;
    }

    const { path, node } = inst;
    if (node.kind === "symlink") {
      const jumpedTo = this.evalSymlink(node);
      if (this.halted) return false;
      this.pc = jumpedTo !== null ? jumpedTo : this.pc + 1;
      return true;
    }

    if (node.kind === "file") {
      // Convention in filename: /code/<pc>_<OP>_<ARG1>_<ARG2>
      // Supported ops: INC:/reg, DEC:/reg, PRINT:/reg, STEP:<n>
      const base = path.split("/").pop();
      const parts = base.split("_");
      const op = parts[1];
      const arg1 = parts[2];

      let advance = 1;
      if (op === "INC" && arg1) {
        this.addReg(arg1, 1);
        advance = node.execute(1);
      } else if (op === "DEC" && arg1) {
        this.addReg(arg1, -1);
        advance = node.execute(1);
      } else if (op === "PRINT" && arg1) {
        this.output.push(this.readReg(arg1));
        advance = node.execute(1);
      } else if (op === "STEP" && arg1) {
        advance = node.execute(Number(arg1) || 1);
      } else {
        advance = node.execute(1);
      }

      this.pc += advance;
      return true;
    }

    this.pc += 1;
    return true;
  }

  run(maxSteps = 200) {
    let steps = 0;
    while (!this.halted && steps < maxSteps) {
      this.step();
      steps++;
    }
    return {
      pc: this.pc,
      halted: this.halted,
      steps,
      output: this.output,
      registers: {
        acc: this.readReg("/reg/acc"),
        loop: this.readReg("/reg/loop"),
      },
    };
  }
}

// --- Demo Program: Compute 3 * 4 = 12 using directory registers, file inode PC advance, and symlink jumps ---
const vm = new FilesystemVM();

// Registers (directories)
vm.mkdir("/reg/acc");
vm.writeReg("/reg/loop", 3); // outer loop count = 3

// Program under /code
// PC 0: if /reg/loop == 0 jump to PC 5 (done)
vm.symlink("/code/0_jz", "JZ:/reg/loop:5");
// PC 1: add 4 to /reg/acc (4 sequential INC files, each advancing PC by 1 via inode execution)
vm.mkfile("/code/1_INC_/reg/acc");
vm.mkfile("/code/2_INC_/reg/acc");
vm.mkfile("/code/3_INC_/reg/acc");
vm.mkfile("/code/4_INC_/reg/acc");
// PC 5: decrement /reg/loop
vm.mkfile("/code/5_DEC_/reg/loop");
// PC 6: jump back to PC 0
vm.symlink("/code/6_jmp", "JMP:0");
// PC 7: print /reg/acc and halt
vm.mkfile("/code/7_PRINT_/reg/acc");
vm.symlink("/code/8_halt", "HALT");

// Fix target jump PC 5 -> 7 so loop exit lands on PRINT at PC 7
vm.nodes.get("/code/0_jz").target = "JZ:/reg/loop:7";

const result = vm.run();
const sampleFileInode = vm.nodes.get("/code/1_INC_/reg/acc");

console.log("VM Result:", result);
console.log("Sample File Inode after execution:", {
  path: "/code/1_INC_/reg/acc",
  execCount: sampleFileInode.execCount,
  atime: sampleFileInode.atime,
  mtime: sampleFileInode.mtime,
  ctime: sampleFileInode.ctime,
});
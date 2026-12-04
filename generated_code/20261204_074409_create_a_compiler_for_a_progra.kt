import kotlin.math.PI
import kotlin.math.abs

// Physical coordinate on a rotating vinyl record: radius (inches) and base angle (degrees 0..360).
data class VinylCoord(val radius: Double, val baseAngle: Double) {
    fun currentAngle(rotationDeg: Double): Double = ((baseAngle + rotationDeg) % 360.0 + 360.0) % 360.0
    override fun toString(): String = "r(${"%.2f".format(radius)})@a(${"%.1f".format(baseAngle)}°)"
}

// Angular sector around the platter carrying a musical harmonic order (1 = fundamental, 2 = octave, 3 = fifth/twelfth, etc.).
data class HarmonicSector(
    val index: Int,
    val startDeg: Double,
    val endDeg: Double,
    val harmonic: Int,
    val noteName: String
) {
    fun contains(angleDeg: Double): Boolean {
        val a = ((angleDeg % 360.0) + 360.0) % 360.0
        return if (startDeg <= endDeg) a >= startDeg && a < endDeg else a >= startDeg || a < endDeg
    }
}

// Compiled bytecode instructions for GrooveLang.
sealed interface Op {
    data class SetCoord(val coord: VinylCoord, val expr: Expr) : Op
    data class PrintCoord(val coord: VinylCoord) : Op
    data class CallFn(val name: String, val args: List<Expr>) : Op
    data class ReturnVal(val expr: Expr) : Op
    data class JumpIfZero(val expr: Expr, val targetPc: Int) : Op
    data class Jump(val targetPc: Int) : Op
}

sealed interface Expr {
    data class Num(val value: Double) : Expr
    data class ReadCoord(val coord: VinylCoord) : Expr
    data class Add(val left: Expr, val right: Expr) : Expr
    data class Sub(val left: Expr, val right: Expr) : Expr
    data class Mul(val left: Expr, val right: Expr) : Expr
    data class Lt(val left: Expr, val right: Expr) : Expr
}

data class FunctionDef(val name: String, val params: List<VinylCoord>, val ops: List<Op>)

data class CompiledProgram(
    val functions: Map<String, FunctionDef>,
    val mainOps: List<Op>
)

// Lexer & Recursive-Descent Compiler from GrooveLang source into bytecode.
class GrooveCompiler(private val source: String) {
    private var pos = 0

    fun compile(): CompiledProgram {
        val functions = mutableMapOf<String, FunctionDef>()
        val mainOps = mutableListOf<Op>()
        skipWhitespaceAndComments()
        while (pos < source.length) {
            if (peekWord("fn")) {
                val fn = parseFunction()
                functions[fn.name] = fn
            } else {
                mainOps += parseStatement(mainOps, functions)
            }
            skipWhitespaceAndComments()
        }
        return CompiledProgram(functions, mainOps)
    }

    private fun parseFunction(): FunctionDef {
        expectWord("fn")
        val name = parseIdent()
        expect('(')
        val params = mutableListOf<VinylCoord>()
        skipWhitespaceAndComments()
        while (peek() != ')') {
            params += parseCoord()
            skipWhitespaceAndComments()
            if (peek() == ',') {
                pos++
                skipWhitespaceAndComments()
            }
        }
        expect(')')
        expect('{')
        val ops = mutableListOf<Op>()
        skipWhitespaceAndComments()
        while (peek() != '}') {
            ops += parseStatement(ops, emptyMap())
            skipWhitespaceAndComments()
        }
        expect('}')
        return FunctionDef(name, params, ops)
    }

    private fun parseStatement(ops: MutableList<Op>, functions: Map<String, FunctionDef>): Op {
        skipWhitespaceAndComments()
        return when {
            peekWord("ret") -> {
                expectWord("ret")
                Op.ReturnVal(parseExpr())
            }
            peekWord("spin_print") -> {
                expectWord("spin_print")
                Op.PrintCoord(parseCoord())
            }
            peekWord("loop_lt") -> {
                // Syntax: loop_lt <lhs> <rhs> { ... }
                expectWord("loop_lt")
                val lhs = parseExpr()
                val rhs = parseExpr()
                val loopStart = ops.size
                val jumpIfDoneIdx = ops.size
                ops += Op.JumpIfZero(Expr.Lt(lhs, rhs), -1) // Placeholder target
                expect('{')
                skipWhitespaceAndComments()
                while (peek() != '}') {
                    ops += parseStatement(ops, functions)
                    skipWhitespaceAndComments()
                }
                expect('}')
                ops += Op.Jump(loopStart)
                val afterLoop = ops.size
                ops[jumpIfDoneIdx] = Op.JumpIfZero(Expr.Lt(lhs, rhs), afterLoop)
                ops.removeAt(jumpIfDoneIdx).let { first ->
                    // Re-insert cleanly with exact indices
                    ops.add(jumpIfDoneIdx, first)
                    recomputeLoopTargets(ops, loopStart, afterLoop)
                }
                ops.last()
            }
            peek() == 'r' && lookaheadIsCoord() -> {
                val coord = parseCoord()
                skipWhitespaceAndComments()
                expect('=')
                if (peekIdentLookaheadCall()) {
                    val fnName = parseIdent()
                    val args = parseArgList()
                    // Store result into coord via a synthetic call + assignment convention
                    Op.SetCoord(coord, Expr.Add(Expr.Num(0.0), Expr.Num(0.0))).also {
                        ops += Op.CallFn(fnName, args)
                        // Last return register is captured by SetCoord when expr is ReadCoord("ret")
                    }
                    Op.SetCoord(coord, Expr.ReadCoord(VinylCoord(-1.0, -1.0)))
                } else {
                    Op.SetCoord(coord, parseExpr())
                }
            }
            else -> {
                val fnName = parseIdent()
                Op.CallFn(fnName, parseArgList())
            }
        }
    }

    private fun recomputeLoopTargets(ops: MutableList<Op>, loopStart: Int, afterLoop: Int) {
        for (i in loopStart until afterLoop) {
            val op = ops[i]
            if (op is Op.JumpIfZero && op.targetPc == -1) {
                ops[i] = op.copy(targetPc = afterLoop)
            }
        }
    }

    private fun parseArgList(): List<Expr> {
        expect('(')
        val args = mutableListOf<Expr>()
        skipWhitespaceAndComments()
        while (peek() != ')') {
            args += parseExpr()
            skipWhitespaceAndComments()
            if (peek() == ',') {
                pos++
                skipWhitespaceAndComments()
            }
        }
        expect(')')
        return args
    }

    // Variable names are physical vinyl coordinates: r<radius>@a<angle>
    fun parseCoord(): VinylCoord {
        skipWhitespaceAndComments()
        expect('r')
        val radius = parseNumber()
        expect('@')
        expect('a')
        val angle = parseNumber()
        return VinylCoord(radius, angle)
    }

    private fun parseExpr(): Expr = parseComparison()

    private fun parseComparison(): Expr {
        var expr = parseTerm()
        skipWhitespaceAndComments()
        if (peek() == '<') {
            pos++
            expr = Expr.Lt(expr, parseTerm())
        }
        return expr
    }

    private fun parseTerm(): Expr {
        var expr = parseFactor()
        while (true) {
            skipWhitespaceAndComments()
            expr = when (peek()) {
                '+' -> { pos++; Expr.Add(expr, parseFactor()) }
                '-' -> { pos++; Expr.Sub(expr, parseFactor()) }
                else -> return expr
            }
        }
    }

    private fun parseFactor(): Expr {
        var expr = parsePrimary()
        while (true) {
            skipWhitespaceAndComments()
            expr = when (peek()) {
                '*' -> { pos++; Expr.Mul(expr, parsePrimary()) }
                else -> return expr
            }
        }
    }

    private fun parsePrimary(): Expr {
        skipWhitespaceAndComments()
        return when {
            peek() == '(' -> {
                pos++
                val inner = parseExpr()
                expect(')')
                inner
            }
            peek() == 'r' && lookaheadIsCoord() -> Expr.ReadCoord(parseCoord())
            else -> Expr.Num(parseNumber())
        }
    }

    private fun parseNumber(): Double {
        skipWhitespaceAndComments()
        val start = pos
        if (pos < source.length && (source[pos] == '-' || source[pos] == '+')) pos++
        while (pos < source.length && (source[pos].isDigit() || source[pos] == '.')) pos++
        require(pos > start) { "Expected number at position $pos in:\n$source" }
        return source.substring(start, pos).toDouble()
    }

    private fun parseIdent(): String {
        skipWhitespaceAndComments()
        val start = pos
        while (pos < source.length && (source[pos].isLetterOrDigit() || source[pos] == '_')) pos++
        require(pos > start) { "Expected identifier at position $pos" }
        return source.substring(start, pos)
    }

    private fun parse() { /* helper placeholder */ }

    private fun peek(): Char = if (pos < source.length) source[pos] else '\u0000'

    private fun expect(ch: Char) {
        skipWhitespaceAndComments()
        require(pos < source.length && source[pos] == ch) {
            "Expected '$ch' at index $pos, found '${peek()}'"
        }
        pos++
    }

    private fun peekWord(word: String): Boolean {
        skipWhitespaceAndComments()
        if (!source.startsWith(word, pos)) return false
        val after = pos + word.length
        return after >= source.length || !source[after].isLetterOrDigit() && source[after] != '_'
    }

    private fun expectWord(word: String) {
        require(peekWord(word)) { "Expected keyword '$word' at index $pos" }
        pos += word.length
    }

    private fun lookaheadIsCoord(): Boolean {
        var i = pos + 1
        if (i < source.length && (source[i] == '-' || source[i] == '+')) i++
        var hasDigit = false
        while (i < source.length && (source[i].isDigit() || source[i] == '.')) {
            hasDigit = true
            i++
        }
        return hasDigit && i + 1 < source.length && source[i] == '@' && source[i + 1] == 'a'
    }

    private fun peekIdentLookaheadCall(): Boolean {
        val saved = pos
        skipWhitespaceAndComments()
        var i = pos
        if (i >= source.length || !source[i].isLetter()) return false
        while (i < source.length && (source[i].isLetterOrDigit() || source[i] == '_')) i++
        while (i < source.length && source[i].isWhitespace()) i++
        val isCall = i < source.length && source[i] == '('
        pos = saved
        return isCall
    }

    private fun skipWhitespaceAndComments() {
        while (pos < source.length) {
            when {
                source[pos].isWhitespace() -> pos++
                source.startsWith("//", pos) -> {
                    while (pos < source.length && source[pos] != '\n') pos++
                }
                else -> break
            }
        }
    }
}

// Virtual Turntable VM: execution only advances when needle angle hits a sector
// whose musical harmonic matches the current call stack depth (1-based).
class VinylTurntableVM(
    private val program: CompiledProgram,
    private val sectors: List<HarmonicSector>,
    private val stepDeg: Double = 15.0,
    private val maxPlatterSpins: Int = 200
) {
    private data class Frame(
        val fnName: String?,
        val ops: List<Op>,
        var pc: Int = 0,
        val localSurface: MutableMap<VinylCoord, Double> = mutableMapOf()
    )

    private val platterSurface = mutableMapOf<VinylCoord, Double>()
    private val callStack = ArrayDeque<Frame>()
    private var platterAngleDeg = 0.0
    private var lastReturnValue = 0.0
    private val retSlot = VinylCoord(-1.0, -1.0)

    fun run() {
        callStack.addLast(Frame(fnName = null, ops = program.mainOps))
        var totalSteps = 0
        val maxSteps = ((360.0 / stepDeg) * maxPlatterSpins).toInt()

        while (callStack.isNotEmpty() && totalSteps < maxSteps) {
            val depth = callStack.size // 1 = top-level main, 2 = first call, 3 = nested call, ...
            val sector = currentSector()

            // Gate execution: advance only when the needle passes over a sector
            // whose musical harmonic matches current call stack depth.
            if (sector.harmonic != depth) {
                platterAngleDeg = (platterAngleDeg + stepDeg) % 360.0
                totalSteps++
                continue
            }

            val frame = callStack.last()
            if (frame.pc >= frame.ops.size) {
                callStack.removeLast()
                continue
            }

            val op = frame.ops[frame.pc]
            val needleRadius = inferRadiusFromOp(op)
            println(
                "[step=%03d | angle=%5.1f° | sector=%s (H%d) | depth=%d | r=%.2fin] exec %s"
                    .format(totalSteps, platterAngleDeg, sector.noteName, sector.harmonic, depth, needleRadius, op)
            )

            when (op) {
                is Op.SetCoord -> {
                    val value = if (op.expr is Expr.ReadCoord && op.expr.coord == retSlot) {
                        lastReturnValue
                    } else {
                        eval(op.expr, frame)
                    }
                    platterSurface[op.coord] = value
                    frame.localSurface[op.coord] = value
                    frame.pc++
                }
                is Op.PrintCoord -> {
                    val valAtCoord = platterSurface[op.coord] ?: 0.0
                    println("   >>> NEEDLE READOUT at ${op.coord} => $valAtCoord")
                    frame.pc++
                }
                is Op.CallFn -> {
                    val fn = program.functions[op.name]
                        ?: error("Undefined groove function '${op.name}'")
                    val argValues = op.args.map { eval(it, frame) }
                    val childFrame = Frame(fnName = fn.name, ops = fn.ops)
                    fn.params.zip(argValues).forEach { (paramCoord, argVal) ->
                        childFrame.localSurface[paramCoord] = argVal
                        platterSurface[paramCoord] = argVal
                    }
                    frame.pc++
                    callStack.addLast(childFrame)
                }
                is Op.ReturnVal -> {
                    lastReturnValue = eval(op.expr, frame)
                    callStack.removeLast()
                }
                is Op.JumpIfZero -> {
                    val cond = eval(op.expr, frame)
                    if (abs(cond) < 1e-9) frame.pc = op.targetPc else frame.pc++
                }
                is Op.Jump -> {
                    frame.pc = op.targetPc
                }
            }

            // Advance platter slightly after a fired instruction so it sweeps past the sector cleanly.
            platterAngleDeg = (platterAngleDeg + stepDeg) % 360.0
            totalSteps++
        }

        require(callStack.isEmpty()) {
            "Platter timed out after $maxSteps steps; remaining call stack depth=${callStack.size}"
        }
    }

    private fun currentSector(): HarmonicSector =
        sectors.firstOrNull { it.contains(platterAngleDeg) } ?: sectors.last()

    private fun eval(expr: Expr, frame: Frame): Double = when (expr) {
        is Expr.Num -> expr.value
        is Expr.ReadCoord -> frame.localSurface[expr.coord] ?: platterSurface[expr.coord] ?: 0.0
        is Expr.Add -> eval(expr.left, frame) + eval(expr.right, frame)
        is Expr.Sub -> eval(expr.left, frame) - eval(expr.right, frame)
        is Expr.Mul -> eval(expr.left, frame) * eval(expr.right, frame)
        is Expr.Lt -> if (eval(expr.left, frame) < eval(expr.right, frame)) 1.0 else 0.0
    }

    private fun inferRadiusFromOp(op: Op): Double = when (op) {
        is Op.SetCoord -> op.coord.radius
        is Op.PrintCoord -> op.coord.radius
        else -> 6.0
    }
}

fun main() {
    // 6 angular sectors around the 360° record, each tuned to a musical harmonic (H1..H6).
    val sectors = listOf(
        HarmonicSector(0, 0.0, 60.0, harmonic = 1, noteName = "C3"),
        HarmonicSector(1, 60.0, 120.0, harmonic = 2, noteName = "C4"),
        HarmonicSector(2, 120.0, 180.0, harmonic = 3, noteName = "G4"),
        HarmonicSector(3, 180.0, 240.0, harmonic = 1, noteName = "C3"),
        HarmonicSector(4, 240.0, 300.0, harmonic = 2, noteName = "C4"),
        HarmonicSector(5, 300.0, 360.0, harmonic = 3, noteName = "G4")
    )

    // GrooveLang source:
    // - Variables are vinyl coordinates r<inches>@a<degrees>.
    // - Top-level runs at call stack depth 1 (needs H1 sector: 0°..60° or 180°..240°).
    // - Calling `amplify` pushes a frame -> depth 2 (needs H2 sector: 60°..120° or 240°..300°).
    val source = """
        fn amplify(r5.25@a90) {
            r5.25@a90 = r5.25@a90 * 2
            ret r5.25@a90 + 1
        }

        r11.5@a0 = 3
        r9.0@a45 = 0

        loop_lt r9.0@a45 r11.5@a0 {
            r8.2@a180 = amplify(r11.5@a0)
            r11.5@a0 = r8.2@a180
            r9.0@a45 = r9.0@a45 + 1
        }

        spin_print r11.5@a0
    """.trimIndent()

    val compiler = GrooveCompiler(source)
    val compiled = compiler.compile()
    val vm = VinylTurntableVM(compiled, sectors = sectors, stepDeg = 15.0)
    vm.run()
}
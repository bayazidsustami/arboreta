package main

import (
	"fmt"
	"math"
	"strings"
	"unicode"
)

// OpCode represents a poetic instruction derived from line meter, cadence, and rhyme.
type OpCode int

const (
	OpLoadConst OpCode = iota
	OpAdd
	OpSub
	OpMul
	OpJump
	OpJumpIfZero
	OpPrint
	OpHalt
)

// Instruction is a single virtual CPU operation targeting stanza registers.
type Instruction struct {
	Op      OpCode
	Dst     int
	SrcA    int
	SrcB    int
	Imm     int
	Target  int
	Comment string
}

// Program holds the compiled instruction set, stanza register map, and rhyme pattern.
type Program struct {
	Instructions []Instruction
	Registers    []int
	StanzaNames  []string
	RhymeScheme  string
}

// VCPU executes a compiled poetic program.
type VCPU struct {
	Regs    []int
	PC      int
	Halted  bool
	Trace   bool
	Outputs []string
}

// rhymeKey computes a lightweight phonetic tail for the final word of a line.
func rhymeKey(line string) string {
	words := strings.FieldsFunc(line, func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsNumber(r)
	})
	if len(words) == 0 {
		return ""
	}
	last := strings.ToLower(words[len(words)-1])
	runes := []rune(last)
	vowels := "aeiouy"

	// Walk backward to capture the stressed/final vowel nucleus through the end of the word.
	for i := len(runes) - 1; i >= 0; i-- {
		if strings.ContainsRune(vowels, runes[i]) {
			start := i - 1
			if start < 0 {
				start = 0
			}
			// Include one preceding consonant if available for sharper rhyme matching.
			if strings.ContainsRune(vowels, runes[start]) {
				start = i
			}
			return string(runes[start:])
		}
	}
	if len(runes) > 2 {
		return string(runes[len(runes)-2:])
	}
	return last
}

// detectRhymeScheme assigns A, B, C... letters to distinct rhyme tails across all lines.
func detectRhymeScheme(stanzas [][]string) string {
	schemeMap := make(map[string]rune)
	nextLetter := 'A'
	var out strings.Builder

	for _, stanza := range stanzas {
		for _, line := range stanza {
			key := rhymeKey(line)
			if key == "" {
				out.WriteRune('_')
				continue
			}
			letter, exists := schemeMap[key]
			if !exists {
				letter = nextLetter
				schemeMap[key] = letter
				nextLetter++
			}
			out.WriteRune(letter)
		}
	}
	return out.String()
}

// splitStanzas separates plain text into stanzas divided by blank lines.
func splitStanzas(poem string) [][]string {
	rawBlocks := strings.Split(strings.ReplaceAll(poem, "\r\n", "\n"), "\n\n")
	var stanzas [][]string
	for _, block := range rawBlocks {
		var lines []string
		for _, line := range strings.Split(block, "\n") {
			trimmed := strings.TrimSpace(line)
			if trimmed != "" {
				lines = append(lines, trimmed)
			}
		}
		if len(lines) > 0 {
			stanzas = append(stanzas, lines)
		}
	}
	return stanzas
}

// lineWeight derives an integer weight from syllables/words and punctuation cadence.
func lineWeight(line string) int {
	words := strings.Fields(line)
	if len(words) == 0 {
		return 1
	}
	score := len(words)
	if strings.HasSuffix(line, "!") || strings.HasSuffix(line, "?") {
		score += 2
	} else if strings.HasSuffix(line, ",") || strings.HasSuffix(line, ";") || strings.HasSuffix(line, ":") {
		score += 1
	}
	return score
}

// Compile turns any plain-text poem into a stanza-register instruction set whose
// control flow is shaped by each stanza's internal and cross-stanza rhyme scheme.
func Compile(poem string) Program {
	stanzas := splitStanzas(poem)
	if len(stanzas) == 0 {
		return Program{
			Instructions: []Instruction{{Op: OpHalt, Comment: "empty poem"}},
		}
	}

	numRegs := len(stanzas)
	stanzaNames := make([]string, numRegs)
	for i := range stanzas {
		stanzaNames[i] = fmt.Sprintf("R%d (Stanza %d)", i, i+1)
	}

	rhymeScheme := detectRhymeScheme(stanzas)
	var insts []Instruction
	stanzaStartPC := make([]int, numRegs)
	rhymeTargets := make(map[rune]int)

	cursor := 0
	for sIdx, stanza := range stanzas {
		stanzaStartPC[sIdx] = len(insts)
		stanzaRhyme := rhymeScheme[cursor : cursor+len(stanza)]

		// Seed the stanza register with a baseline derived from stanza index and line count.
		seed := (sIdx+1)*10 + len(stanza)
		insts = append(insts, Instruction{
			Op:      OpLoadConst,
			Dst:     sIdx,
			Imm:     seed,
			Comment: fmt.Sprintf("init %s from %d lines", stanzaNames[sIdx], len(stanza)),
		})

		for lIdx, line := range stanza {
			rChar := rune(stanzaRhyme[lIdx])
			weight := lineWeight(line)
			partnerReg := (sIdx + lIdx + 1) % numRegs

			// Record the earliest instruction address for each rhyme letter.
			if _, seen := rhymeTargets[rChar]; !seen {
				rhymeTargets[rChar] = len(insts)
			}

			// Rhyme scheme alters execution flow:
			// - Repeated rhyme within a stanza creates conditional loops or branches.
			// - Echoed rhyme across stanzas jumps to the matching rhyme anchor.
			// - Fresh rhyme lines compute arithmetic transformations into the stanza register.
			sameStanzaPrior := strings.IndexRune([]rune(stanzaRhyme[:lIdx]), rChar)
			if sameStanzaPrior >= 0 {
				// Loop back if the stanza's own register is still positive; otherwise advance.
				loopBackPC := stanzaStartPC[sIdx] + 1
				if loopBackPC >= len(insts) {
					loopBackPC = stanzaStartPC[sIdx]
				}
				insts = append(insts, Instruction{
					Op:      OpSub,
					Dst:     sIdx,
					SrcA:    sIdx,
					SrcB:    partnerReg,
					Imm:     weight,
					Comment: fmt.Sprintf("rhyme %c echo dec R%d by %d", rChar, sIdx, weight),
				})
				insts = append(insts, Instruction{
					Op:      OpJumpIfZero,
					Dst:     sIdx,
					Target:  len(insts) + 1,
					Comment: fmt.Sprintf("rhyme %c resolved when R%d == 0", rChar, sIdx),
				})
				insts = append(insts, Instruction{
					Op:      OpJump,
					Target:  loopBackPC,
					Comment: fmt.Sprintf("rhyme %c stanza loop -> pc %d", rChar, loopBackPC),
				})
			} else if targetPC, crossRhyme := rhymeTargets[rChar]; crossRhyme && sIdx > 0 && lIdx == len(stanza)-1 {
				// Terminal cross-stanza rhyme bridges execution back to the rhyming refrain.
				insts = append(insts, Instruction{
					Op:      OpAdd,
					Dst:     sIdx,
					SrcA:    sIdx,
					SrcB:    partnerReg,
					Imm:     weight,
					Comment: fmt.Sprintf("cross-rhyme %c accumulate weight %d", rChar, weight),
				})
				insts = append(insts, Instruction{
					Op:      OpJumpIfZero,
					Dst:     sIdx,
					Target:  targetPC,
					Comment: fmt.Sprintf("cross-rhyme %c jump -> pc %d", rChar, targetPC),
				})
			} else if lIdx%2 == 0 {
				insts = append(insts, Instruction{
					Op:      OpAdd,
					Dst:     sIdx,
					SrcA:    sIdx,
					SrcB:    partnerReg,
					Imm:     weight,
					Comment: fmt.Sprintf("rhyme %c line add (w=%d)", rChar, weight),
				})
			} else {
				insts = append(insts, Instruction{
					Op:      OpMul,
					Dst:     sIdx,
					SrcA:    sIdx,
					Imm:     int(math.Min(float64(weight), 4)),
					Comment: fmt.Sprintf("rhyme %c line scale (w=%d)", rChar, weight),
				})
			}
		}

		// Emit stanza register state at the end of each stanza.
		insts = append(insts, Instruction{
			Op:      OpPrint,
			Dst:     sIdx,
			Comment: fmt.Sprintf("emit %s", stanzaNames[sIdx]),
		})

		cursor += len(stanza)
	}

	insts = append(insts, Instruction{
		Op:      OpHalt,
		Comment: "end of poem",
	})

	// Patch any cross-stanza rhyme jumps that were recorded before later stanzas existed,
	// keeping execution bounded with a cycle guard in the CPU.
	for i := range insts {
		if insts[i].Op == OpJumpIfZero && insts[i].Target < 0 {
			insts[i].Target = 0
		}
	}

	return Program{
		Instructions: insts,
		Registers:    make([]int, numRegs),
		StanzaNames:  stanzaNames,
		RhymeScheme:  rhymeScheme,
	}
}

// Run executes the program with a step limit so cyclic rhyme loops always terminate cleanly.
func (cpu *VCPU) Run(prog Program, maxSteps int) {
	cpu.Regs = make([]int, len(prog.Registers))
	copy(cpu.Regs, prog.Registers)
	cpu.PC = 0
	cpu.Halted = false
	cpu.Outputs = nil

	steps := 0
	for !cpu.Halted && cpu.PC >= 0 && cpu.PC < len(prog.Instructions) && steps < maxSteps {
		inst := prog.Instructions[cpu.PC]
		nextPC := cpu.PC + 1

		switch inst.Op {
		case OpLoadConst:
			cpu.Regs[inst.Dst] = inst.Imm
		case OpAdd:
			other := 0
			if len(cpu.Regs) > 0 {
				other = cpu.Regs[inst.SrcB%len(cpu.Regs)]
			}
			cpu.Regs[inst.Dst] = cpu.Regs[inst.SrcA] + inst.Imm + (other % 7)
		case OpSub:
			cpu.Regs[inst.Dst] -= inst.Imm
			if cpu.Regs[inst.Dst] < 0 {
				cpu.Regs[inst.Dst] = 0
			}
		case OpMul:
			cpu.Regs[inst.Dst] *= inst.Imm
		case OpJump:
			nextPC = inst.Target
		case OpJumpIfZero:
			if cpu.Regs[inst.Dst] == 0 {
				nextPC = inst.Target
			}
		case OpPrint:
			line := fmt.Sprintf("PC=%02d | %s = %d", cpu.PC, prog.StanzaNames[inst.Dst], cpu.Regs[inst.Dst])
			cpu.Outputs = append(cpu.Outputs, line)
			if cpu.Trace {
				fmt.Println(line)
			}
		case OpHalt:
			cpu.Halted = true
		}

		steps++
		cpu.PC = nextPC
	}
}

func main() {
	poem := `The silver clock begins to chime,
A quiet spark in measured time,
The shadows stretch across the floor,
And answer to the silent rhyme.

Cold iron holds the steady beat,
Where waking thought and slumber meet,
No single note can stand alone,
When echo answers to the chime.`

	prog := Compile(poem)

	fmt.Printf("Detected Rhyme Scheme: %s\n", prog.RhymeScheme)
	fmt.Println("Stanza Registers:")
	for i, name := range prog.StanzaNames {
		fmt.Printf("  %s\n", name)
	}

	fmt.Println("\nCompiled Instruction Set:")
	for idx, inst := range prog.Instructions {
		fmt.Printf("  %02d: op=%-12s dst=%d imm=%-3d target=%-2d ; %s\n",
			idx, inst.OpString(), inst.Dst, inst.Imm, inst.Target, inst.Comment)
	}

	fmt.Println("\nExecution Trace:")
	cpu := VCPU{Trace: true}
	cpu.Run(prog, 200)
	fmt.Printf("Final Registers: %v (Halted=%v)\n", cpu.Regs, cpu.Halted)
}

func (op OpCode) String() string {
	switch op {
	case OpLoadConst:
		return "LOAD_CONST"
	case OpAdd:
		return "ADD"
	case OpSub:
		return "SUB"
	case OpMul:
		return "MUL"
	case OpJump:
		return "JMP"
	case OpJumpIfZero:
		return "JZ"
	case OpPrint:
		return "PRINT"
	case OpHalt:
		return "HALT"
	default:
		return "UNKNOWN"
	}
}
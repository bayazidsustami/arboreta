package main

import (
	"fmt"
	"regexp"
	"strings"
)

// Cell represents a position in the crossword grid.
type Cell struct {
	R, C int
}

// Slot defines a horizontal (Across) or vertical (Down) word placement.
type Slot struct {
	ID     string
	Dir    string // "ACROSS" or "DOWN"
	Cells  []Cell
	Answer string
	Clue   string
	Tokens map[string]bool
}

// Intersection records two slots crossing at a shared grid cell.
type Intersection struct {
	SlotA string
	IdxA  int
	SlotB string
	IdxB  int
	At    Cell
}

// ClueCandidate pairs a regex clue with its extracted structural tokens (classes & quantifiers).
type ClueCandidate struct {
	Pattern string
	Regex   *regexp.Regexp
	Tokens  map[string]bool
}

var dictionary = []string{
	"GO", "TO", "DO", "NO", "SO", "ON", "IN", "AT", "OR", "IT",
	"CODE", "NODE", "MODE", "CORE", "MORE", "LORE", "BORE", "FORE",
	"GRID", "GRIM", "GRIP", "TRIP", "DRIP", "SHIP", "CHIP", "WHIP",
	"WORD", "WORK", "WORM", "CORD", "FORD", "LORD", "SWORD", "SWARM",
	"REGEX", "TOKEN", "PARSE", "GRAPH", "STACK", "QUEUE", "SLICE", "ARRAY",
	"LOOP", "BOOL", "BYTE", "RUNE", "TYPE", "FUNC", "VAR", "MAP",
}

// extractPatterns pulls explicit character classes and quantifier forms from a regex string.
func extractPatterns(pat string) map[string]bool {
	tokens := make(map[string]bool)

	// Match bracketed character classes like [AEIOU], [G-T], [BCDFGHJKLMNPQRSTVWXYZ].
	classRe := regexp.MustCompile(`\[[^\]]+\]`)
	for _, m := range classRe.FindAllString(pat, -1) {
		tokens["CLASS:"+m] = true
	}

	// Match quantifier tokens: {m,n}, {m}, +, *, ?.
	quantRe := regexp.MustCompile(`(\{[0-9]+(?:,[0-9]*)?\}|[+*?])`)
	for _, m := range quantRe.FindAllString(pat, -1) {
		tokens["QUANT:"+m] = true
	}

	return tokens
}

// sharesPattern returns true if two token sets share at least one character class or quantifier.
func sharesPattern(a, b map[string]bool) bool {
	for k := range a {
		if b[k] {
			return true
		}
	}
	return false
}

// buildClueCandidates generates regexes that match target word uniquely within words of the same length.
func buildClueCandidates(target string, sameLenWords []string) []ClueCandidate {
	n := len(target)
	vowels := "AEIOU"
	isVowel := func(b byte) bool { return strings.ContainsRune(vowels, rune(b)) }

	// Build positional character classes and wildcard/quantifier templates.
	var posClasses []string
	for i := 0; i < n; i++ {
		ch := target[i]
		if isVowel(ch) {
			posClasses = append(posClasses, "[AEIOU]")
		} else {
			posClasses = append(posClasses, "[BCDFGHJKLMNPQRSTVWXYZ]")
		}
	}

	rawTemplates := []string{}

	// 1. Exact length positional vowel/consonant class pattern with {1} quantifier on first/last char.
	if n >= 2 {
		t1 := "^" + posClasses[0] + "{1}"
		for i := 1; i < n-1; i++ {
			t1 += posClasses[i]
		}
		t1 += posClasses[n-1] + "$"
		rawTemplates = append(rawTemplates, t1)

		t2 := "^" + strings.Repeat("[A-Z]", n-1) + posClasses[n-1] + "{1}$"
		rawTemplates = append(rawTemplates, t2)
	}

	// 2. Quantified class spans tailored to the exact word's letters.
	if n == 4 {
		// e.g., CODE -> vowel at index 1, consonant at index 3
		for i := 0; i < n; i++ {
			for j := i + 1; j < n; j++ {
				prefixLen := i
				midLen := j - i - 1
				suffixLen := n - j - 1
				if prefixLen >= 0 && midLen >= 0 && suffixLen >= 0 {
					c1 := "[AEIOU]"
					if !isVowel(target[i]) {
						c1 = "[BCDFGHJKLMNPQRSTVWXYZ]"
					}
					c2 := "[AEIOU]"
					if !isVowel(target[j]) {
						c2 = "[BCDFGHJKLMNPQRSTVWXYZ]"
					}
					p := "^" +
						quantifyClass("[A-Z]", prefixLen) +
						c1 + "{1}" +
						quantifyClass("[A-Z]", midLen) +
						c2 +
						quantifyClass("[A-Z]", suffixLen) +
						"$"
					rawTemplates = append(rawTemplates, p)
				}
			}
		}
	}

	// 3. General quantified patterns for any length >= 2.
	for i := 0; i < n; i++ {
		cls := "[BCDFGHJKLMNPQRSTVWXYZ]"
		if isVowel(target[i]) {
			cls = "[AEIOU]"
		}
		left := quantifyClass("[A-Z]", i)
		right := quantifyClass("[A-Z]", n-i-1)
		rawTemplates = append(rawTemplates, "^"+left+cls+"{1}"+right+"$")
		rawTemplates = append(rawTemplates, "^"+left+cls+"+"+right+"$")
		rawTemplates = append(rawTemplates, "^"+left+cls+"*"+right+"$")
	}

	// 4. Letter-range class patterns anchored to exact characters.
	for i := 0; i < n; i++ {
		ch := target[i]
		lo := byte('A')
		hi := byte('Z')
		if ch <= 'M' {
			hi = 'M'
		} else {
			lo = 'N'
		}
		rng := fmt.Sprintf("[%c-%c]", lo, hi)
		p := "^" + quantifyClass("[A-Z]", i) + rng + "{1}" + quantifyClass("[A-Z]", n-i-1) + "$"
		rawTemplates = append(rawTemplates, p)
	}

	seenPat := make(map[string]bool)
	var valid []ClueCandidate

	for _, pat := range rawTemplates {
		if seenPat[pat] {
			continue
		}
		seenPat[pat] = true

		re, err := regexp.Compile(pat)
		if err != nil {
			continue
		}
		if !re.MatchString(target) {
			continue
		}

		// Ensure the regex matches ONLY the target answer among all same-length dictionary words.
		unique := true
		for _, cand := range sameLenWords {
			if cand != target && re.MatchString(cand) {
				unique = false
				break
			}
		}
		if !unique {
			continue
		}

		toks := extractPatterns(pat)
		if len(toks) == 0 {
			continue
		}

		valid = append(valid, ClueCandidate{
			Pattern: pat,
			Regex:   re,
			Tokens:  toks,
		})
	}

	return valid
}

// quantifyClass formats a character class with an exact or zero-length quantifier.
func quantifyClass(cls string, count int) string {
	switch count {
	case 0:
		return ""
	case 1:
		return cls + "{1}"
	default:
		return fmt.Sprintf("%s{%d}", cls, count)
	}
}

// findIntersections computes all crossing points between slots.
func findIntersections(slots []Slot) []Intersection {
	var inters []Intersection
	for i := 0; i < len(slots); i++ {
		for j := i + 1; j < len(slots); j++ {
			for idxA, cellA := range slots[i].Cells {
				for idxB, cellB := range slots[j].Cells {
					if cellA == cellB {
						inters = append(inters, Intersection{
							SlotA: slots[i].ID,
							IdxA:  idxA,
							SlotB: slots[j].ID,
							IdxB:  idxB,
							At:    cellA,
						})
					}
				}
			}
		}
	}
	return inters
}

// solveCrossword assigns words and regex clues satisfying crossings and shared pattern constraints.
func solveCrossword(slots []Slot, inters []Intersection) bool {
	byLength := make(map[int][]string)
	for _, w := range dictionary {
		byLength[len(w)] = append(byLength[len(w)], w)
	}

	// Precompute candidate words and valid unique regex clues per slot.
	type wordClues struct {
		word    string
		candidates []ClueCandidate
	}
	slotOptions := make([][]wordClues, len(slots))

	for sIdx, s := range slots {
		for _, w := range byLength[len(s.Cells)] {
			cands := buildClueCandidates(w, byLength[len(w)])
			if len(cands) > 0 {
				slotOptions[sIdx] = append(slotOptions[sIdx], wordClues{
					word:       w,
					candidates: cands,
				})
			}
		}
	}

	assignedWord := make([]string, len(slots))
	assignedClue := make([]ClueCandidate, len(slots))
	hasClue := make([]bool, len(slots))

	// Check if slot sIdx is compatible with already-assigned slots.
	compatible := func(sIdx int, word string, clue ClueCandidate) bool {
		for _, inter := range inters {
			var otherIdx, myPos, otherPos int
			if inter.SlotA == slots[sIdx].ID {
				myPos = inter.IdxA
				otherPos = inter.IdxB
				for k := range slots {
					if slots[k].ID == inter.SlotB {
						otherIdx = k
						break
					}
				}
			} else if inter.SlotB == slots[sIdx].ID {
				myPos = inter.IdxB
				otherPos = inter.IdxA
				for k := range slots {
					if slots[k].ID == inter.SlotA {
						otherIdx = k
						break
					}
				}
			} else {
				continue
			}

			// Letter crossing check.
			if assignedWord[otherIdx] != "" && word[myPos] != assignedWord[otherIdx][otherPos] {
				return false
			}

			// Shared character class or quantifier check across intersecting clues.
			if hasClue[otherIdx] && !sharesPattern(clue.Tokens, assignedClue[otherIdx].Tokens) {
				return false
			}
		}
		return true
	}

	var backtrack func(sIdx int) bool
	backtrack = func(sIdx int) bool {
		if sIdx == len(slots) {
			return true
		}
		for _, wc := range slotOptions[sIdx] {
			// Check letter crossings first before iterating clue regexes.
			letterOK := true
			for _, inter := range inters {
				if inter.SlotA == slots[sIdx].ID {
					for k := range slots {
						if slots[k].ID == inter.SlotB && assignedWord[k] != "" {
							if wc.word[inter.IdxA] != assignedWord[k][inter.IdxB] {
								letterOK = false
							}
						}
					}
				} else if inter.SlotB == slots[sIdx].ID {
					for k := range slots {
						if slots[k].ID == inter.SlotA && assignedWord[k] != "" {
							if wc.word[inter.IdxB] != assignedWord[k][inter.IdxA] {
								letterOK = false
							}
						}
					}
				}
			}
			if !letterOK {
				continue
			}

			assignedWord[sIdx] = wc.word
			for _, cand := range wc.candidates {
				if compatible(sIdx, wc.word, cand) {
					assignedClue[sIdx] = cand
					hasClue[sIdx] = true
					if backtrack(sIdx + 1) {
						return true
					}
					hasClue[sIdx] = false
				}
			}
			assignedWord[sIdx] = ""
		}
		return false
	}

	if !backtrack(0) {
		return false
	}

	for i := range slots {
		slots[i].Answer = assignedWord[i]
		slots[i].Clue = assignedClue[i].Pattern
		slots[i].Tokens = assignedClue[i].Tokens
	}
	return true
}

func main() {
	// 5x5 crossword layout with 4 intersecting slots:
	// H1: (1,0)..(1,3) Across (4 letters) -> intersects V1 at (1,0), V2 at (1,2)
	// H2: (3,0)..(3,3) Across (4 letters) -> intersects V1 at (3,0), V2 at (3,2)
	// V1: (0,0)..(3,0) Down   (4 letters) -> intersects H1 at (1,0), H2 at (3,0)
	// V2: (1,2)..(4,2) Down   (4 letters) -> intersects H1 at (1,2), H2 at (3,2)
	slots := []Slot{
		{
			ID: "H1", Dir: "ACROSS",
			Cells: []Cell{{1, 0}, {1, 1}, {1, 2}, {1, 3}},
		},
		{
			ID: "V1", Dir: "DOWN",
			Cells: []Cell{{0, 0}, {1, 0}, {2, 0}, {3, 0}},
		},
		{
			ID: "V2", Dir: "DOWN",
			Cells: []Cell{{1, 2}, {2, 2}, {3, 2}, {4, 2}},
		},
		{
			ID: "H2", Dir: "ACROSS",
			Cells: []Cell{{3, 0}, {3, 1}, {3, 2}, {3, 3}},
		},
	}

	inters := findIntersections(slots)
	if !solveCrossword(slots, inters) {
		fmt.Println("No valid regex crossword solution found.")
		return
	}

	// Render 5x5 grid.
	grid := make([][]string, 5)
	for r := range grid {
		grid[r] = []string{"#", "#", "#", "#", "#"}
	}
	for _, s := range slots {
		for i, cell := range s.Cells {
			grid[cell.R][cell.C] = string(s.Answer[i])
		}
	}

	fmt.Println("=== SOLVED REGEX CROSSWORD GRID ===")
	for r := 0; r < 5; r++ {
		fmt.Println(strings.Join(grid[r], " "))
	}

	fmt.Println("\n=== REGEX CLUES & ANSWERS ===")
	for _, s := range slots {
		fmt.Printf("[%s - %s] Clue: %s  -->  Answer: %s\n", s.ID, s.Dir, s.Clue, s.Answer)
	}

	fmt.Println("\n=== INTERSECTING PATTERN OVERLAPS ===")
	for _, inter := range inters {
		var sA, sB Slot
		for _, s := range slots {
			if s.ID == inter.SlotA {
				sA = s
			}
			if s.ID == inter.SlotB {
				sB = s
			}
		}
		var shared []string
		for tok := range sA.Tokens {
			if sB.Tokens[tok] {
				shared = append(shared, tok)
			}
		}
		fmt.Printf("Crossing at (%d,%d) [%s <-> %s]: shared %v\n",
			inter.At.R, inter.At.C, sA.ID, sB.ID, shared)
	}
}
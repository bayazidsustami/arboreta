package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"math"
	"strings"
	"time"
)

// Syllable models one acoustic note inside a birdcall.
type Syllable struct {
	FreqHz     float64 // Fundamental frequency in Hertz
	DurationMs int     // Syllable length in milliseconds
	Contour    string  // Pitch shape: "rise", "fall", "trill", "warble"
}

// Birdcall represents the acoustic melody attached to a commit.
type Birdcall struct {
	Species   string
	Syllables []Syllable
}

// RootHz returns the opening pitch, or 0 if the call is silent.
func (b Birdcall) RootHz() float64 {
	if len(b.Syllables) == 0 {
		return 0
	}
	return b.Syllables[0].FreqHz
}

// Signature produces a canonical acoustic fingerprint for hashing and display.
func (b Birdcall) Signature() string {
	parts := make([]string, 0, len(b.Syllables))
	for _, s := range b.Syllables {
		parts = append(parts, fmt.Sprintf("%.1fHz/%dms/%s", s.FreqHz, s.DurationMs, s.Contour))
	}
	return fmt.Sprintf("[%s: %s]", b.Species, strings.Join(parts, " ~ "))
}

// Spectrogram renders a compact ASCII pitch contour across syllables.
func (b Birdcall) Spectrogram() string {
	if len(b.Syllables) == 0 {
		return "(silent)"
	}
	glyphs := []rune("▁▂▃▄▅▆▇█")
	minF, maxF := b.Syllables[0].FreqHz, b.Syllables[0].FreqHz
	for _, s := range b.Syllables[1:] {
		if s.FreqHz < minF {
			minF = s.FreqHz
		}
		if s.FreqHz > maxF {
			maxF = s.FreqHz
		}
	}
	var out strings.Builder
	for _, s := range b.Syllables {
		norm := 0.5
		if maxF > minF {
			norm = (s.FreqHz - minF) / (maxF - minF)
		}
		idx := int(math.Round(norm * float64(len(glyphs)-1)))
		if idx < 0 {
			idx = 0
		}
		if idx >= len(glyphs) {
			idx = len(glyphs) - 1
		}
		out.WriteRune(glyphs[idx])
	}
	return out.String()
}

// justRatio defines a consonant just-intonation interval.
type justRatio struct {
	Name string
	Num  float64
	Den  float64
}

var justIntervals = []justRatio{
	{"Unison", 1, 1},
	{"Minor Third", 6, 5},
	{"Major Third", 5, 4},
	{"Perfect Fourth", 4, 3},
	{"Perfect Fifth", 3, 2},
	{"Minor Sixth", 8, 5},
	{"Major Sixth", 5, 3},
	{"Octave", 2, 1},
}

// HarmonyResult captures whether two birdcalls lock in just intonation.
type HarmonyResult struct {
	Consonant   bool
	Interval    string
	RatioStr    string
	CentsError  float64
	FoldedRatio float64
}

// foldToOctave normalizes any positive frequency ratio into [1.0, 2.0).
func foldToOctave(ratio float64) float64 {
	for ratio >= 2.0 {
		ratio /= 2.0
	}
	for ratio < 1.0 {
		ratio *= 2.0
	}
	return ratio
}

// EvaluateHarmony checks whether two birdcalls harmonize within toleranceCents.
func EvaluateHarmony(a, b Birdcall, toleranceCents float64) HarmonyResult {
	f1, f2 := a.RootHz(), b.RootHz()
	if f1 <= 0 || f2 <= 0 {
		return HarmonyResult{Consonant: false, Interval: "Silence", RatioStr: "0/0"}
	}
	high, low := math.Max(f1, f2), math.Min(f1, f2)
	folded := foldToOctave(high / low)

	best := HarmonyResult{
		Consonant:   false,
		Interval:    "Dissonant Cluster",
		RatioStr:    fmt.Sprintf("%.3f", folded),
		CentsError:  math.Inf(1),
		FoldedRatio: folded,
	}

	for _, jr := range justIntervals {
		target := jr.Num / jr.Den
		cents := math.Abs(1200.0 * math.Log2(folded/target))
		if cents < best.CentsError {
			best.CentsError = cents
			best.Interval = jr.Name
			best.RatioStr = fmt.Sprintf("%.0f/%.0f", jr.Num, jr.Den)
		}
	}

	if best.CentsError <= toleranceCents {
		best.Consonant = true
	}
	return best
}

// Commit stores a content-addressed acoustic snapshot in the flock DAG.
type Commit struct {
	ID        string
	Parents   []string
	Branch    string
	Message   string
	Timestamp time.Time
	Call      Birdcall
	Tree      map[string]string // file path -> content
}

// FlockVCS is an in-memory version control repository driven by birdcalls.
type FlockVCS struct {
	CurrentBranch string
	ToleranceCts  float64
	Branches      map[string]string
	Commits       map[string]*Commit
	WorkingTree   map[string]string
}

// NewFlockVCS initializes a repository on the given branch with a cents tolerance.
func NewFlockVCS(initialBranch string, toleranceCents float64) *FlockVCS {
	return &FlockVCS{
		CurrentBranch: initialBranch,
		ToleranceCts:  toleranceCents,
		Branches:      make(map[string]string),
		Commits:       make(map[string]*Commit),
		WorkingTree:   make(map[string]string),
	}
}

func cloneTree(src map[string]string) map[string]string {
	dst := make(map[string]string, len(src))
	for k, v := range src {
		dst[k] = v
	}
	return dst
}

func computeCommitID(parents []string, branch, msg string, ts time.Time, call Birdcall, tree map[string]string) string {
	h := sha256.New()
	_, _ = fmt.Fprintf(h, "parents=%s|branch=%s|msg=%s|ts=%d|call=%s\n",
		strings.Join(parents, ","), branch, msg, ts.UnixNano(), call.Signature())
	for k, v := range tree {
		_, _ = fmt.Fprintf(h, "blob:%s=%s\n", k, v)
	}
	return hex.EncodeToString(h.Sum(nil))[:10]
}

// Stage updates a file in the working tree.
func (r *FlockVCS) Stage(path, content string) {
	r.WorkingTree[path] = content
}

// Commit records a new commit sung as a birdcall on the active branch.
func (r *FlockVCS) Commit(message string, call Birdcall) (*Commit, error) {
	if len(call.Syllables) == 0 {
		return nil, errors.New("birdcall must contain at least one syllable")
	}
	var parents []string
	if headID, ok := r.Branches[r.CurrentBranch]; ok {
		parents = append(parents, headID)
	}
	ts := time.Now().UTC()
	tree := cloneTree(r.WorkingTree)
	id := computeCommitID(parents, r.CurrentBranch, message, ts, call, tree)

	c := &Commit{
		ID:        id,
		Parents:   parents,
		Branch:    r.CurrentBranch,
		Message:   message,
		Timestamp: ts,
		Call:      call,
		Tree:      tree,
	}
	r.Commits[id] = c
	r.Branches[r.CurrentBranch] = id
	return c, nil
}

// Branch creates a new branch pointing at the current branch HEAD.
func (r *FlockVCS) Branch(name string) error {
	headID, ok := r.Branches[r.CurrentBranch]
	if !ok {
		return errors.New("cannot branch before initial commit")
	}
	if _, exists := r.Branches[name]; exists {
		return fmt.Errorf("branch %q already exists", name)
	}
	r.Branches[name] = headID
	return nil
}

// Checkout switches active branch and restores its committed working tree.
func (r *FlockVCS) Checkout(name string) error {
	headID, ok := r.Branches[name]
	if !ok {
		return fmt.Errorf("unknown branch %q", name)
	}
	r.CurrentBranch = name
	if c, exists := r.Commits[headID]; exists {
		r.WorkingTree = cloneTree(c.Tree)
	}
	return nil
}

// Merge merges sourceBranch into CurrentBranch only when their tip calls harmonize.
func (r *FlockVCS) Merge(sourceBranch string, bridgeCall Birdcall) (*Commit, HarmonyResult, error) {
	targetHeadID, okTarget := r.Branches[r.CurrentBranch]
	sourceHeadID, okSource := r.Branches[sourceBranch]
	if !okTarget || !okSource {
		return nil, HarmonyResult{}, errors.New("both target and source branches must have commits")
	}

	targetCommit := r.Commits[targetHeadID]
	sourceCommit := r.Commits[sourceHeadID]

	harmony := EvaluateHarmony(targetCommit.Call, sourceCommit.Call, r.ToleranceCts)
	if !harmony.Consonant {
		return nil, harmony, fmt.Errorf(
			"merge rejected: %q (%.1fHz) and %q (%.1fHz) do not harmonize in just intonation (closest %s [%s] is %.1f cents off, limit %.1f cents)",
			r.CurrentBranch, targetCommit.Call.RootHz(),
			sourceBranch, sourceCommit.Call.RootHz(),
			harmony.Interval, harmony.RatioStr, harmony.CentsError, r.ToleranceCts,
		)
	}

	mergedTree := cloneTree(targetCommit.Tree)
	for k, v := range sourceCommit.Tree {
		mergedTree[k] = v
	}
	r.WorkingTree = cloneTree(mergedTree)

	parents := []string{targetHeadID, sourceHeadID}
	ts := time.Now().UTC()
	msg := fmt.Sprintf("Merge %s into %s (%s %s)", sourceBranch, r.CurrentBranch, harmony.Interval, harmony.RatioStr)
	id := computeCommitID(parents, r.CurrentBranch, msg, ts, bridgeCall, mergedTree)

	mergeCommit := &Commit{
		ID:        id,
		Parents:   parents,
		Branch:    r.CurrentBranch,
		Message:   msg,
		Timestamp: ts,
		Call:      bridgeCall,
		Tree:      mergedTree,
	}
	r.Commits[id] = mergeCommit
	r.Branches[r.CurrentBranch] = id
	return mergeCommit, harmony, nil
}

// PrintLog prints commits reachable from CurrentBranch in reverse chronological order.
func (r *FlockVCS) PrintLog() {
	headID, ok := r.Branches[r.CurrentBranch]
	if !ok {
		fmt.Println("(empty repository)")
		return
	}
	visited := make(map[string]bool)
	var walk func(id string)
	walk = func(id string) {
		if id == "" || visited[id] {
			return
		}
		visited[id] = true
		c, exists := r.Commits[id]
		if !exists {
			return
		}
		fmt.Printf("* %s (%s) %s %s — %s\n",
			c.ID, c.Branch, c.Call.Spectrogram(), c.Call.Signature(), c.Message)
		for _, p := range c.Parents {
			walk(p)
		}
	}
	fmt.Printf("=== Flock Log on %q ===\n", r.CurrentBranch)
	walk(headID)
}

func main() {
	// Allow up to 15 cents deviation from pure just-intonation ratios.
	repo := NewFlockVCS("dawn-chorus", 15.0)

	// Base root pitch at 440.0 Hz (A4).
	repo.Stage("song.txt", "first light over the canopy")
	c1, err := repo.Commit("initial dawn motif", Birdcall{
		Species: "Wood Thrush",
		Syllables: []Syllable{
			{440.0, 140, "rise"},
			{550.0, 110, "warble"}, // 5/4 major third above 440 Hz
			{660.0, 180, "fall"},   // 3/2 fifth above 440 Hz
		},
	})
	if err != nil {
		panic(err)
	}
	fmt.Printf("Committed %s: %s\n", c1.ID, c1.Call.Signature())

	// Create a branch for a dissonant call (440 Hz vs ~622.25 Hz tritone-like ratio ~1.4142).
	if err := repo.Branch("hawk-call"); err != nil {
		panic(err)
	}
	if err := repo.Checkout("hawk-call"); err != nil {
		panic(err)
	}
	repo.Stage("alert.txt", "shadow crossing ridge")
	if _, err := repo.Commit("sharp mid-sky cry", Birdcall{
		Species: "Red-tailed Hawk",
		Syllables: []Syllable{
			{622.25, 260, "fall"},
			{580.0, 200, "fall"},
		},
	}); err != nil {
		panic(err)
	}

	// Switch back to dawn-chorus and attempt the dissonant merge.
	if err := repo.Checkout("dawn-chorus"); err != nil {
		panic(err)
	}
	bridge := Birdcall{
		Species: "Song Sparrow",
		Syllables: []Syllable{
			{440.0, 90, "trill"},
			{660.0, 150, "rise"},
		},
	}
	if _, _, err := repo.Merge("hawk-call", bridge); err != nil {
		fmt.Println("Expected failure ->", err)
	}

	// Create a harmonic branch anchored at 660.0 Hz (660 / 440 = 3/2 just fifth).
	if err := repo.Branch("canopy-duet"); err != nil {
		panic(err)
	}
	if err := repo.Checkout("canopy-duet"); err != nil {
		panic(err)
	}
	repo.Stage("harmony.txt", "fifth locked at 3:2")
	if _, err := repo.Commit("fifth-interval response", Birdcall{
		Species: "Hermit Thrush",
		Syllables: []Syllable{
			{660.0, 150, "rise"},
			{880.0, 170, "warble"}, // 2/1 octave above 440 Hz
		},
	}); err != nil {
		panic(err)
	}

	// Merge canopy-duet into dawn-chorus now that 440 Hz and 660 Hz form a 3/2 just fifth.
	if err := repo.Checkout("dawn-chorus"); err != nil {
		panic(err)
	}
	merged, h, err := repo.Merge("canopy-duet", bridge)
	if err != nil {
		panic(err)
	}
	fmt.Printf("Merged cleanly into %s via %s (%s, %.2f cents error)\n",
		merged.ID, h.Interval, h.RatioStr, h.CentsError)

	repo.PrintLog()
}
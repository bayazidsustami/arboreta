package main

import (
	"encoding/binary"
	"fmt"
	"math"
	"os"
	"strings"
	"time"
)

const (
	sampleRate = 44100
	bitDepth   = 16
	outFile    = "branch_wavetable.wav"
)

// BranchEvent captures a runtime conditional branch evaluation and flip state.
type BranchEvent struct {
	ID       int
	Label    string
	Taken    bool
	Flipped  bool
	SampleAt int
}

// Synth treats raw executable bytes as a live wavetable modulated by branches.
type Synth struct {
	binaryBytes []byte
	waveLen     int
	waveOffset  int
	baseFreq    float64
	freq        float64
	timbre      float64 // 0.0 (smooth) -> 1.0 (folded/harsh)
	phase       float64
	sampleIdx   int
	prevTaken   map[string]bool
	events      []BranchEvent
	samples     []float64
}

func NewSynth(bin []byte) *Synth {
	if len(bin) < 64 {
		// Fallback synthetic bytes if running in an unusual test harness.
		bin = make([]byte, 4096)
		for i := range bin {
			bin[i] = byte((i*37 + (i*i)>>3) & 0xff)
		}
	}
	return &Synth{
		binaryBytes: bin,
		waveLen:     128,
		waveOffset:  0,
		baseFreq:    110.0, // A2
		freq:        110.0,
		timbre:      0.15,
		prevTaken:   make(map[string]bool),
		samples:     make([]float64, 0, sampleRate*4),
	}
}

// Branch evaluates a real conditional branch, updates pitch/timbre on execution,
// and shifts harmonic character more dramatically when branch direction flips.
func (s *Synth) Branch(cond bool, label string) bool {
	prev, seen := s.prevTaken[label]
	flipped := seen && prev != cond
	s.prevTaken[label] = cond

	// Use current sample position and byte neighborhood to derive deterministic-yet-reactive shifts.
	b := s.binaryBytes[s.sampleIdx%len(s.binaryBytes)]
	semitoneShift := float64(int(b)%7) - 3.0

	if cond {
		semitoneShift += 4.0
		s.timbre = clamp01(s.timbre + 0.14)
		s.waveLen = clampInt(s.waveLen-8, 32, 512)
	} else {
		semitoneShift -= 2.0
		s.timbre = clamp01(s.timbre - 0.09)
		s.waveLen = clampInt(s.waveLen+12, 32, 512)
	}

	if flipped {
		// Branch direction reversal leaps into a new region of the executable's bytes.
		jump := int(binary.LittleEndian.Uint16(s.binaryBytes[(s.sampleIdx*2)%(len(s.binaryBytes)-1):]))
		s.waveOffset = (s.waveOffset + jump + 137) % len(s.binaryBytes)
		semitoneShift += 5.0
		s.timbre = clamp01(s.timbre + 0.25)
	} else {
		s.waveOffset = (s.waveOffset + int(b) + 1) % len(s.binaryBytes)
	}

	targetFreq := s.baseFreq * math.Pow(2.0, semitoneShift/12.0)
	s.freq = clampFloat(targetFreq, 55.0, 880.0)

	s.events = append(s.events, BranchEvent{
		ID:       len(s.events) + 1,
		Label:    label,
		Taken:    cond,
		Flipped:  flipped,
		SampleAt: s.sampleIdx,
	})

	return cond
}

// Render advances synthesis by duration while periodically executing control-flow branches.
func (s *Synth) Render(duration time.Duration) {
	totalSamples := int(duration.Seconds() * sampleRate)
	branchInterval := sampleRate / 12 // ~12 branch decisions per second

	for i := 0; i < totalSamples; i++ {
		if i > 0 && i%branchInterval == 0 {
			s.stepProgramBranches(i)
		}

		sample := s.nextSample()
		s.samples = append(s.samples, sample)
		s.sampleIdx++
	}
}

// stepProgramBranches runs real conditional branches driven by runtime state & binary bytes.
func (s *Synth) stepProgramBranches(step int) {
	curByte := s.binaryBytes[(step*13)%len(s.binaryBytes)]
	entropy := (curByte ^ byte(step>>4)) & 0x0f

	if s.Branch(curByte >= 128, "high-byte-threshold") {
		if s.Branch(entropy%3 == 0, "entropy-mod3-harmonic") {
			s.baseFreq = 146.83 // D3
		} else {
			s.baseFreq = 110.00 // A2
		}
	} else {
		if s.Branch((step/sampleRate)%2 == 1, "odd-second-sub-branch") {
			s.baseFreq = 82.41 // E2
		} else {
			s.baseFreq = 123.47 // B2
		}
	}
}

// nextSample interpolates a wavetable sliced directly from executable bytes and shapes timbre.
func (s *Synth) nextSample() float64 {
	n := len(s.binaryBytes)
	wLen := s.waveLen
	if wLen > n {
		wLen = n
	}

	pos := s.phase * float64(wLen)
	idx0 := int(math.Floor(pos)) % wLen
	idx1 := (idx0 + 1) % wLen
	frac := pos - math.Floor(pos)

	// Convert unsigned executable bytes [0..255] into bipolar [-1.0..1.0] waveform samples.
	raw0 := (float64(s.binaryBytes[(s.waveOffset+idx0)%n]) - 128.0) / 128.0
	raw1 := (float64(s.binaryBytes[(s.waveOffset+idx1)%n]) - 128.0) / 128.0
	wavSample := raw0*(1.0-frac) + raw1*frac

	// Timbre control blends wavefolding and harmonic overtone accentuation.
	drive := 1.0 + s.timbre*4.5
	shaped := foldWave(wavSample * drive)
	overtone := 0.22 * s.timbre * math.Sin(2.0*math.Pi*s.phase*3.0)
	out := clampFloat((1.0-s.timbre)*wavSample+s.timbre*shaped+overtone, -0.95, 0.95)

	// Advance oscillator phase smoothly.
	s.phase += s.freq / float64(sampleRate)
	if s.phase >= 1.0 {
		s.phase -= math.Floor(s.phase)
	}

	return out * 0.65
}

func foldWave(x float64) float64 {
	// Symmetric triangle-like wavefolder for rich metallic/bit-like timbre shifts.
	for x > 1.0 || x < -1.0 {
		if x > 1.0 {
			x = 2.0 - x
		}
		if x < -1.0 {
			x = -2.0 - x
		}
	}
	return x
}

func (s *Synth) WriteWAV(path string) error {
	f, err := os.Create(path)
	if err != nil {
		return err
	}
	defer f.Close()

	numChannels := uint16(1)
	byteRate := uint32(sampleRate * int(numChannels) * (bitDepth / 8))
	blockAlign := uint16(numChannels * (bitDepth / 8))
	dataSize := uint32(len(s.samples) * int(blockAlign))
	riffSize := 36 + dataSize

	// RIFF header
	if _, err := f.WriteString("RIFF"); err != nil {
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, riffSize); err != nil {
		return err
	}
	if _, err := f.WriteString("WAVE"); err != nil {
		return err
	}

	// fmt subchunk
	if _, err := f.WriteString("fmt "); err != nil {
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, uint32(16)); err != nil {
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, uint16(1)); err != nil { // PCM
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, numChannels); err != nil {
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, uint32(sampleRate)); err != nil {
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, byteRate); err != nil {
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, blockAlign); err != nil {
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, uint16(bitDepth)); err != nil {
		return err
	}

	// data subchunk
	if _, err := f.WriteString("data"); err != nil {
		return err
	}
	if err := binary.Write(f, binary.LittleEndian, dataSize); err != nil {
		return err
	}

	for _, v := range s.samples {
		pcm := int16(clampFloat(v, -1.0, 1.0) * 32767.0)
		if err := binary.Write(f, binary.LittleEndian, pcm); err != nil {
			return err
		}
	}

	return nil
}

func (s *Synth) PrintSummary() {
	flips := 0
	takenCount := 0
	for _, ev := range s.events {
		if ev.Taken {
			takenCount++
		}
		if ev.Flipped {
			flips++
		}
	}
	fmt.Printf("Executable bytes loaded: %d\n", len(s.binaryBytes))
	fmt.Printf("Samples rendered: %d (%.2fs @ %dHz)\n", len(s.samples), float64(len(s.samples))/sampleRate, sampleRate)
	fmt.Printf("Conditional branches evaluated: %d (taken=%d, flips=%d)\n", len(s.events), takenCount, flips)
	fmt.Printf("Final pitch: %.2f Hz | Timbre: %.2f | Window: %d bytes @ offset %d\n",
		s.freq, s.timbre, s.waveLen, s.waveOffset)

	// Compact visual sparkline of the last wavetable window.
	var spark strings.Builder
	cols := 64
	for c := 0; c < cols; c++ {
		idx := (s.waveOffset + (c * s.waveLen / cols)) % len(s.binaryBytes)
		norm := float64(s.binaryBytes[idx]) / 255.0 // [0..1]
		level := int(norm * 7.0)
		bars := " .:-=+*#"
		spark.WriteByte(bars[level])
	}
	fmt.Printf("Wavetable slice: [%s]\n", spark.String())
}

func clamp01(v float64) float64 {
	return clampFloat(v, 0.0, 1.0)
}

func clampFloat(v, lo, hi float64) float64 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func clampInt(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func main() {
	exePath, err := os.Executable()
	var raw []byte
	if err == nil {
		raw, _ = os.ReadFile(exePath)
	}

	synth := NewSynth(raw)
	synth.Render(3 * time.Second)

	if err := synth.WriteWAV(outFile); err != nil {
		fmt.Fprintf(os.Stderr, "Failed to write WAV: %v\n", err)
		os.Exit(1)
	}

	synth.PrintSummary()
	fmt.Printf("Saved audio to %s\n", outFile)
}
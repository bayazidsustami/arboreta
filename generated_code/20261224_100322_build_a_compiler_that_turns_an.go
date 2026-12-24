package main

import (
	"bufio"
	"bytes"
	"encoding/binary"
	"flag"
	"fmt"
	"math"
	"os"
	"os/exec"
	"runtime"
	"strings"
	"unicode"
)

const (
	sampleRate = 44100
	baseBPM    = 112.0
)

// NoteEvent represents a single musical or bell strike event in beats.
type NoteEvent struct {
	StartBeat float64
	DurBeats  float64
	Freqs     []float64
	Amp       float64
	IsBell    bool
}

// CompileStats summarizes what the text compiler heard in the input.
type CompileStats struct {
	Words            int
	PunctShifts      int
	ForgottenSemicol int
	TotalBeats       float64
}

// CompileText parses text into a playable score of chords, tempo shifts, and dissonant bells.
func CompileText(src string) ([]NoteEvent, CompileStats) {
	var events []NoteEvent
	var stats CompileStats

	bpm := baseBPM
	cursorBeat := 0.0
	var wordBuf strings.Builder
	var lineBuf strings.Builder

	// Major pentatonic root pool (C4, D4, E4, G4, A4, C5) mapped by word length.
	scale := []float64{261.63, 293.66, 329.63, 392.00, 440.00, 523.25}

	flushWord := func() {
		if wordBuf.Len() == 0 {
			return
		}
		w := wordBuf.String()
		wordBuf.Reset()
		stats.Words++

		// Map word length to a rich chord voicing.
		n := len(w)
		root := scale[n%len(scale)]
		var chord []float64
		switch {
		case n <= 2:
			// Open fifth for short anchor words.
			chord = []float64{root, root * 1.5}
		case n <= 4:
			// Major triad.
			chord = []float64{root, root * 1.25, root * 1.5}
		case n <= 6:
			// Major 7th for flowing mid-length words.
			chord = []float64{root, root * 1.25, root * 1.5, root * 1.875}
		default:
			// Lydian / add9 shimmer for long words.
			chord = []float64{root, root * 1.25, root * 1.5, root * 1.41421356, root * 2.25}
		}

		// Slight swing/cadence scaled by current BPM.
		durBeats := 0.5 * (baseBPM / bpm)
		if durBeats < 0.2 {
			durBeats = 0.2
		}

		events = append(events, NoteEvent{
			StartBeat: cursorBeat,
			DurBeats:  durBeats,
			Freqs:     chord,
			Amp:       0.14,
			IsBell:    false,
		})
		cursorBeat += durBeats
	}

	// Detect lines that look like code/statements missing a trailing semicolon.
	checkForgottenSemicolon := func(line string) {
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "//") || strings.HasPrefix(trimmed, "#") {
			return
		}
		// Heuristic: looks like an assignment, return, import, or call without ';' or '{' or '}' or ':'.
		looksLikeStmt := strings.Contains(trimmed, "=") ||
			strings.HasPrefix(trimmed, "return ") ||
			strings.HasPrefix(trimmed, "import ") ||
			(strings.Contains(trimmed, "(") && strings.HasSuffix(trimmed, ")"))
		endsCleanly := strings.HasSuffix(trimmed, ";") ||
			strings.HasSuffix(trimmed, "{") ||
			strings.HasSuffix(trimmed, "}") ||
			strings.HasSuffix(trimmed, ":") ||
			strings.HasSuffix(trimmed, ",")

		if looksLikeStmt && !endsCleanly {
			stats.ForgottenSemicol++
			// Dissonant tritone + minor second bell cluster at current beat.
			bellFreqs := []float64{587.33, 830.61, 880.00} // D5 + Ab5 + A5
			events = append(events, NoteEvent{
				StartBeat: cursorBeat,
				DurBeats:  1.4,
				Freqs:     bellFreqs,
				Amp:       0.22,
				IsBell:    true,
			})
		}
	}

	for _, r := range src {
		if unicode.IsLetter(r) || unicode.IsDigit(r) || r == '\'' || r == '_' {
			wordBuf.WriteRune(r)
		} else {
			flushWord()
		}

		if r == '\n' {
			checkForgottenSemicolon(lineBuf.String())
			lineBuf.Reset()
		} else {
			lineBuf.WriteRune(r)
		}

		// Punctuation shifts tempo and inserts musical breathing room.
		switch r {
		case '.':
			flushWord()
			bpm = math.Max(64.0, bpm-12.0)
			stats.PunctShifts++
			cursorBeat += 0.6
		case '!':
			flushWord()
			bpm = math.Min(185.0, bpm+22.0)
			stats.PunctShifts++
			cursorBeat += 0.25
		case '?':
			flushWord()
			bpm = math.Min(170.0, bpm+10.0)
			stats.PunctShifts++
			cursorBeat += 0.45
		case ',':
			flushWord()
			bpm = math.Max(72.0, bpm-4.0)
			stats.PunctShifts++
			cursorBeat += 0.2
		case ';':
			flushWord()
			bpm = baseBPM
			stats.PunctShifts++
			cursorBeat += 0.35
		case ':':
			flushWord()
			bpm = math.Min(160.0, bpm+6.0)
			stats.PunctShifts++
			cursorBeat += 0.3
		}
	}
	flushWord()
	if lineBuf.Len() > 0 {
		checkForgottenSemicolon(lineBuf.String())
	}

	stats.TotalBeats = cursorBeat + 1.0
	return events, stats
}

// RenderWAV synthesizes a music-box tine + dissonant bell score into 16-bit mono PCM WAV bytes.
func RenderWAV(events []NoteEvent, bpm float64) []byte {
	totalSec := 1.0
	for _, ev := range events {
		endSec := (ev.StartBeat + ev.DurBeats) * (60.0 / bpm)
		if endSec+1.2 > totalSec {
			totalSec = endSec + 1.2
		}
	}

	numSamples := int(math.Ceil(totalSec * float64(sampleRate)))
	mix := make([]float64, numSamples)
	secPerBeat := 60.0 / bpm

	for _, ev := range events {
		startSample := int(ev.StartBeat * secPerBeat * float64(sampleRate))
		durSec := ev.DurBeats * secPerBeat
		if ev.IsBell {
			durSec = math.Max(durSec, 1.1)
		} else {
			durSec = math.Max(durSec, 0.45)
		}
		noteSamples := int(durSec * float64(sampleRate))
		if startSample+noteSamples > numSamples {
			noteSamples = numSamples - startSample
		}

		perVoiceAmp := ev.Amp / math.Sqrt(float64(len(ev.Freqs)))
		for i := 0; i < noteSamples; i++ {
			t := float64(i) / float64(sampleRate)
			var sample float64

			if ev.IsBell {
				// Metallic bell partials with fast-to-medium ring and slight FM shimmer.
				for pIdx, f := range ev.Freqs {
					decay := math.Exp(-t * (2.6 + float64(pIdx)*0.7))
					mod := 1.0 + 0.015*math.Sin(2*math.Pi*7.3*t)
					partial1 := math.Sin(2 * math.Pi * f * mod * t)
					partial2 := 0.45 * math.Sin(2*math.Pi*(f*2.756)*t)
					sample += (partial1 + partial2) * decay
				}
			} else {
				// Music-box plucked steel tine: bright initial transient + warm fundamental decay.
				attack := math.Min(1.0, t/0.004)
				for _, f := range ev.Freqs {
					fundDecay := math.Exp(-t * 4.2)
					overtoneDecay := math.Exp(-t * 14.0)
					tine := math.Sin(2*math.Pi*f*t)*fundDecay + 0.25*math.Sin(2*math.Pi*(f*2.0)*t)*overtoneDecay
					sample += attack * tine
				}
			}

			idx := startSample + i
			if idx >= 0 && idx < numSamples {
				mix[idx] += sample * perVoiceAmp
			}
		}
	}

	// Soft-clip / normalize gently to prevent clipping.
	peak := 0.0
	for _, s := range mix {
		if a := math.Abs(s); a > peak {
			peak = a
		}
	}
	gain := 0.85
	if peak > 0.85 {
		gain = 0.85 / peak
	}

	pcmBytes := numSamples * 2
	var buf bytes.Buffer
	buf.Grow(44 + pcmBytes)

	// RIFF / WAVE header.
	buf.WriteString("RIFF")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(36+pcmBytes))
	buf.WriteString("WAVE")
	buf.WriteString("fmt ")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(16))
	_ = binary.Write(&buf, binary.LittleEndian, uint16(1)) // PCM
	_ = binary.Write(&buf, binary.LittleEndian, uint16(1)) // Mono
	_ = binary.Write(&buf, binary.LittleEndian, uint32(sampleRate))
	_ = binary.Write(&buf, binary.LittleEndian, uint32(sampleRate*2))
	_ = binary.Write(&buf, binary.LittleEndian, uint16(2))
	_ = binary.Write(&buf, binary.LittleEndian, uint16(16))
	buf.WriteString("data")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(pcmBytes))

	for _, s := range mix {
		clamped := math.Max(-1.0, math.Min(1.0, s*gain))
		val := int16(clamped * 32767.0)
		_ = binary.Write(&buf, binary.LittleEndian, val)
	}

	return buf.Bytes()
}

// PlayWAV attempts to play the WAV file using common OS audio players.
func PlayWAV(path string) error {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("afplay", path)
	case "windows":
		cmd = exec.Command("powershell", "-c", fmt.Sprintf("(New-Object Media.SoundPlayer '%s').PlaySync();", path))
	default:
		for _, bin := range []string{"aplay", "paplay", "ffplay", "play"} {
			if p, err := exec.LookPath(bin); err == nil {
				if bin == "ffplay" {
					cmd = exec.Command(p, "-nodisp", "-autoexit", "-loglevel", "quiet", path)
				} else {
					cmd = exec.Command(p, path)
				}
				break
			}
		}
		if cmd == nil {
			return fmt.Errorf("no audio player found (tried aplay, paplay, ffplay, play); saved WAV to %s", path)
		}
	}
	return cmd.Run()
}

func readInput(filePath string) (string, error) {
	if filePath != "" {
		b, err := os.ReadFile(filePath)
		if err != nil {
			return "", err
		}
		return string(b), nil
	}

	// Read from stdin if piped; otherwise fall back to a demo snippet.
	info, err := os.Stdin.Stat()
	if err == nil && (info.Mode()&os.ModeCharDevice) == 0 {
		var sb strings.Builder
		scanner := bufio.NewScanner(os.Stdin)
		scanner.Buffer(make([]byte, 64*1024), 4*1024*1024)
		for scanner.Scan() {
			sb.WriteString(scanner.Text())
			sb.WriteByte('\n')
		}
		return sb.String(), scanner.Err()
	}

	return "Whispering pines, quiet snow!\nWhy do bells ring?\nrate = 44100\nreturn rate\n", nil
}

func main() {
	fileFlag := flag.String("f", "", "Path to input text file (defaults to stdin or demo text)")
	outFlag := flag.String("o", "musicbox.wav", "Output WAV file path")
	noPlay := flag.Bool("no-play", false, "Write WAV without attempting audio playback")
	flag.Parse()

	text, err := readInput(*fileFlag)
	if err != nil {
		fmt.Fprintf(os.Stderr, "read error: %v\n", err)
		os.Exit(1)
	}

	events, stats := CompileText(text)
	wav := RenderWAV(events, baseBPM)

	if err := os.WriteFile(*outFlag, wav, 0644); err != nil {
		fmt.Fprintf(os.Stderr, "write error: %v\n", err)
		os.Exit(1)
	}

	fmt.Printf("Compiled %d words | %d tempo shifts | %d forgotten-semicolon bells | %.1f beats -> %s\n",
		stats.Words, stats.PunctShifts, stats.ForgottenSemicol, stats.TotalBeats, *outFlag)

	if !*noPlay {
		if err := PlayWAV(*outFlag); err != nil {
			fmt.Fprintf(os.Stderr, "playback note: %v\n", err)
		}
	}
}
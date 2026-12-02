package main

import (
	"bufio"
	"fmt"
	"math"
	"os"
	"path"
	"sort"
	"strings"
	"time"
)

// Organism represents a symbiotic creature living inside a rock crevice (subdirectory).
type Organism struct {
	Name        string
	Symbiont    string
	Glyph       string
	IdealSalPPT float64 // Preferred salinity in parts per thousand (ppt)
	Health      float64 // 0.0 to 100.0
	Biomass     float64 // Grows when nourished, erodes under heavy waves
}

// TideFile represents a file whose byte length determines water salinity.
type TideFile struct {
	Name      string
	Content   string
	Erosion   float64 // 0.0 to 1.0 cumulative wave wear
	Reads     int
	Salinity  float64 // Computed from byte count (ppt)
}

// ComputeSalinity maps file byte count into realistic tide pool salinity (5 ppt to 45 ppt).
func ComputeSalinity(byteLen int) float64 {
	if byteLen <= 0 {
		return 8.0 // Rain-diluted brackish puddle
	}
	// Smooth logarithmic curve centered around typical tide pool salinity (~32-35 ppt)
	sal := 10.0 + 7.5*math.Log2(float64(byteLen)+1.0)
	if sal > 45.0 {
		sal = 45.0 // Hypersaline evaporation cap
	}
	return math.Round(sal*10) / 10
}

// Crevice represents a directory hosting symbiotic organisms and child entries.
type Crevice struct {
	Name      string
	Organisms []*Organism
	Files     map[string]*TideFile
	Dirs      map[string]*Crevice
	Depth     int
}

// TidePoolFS encapsulates the directory tree, wave energy, and simulation clock.
type TidePoolFS struct {
	Root      *Crevice
	WaveSurge float64 // Current surge intensity from ls / cat commands
	Nutrients float64 // Dissolved nutrients stirred up by waves
	Ticks     int
}

func NewTidePoolFS() *TidePoolFS {
	fs := &TidePoolFS{
		Root: &Crevice{
			Name:  "/",
			Files: make(map[string]*TideFile),
			Dirs:  make(map[string]*Crevice),
			Depth: 0,
		},
		Nutrients: 35.0,
	}

	// Seed initial rock crevices and symbiotic pairs
	kelpCove := fs.ensureDir("/kelp_cove")
	kelpCove.Organisms = []*Organism{
		{Name: "Bull Kelp", Symbiont: "Kelp Isopod", Glyph: "🌿🦀", IdealSalPPT: 33.0, Health: 88.0, Biomass: 42.0},
	}
	fs.putFile("/kelp_cove/holdfast.txt", "Anchored tightly against the basalt shelf in cold Pacific swell.", 0)
	fs.putFile("/kelp_cove/blade_notes.log", strings.Repeat("photosynthesis-cycle ", 18), 0)

	anemoneGrotto := fs.ensureDir("/anemone_grotto")
	anemoneGrotto.Organisms = []*Organism{
		{Name: "Giant Green Anemone", Symbiont: "Zooxanthellae Algae", Glyph: "🌺✨", IdealSalPPT: 34.5, Health: 92.0, Biomass: 36.0},
		{Name: "Hermit Crab", Symbiont: "Hydroid Colony", Glyph: "🐚🪼", IdealSalPPT: 31.0, Health: 84.0, Biomass: 24.0},
	}
	fs.putFile("/anemone_grotto/tentacles.dat", strings.Repeat("cnidocyte-pulse-", 24), 0)

	highShelf := fs.ensureDir("/high_shelf")
	highShelf.Organisms = []*Organism{
		{Name: "Acorn Barnacle", Symbiont: "Micro-Algae Film", Glyph: "🔺🦠", IdealSalPPT: 27.0, Health: 79.0, Biomass: 30.0},
	}
	fs.putFile("/high_shelf/spray_pool.md", "Shallow upper basin warmed by sun and splashed at high tide.", 0)

	fs.putFile("/tide_chart.txt", "Low tide 04:12 | High tide 10:48 | Swell 1.8m NW", 0)
	fs.recalculateAll()
	return fs
}

func cleanPath(p string) string {
	if p == "" || p == "." {
		return "/"
	}
	if !strings.HasPrefix(p, "/") {
		p = "/" + p
	}
	return path.Clean(p)
}

func (fs *TidePoolFS) ensureDir(target string) *Crevice {
	target = cleanPath(target)
	if target == "/" {
		return fs.Root
	}
	parts := strings.Split(strings.TrimPrefix(target, "/"), "/")
	cur := fs.Root
	for _, part := range parts {
		if part == "" {
			continue
		}
		next, ok := cur.Dirs[part]
		if !ok {
			next = &Crevice{
				Name:  part,
				Files: make(map[string]*TideFile),
				Dirs:  make(map[string]*Crevice),
				Depth: cur.Depth + 1,
			}
			// New crevices naturally attract resilient pioneer symbiosis
			next.Organisms = []*Organism{
				{Name: "Purple Sea Urchin", Symbiont: "Commensal Shrimp", Glyph: "🟣🦐", IdealSalPPT: 33.5, Health: 75.0, Biomass: 18.0},
			}
			cur.Dirs[part] = next
		}
		cur = next
	}
	return cur
}

func (fs *TidePoolFS) resolveDir(target string) (*Crevice, bool) {
	target = cleanPath(target)
	if target == "/" {
		return fs.Root, true
	}
	parts := strings.Split(strings.TrimPrefix(target, "/"), "/")
	cur := fs.Root
	for _, part := range parts {
		if part == "" {
			continue
		}
		next, ok := cur.Dirs[part]
		if !ok {
			return nil, false
		}
		cur = next
	}
	return cur, true
}

func (fs *TidePoolFS) resolveFile(target string) (*TideFile, *Crevice, bool) {
	target = cleanPath(target)
	dirPath := path.Dir(target)
	base := path.Base(target)
	d, ok := fs.resolveDir(dirPath)
	if !ok {
		return nil, nil, false
	}
	f, exists := d.Files[base]
	return f, d, exists
}

func (fs *TidePoolFS) putFile(target, content string, extraErosion float64) {
	target = cleanPath(target)
	dirPath := path.Dir(target)
	base := path.Base(target)
	d := fs.ensureDir(dirPath)
	existing, ok := d.Files[base]
	erosion := extraErosion
	reads := 0
	if ok {
		erosion = math.Min(1.0, existing.Erosion+extraErosion)
		reads = existing.Reads
	}
	f := &TideFile{
		Name:     base,
		Content:  content,
		Erosion:  erosion,
		Reads:    reads,
		Salinity: ComputeSalinity(len(content)),
	}
	d.Files[base] = f
}

// averageSalinity computes mean water salinity across a crevice and its sub-crevices.
func (c *Crevice) averageSalinity() float64 {
	var sum float64
	var count int
	for _, f := range c.Files {
		sum += f.Salinity
		count++
	}
	for _, sub := range c.Dirs {
		subAvg := sub.averageSalinity()
		if subAvg > 0 {
			sum += subAvg
			count++
		}
	}
	if count == 0 {
		return 32.0
	}
	return math.Round((sum/float64(count))*10) / 10
}

// TriggerWave simulates water motion caused by ls or cat, nourishing or eroding the pool.
func (fs *TidePoolFS) TriggerWave(intensity float64, scopeDir *Crevice, targetFile *TideFile) {
	fs.Ticks++
	fs.WaveSurge = math.Min(100.0, fs.WaveSurge*0.4+intensity*65.0)
	// Moderate waves stir nutrients; extreme surges carry some away
	fs.Nutrients = math.Clamp(fs.Nutrients+intensity*14.0-math.Max(0, intensity-0.7)*8.0, 5.0, 100.0)

	if targetFile != nil {
		targetFile.Reads++
		targetFile.Erosion = math.Min(1.0, targetFile.Erosion+0.05*intensity)
		// Heavy wave erosion can trim trailing bytes on heavily worn files
		if targetFile.Erosion > 0.75 && len(targetFile.Content) > 4 {
			targetFile.Content = targetFile.Content[:len(targetFile.Content)-1]
			targetFile.Salinity = ComputeSalinity(len(targetFile.Content))
		}
	}

	fs.evolveCrevice(fs.Root, scopeDir, intensity)
}

func (fs *TidePoolFS) evolveCrevice(c *Crevice, focused *Crevice, intensity float64) {
	localBoost := 1.0
	if focused != nil && c == focused {
		localBoost = 1.45
	}
	localSal := c.averageSalinity()

	for _, f := range c.Files {
		f.Salinity = ComputeSalinity(len(f.Content))
		f.Erosion = math.Min(1.0, f.Erosion+0.015*intensity*localBoost)
	}

	for _, org := range c.Organisms {
		salDelta := math.Abs(localSal - org.IdealSalPPT)
		salFactor := math.Max(-1.5, 1.0-(salDelta/12.0)) // Positive when near preferred salinity

		nutrientGain := (fs.Nutrients / 50.0) * intensity * localBoost * 3.2
		erosionLoss := math.Max(0.0, intensity-0.55) * 4.5

		org.Health = math.Clamp(org.Health+salFactor*2.4+nutrientGain*0.6-erosionLoss*0.5, 0.0, 100.0)
		if org.Health > 35.0 {
			org.Biomass = math.Clamp(org.Biomass+nutrientGain*salFactor-erosionLoss, 5.0, 100.0)
		} else {
			org.Biomass = math.Clamp(org.Biomass-2.0-erosionLoss, 5.0, 100.0)
		}
	}

	for _, sub := range c.Dirs {
		fs.evolveCrevice(sub, focused, intensity)
	}
}

func (fs *TidePoolFS) recalculateAll() {
	fs.evolveCrevice(fs.Root, nil, 0.2)
}

// RenderTree draws the living tide pool hierarchy with salinity gauges, erosion marks, and symbionts.
func (fs *TidePoolFS) RenderTree(start *Crevice) string {
	var sb strings.Builder
	poolSal := start.averageSalinity()
	sb.WriteString(fmt.Sprintf("🌊 TIDE POOL [%s] | Swell: %.0f%% | Nutrients: %.0f%% | Avg Salinity: %.1f ppt | Tick #%d\n",
		start.Name, fs.WaveSurge, fs.Nutrients, poolSal, fs.Ticks))
	sb.WriteString(strings.Repeat("─", 78) + "\n")
	fs.renderCrevice(&sb, start, "", true)
	return sb.String()
}

func (fs *TidePoolFS) renderCrevice(sb *strings.Builder, c *Crevice, prefix string, isRoot bool) {
	if !isRoot {
		avgSal := c.averageSalinity()
		var orgTags []string
		for _, o := range c.Organisms {
			orgTags = append(orgTags, fmt.Sprintf("%s %s [H:%.0f%% B:%.0f]", o.Glyph, o.Name, o.Health, o.Biomass))
		}
		symSummary := "empty crevice"
		if len(orgTags) > 0 {
			symSummary = strings.Join(orgTags, " • ")
		}
		sb.WriteString(fmt.Sprintf("%s🪨 %s/ (crevice ~%.1f ppt) — %s\n", prefix, c.Name, avgSal, symSummary))
	}

	childPrefix := prefix
	if !isRoot {
		childPrefix += "   "
	}

	var dirNames []string
	for k := range c.Dirs {
		dirNames = append(dirNames, k)
	}
	sort.Strings(dirNames)

	var fileNames []string
	for k := range c.Files {
		fileNames = append(fileNames, k)
	}
	sort.Strings(fileNames)

	total := len(dirNames) + len(fileNames)
	idx := 0

	for _, dName := range dirNames {
		idx++
		connector := "├── "
		nextPrefix := childPrefix + "│   "
		if idx == total {
			connector = "└── "
			nextPrefix = childPrefix + "    "
		}
		_ = connector
		fs.renderCrevice(sb, c.Dirs[dName], childPrefix+strings.TrimSpace(connector)+" ", false)
		_ = nextPrefix
	}

	for _, fName := range fileNames {
		idx++
		f := c.Files[fName]
		connector := "├── "
		if idx == total {
			connector = "└── "
		}
		barLen := int(math.Clamp(f.Salinity/45.0*10.0, 1.0, 10.0))
		salBar := strings.Repeat("█", barLen) + strings.Repeat("░", 10-barLen)
		erodedMark := ""
		if f.Erosion >= 0.4 {
			erodedMark = fmt.Sprintf(" [eroded %.0f%%]", f.Erosion*100)
		}
		sb.WriteString(fmt.Sprintf("%s%s💧 %-20s %3dB | sal %4.1f ppt [%s]%s\n",
			childPrefix, connector, f.Name, len(f.Content), f.Salinity, salBar, erodedMark))
	}
}

func (fs *TidePoolFS) Exec(line string) string {
	fields := strings.Fields(line)
	if len(fields) == 0 {
		return ""
	}
	cmd := fields[0]
	args := fields[1:]

	switch cmd {
	case "ls":
		target := "/"
		if len(args) > 0 {
			target = args[0]
		}
		if f, _, ok := fs.resolveFile(target); ok {
			fs.TriggerWave(0.45, nil, f)
			return fmt.Sprintf("🌊 Wave ripples across %s (%dB, %.1f ppt)\n", f.Name, len(f.Content), f.Salinity)
		}
		d, ok := fs.resolveDir(target)
		if !ok {
			return fmt.Sprintf("🪨 No rock crevice or water pocket at %s\n", target)
		}
		fs.TriggerWave(0.65, d, nil)
		return fs.RenderTree(d)

	case "cat":
		if len(args) == 0 {
			return "Usage: cat <file_path>\n"
		}
		f, crev, ok := fs.resolveFile(args[0])
		if !ok {
			return fmt.Sprintf("🪨 File not found in tide pool: %s\n", args[0])
		}
		// Reading a file surges water through its host crevice
		fs.TriggerWave(0.85, crev, f)
		var out strings.Builder
		out.WriteString(fmt.Sprintf("🌊 Surge through %s (%.1f ppt, erosion %.0f%%):\n%s\n",
			cleanPath(args[0]), f.Salinity, f.Erosion*100, f.Content))
		if len(crev.Organisms) > 0 {
			out.WriteString("🦠 Crevice response: ")
			var parts []string
			for _, o := range crev.Organisms {
				parts = append(parts, fmt.Sprintf("%s+%s (health %.0f%%)", o.Name, o.Symbiont, o.Health))
			}
			out.WriteString(strings.Join(parts, ", ") + "\n")
		}
		return out.String()

	case "write", "touch":
		if len(args) < 2 {
			return "Usage: write <file_path> <text...>\n"
		}
		content := strings.Join(args[1:], " ")
		fs.putFile(args[0], content, 0.0)
		fs.TriggerWave(0.35, nil, nil)
		f, _, _ := fs.resolveFile(args[0])
		return fmt.Sprintf("💧 Updated %s (%dB -> %.1f ppt salinity)\n", cleanPath(args[0]), len(f.Content), f.Salinity)

	case "mkdir":
		if len(args) == 0 {
			return "Usage: mkdir <crevice_path>\n"
		}
		fs.ensureDir(args[0])
		fs.TriggerWave(0.4, nil, nil)
		return fmt.Sprintf("🪨 Carved new rock crevice %s with pioneer symbionts\n", cleanPath(args[0]))

	case "tick":
		steps := 1
		if len(args) > 0 {
			fmt.Sscanf(args[0], "%d", &steps)
			if steps < 1 {
				steps = 1
			}
		}
		for i := 0; i < steps; i++ {
			fs.TriggerWave(0.5, nil, nil)
		}
		return fs.RenderTree(fs.Root)

	case "help":
		return "Commands: ls [path] | cat <file> | write <file> <text> | mkdir <dir> | tick [n] | quit\n"

	default:
		return fmt.Sprintf("Unknown tide command %q (type 'help')\n", cmd)
	}
}

func main() {
	fs := NewTidePoolFS()

	// If stdin is piped (non-interactive), replay commands and print final pool state
	stat, _ := os.Stdin.Stat()
	if (stat.Mode() & os.ModeCharDevice) == 0 {
		scanner := bufio.NewScanner(os.Stdin)
		for scanner.Scan() {
			line := strings.TrimSpace(scanner.Text())
			if line == "" || line == "quit" || line == "exit" {
				break
			}
			fmt.Print(fs.Exec(line))
		}
		return
	}

	// Interactive living tide pool shell
	fmt.Print(fs.RenderTree(fs.Root))
	fmt.Println("Type 'ls', 'cat <file>', 'write <file> <text>', 'mkdir <dir>', 'tick', or 'quit'.")
	reader := bufio.NewReader(os.Stdin)
	for {
		fmt.Print("tidepool> ")
		line, err := reader.ReadString('\n')
		if err != nil {
			break
		}
		line = strings.TrimSpace(line)
		if line == "quit" || line == "exit" {
			break
		}
		fmt.Print(fs.Exec(line))
	}
}
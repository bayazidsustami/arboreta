package main

import (
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"math"
	"math/rand"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"
)

const (
	gridW       = 160
	gridH       = 96
	ticks       = 120
	saveEvery   = 30
	buoyStation = "41002" // NOAA NDBC South Hatteras buoy
)

// BuoyWeather holds live atmospheric pressure (hPa) and wind vector data.
type BuoyWeather struct {
	PressureHPa float64 // Barometric pressure in hectopascals
	WindSpeedMS float64 // Wind speed in meters per second
	WindDeg     float64 // Meteorological wind direction in degrees (0..360)
	Source      string
}

// Cell represents a single pixel in the self-erasing mural automaton.
type Cell struct {
	Alive    bool
	HueDeg   int // 0..359
	Age      int // Ticks survived since birth
	Lifespan int // Prime index (1-based) corresponding to HueDeg
}

// primeTable precomputes the first n prime numbers (1-indexed via primes[1..n]).
func primeTable(n int) []int {
	primes := make([]int, 0, n)
	candidate := 2
	for len(primes) < n {
		isPrime := true
		limit := int(math.Sqrt(float64(candidate)))
		for d := 2; d <= limit; d++ {
			if candidate%d == 0 {
				isPrime = false
				break
			}
		}
		if isPrime {
			primes = append(primes, candidate)
		}
		candidate++
	}
	return primes
}

// primeIndexForHue returns a 1-based prime index for a given hue angle (0..359).
// Larger hue angles map to higher primes, giving richer hues longer lifespans.
func primeIndexForHue(hueDeg int, primes []int) int {
	h := ((hueDeg % 360) + 360) % 360
	// Map 0..359 onto prime indices 1..len(primes)
	idx := 1 + (h*(len(primes)-1))/359
	if idx < 1 {
		idx = 1
	}
	if idx > len(primes) {
		idx = len(primes)
	}
	return idx
}

// fetchBuoyWeather queries NOAA NDBC realtime2 data and falls back gracefully if unreachable.
func fetchBuoyWeather(station string) BuoyWeather {
	url := fmt.Sprintf("[https://www.ndbc.noaa.gov/data/realtime2/%s.txt](https://www.ndbc.noaa.gov/data/realtime2/%s.txt)", station)
	client := &http.Client{Timeout: 6 * time.Second}
	resp, err := client.Get(url)
	if err != nil {
		return fallbackWeather(station)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fallbackWeather(station)
	}

	body, err := io.ReadAll(io.LimitReader(resp.Body, 64*1024))
	if err != nil {
		return fallbackWeather(station)
	}

	lines := strings.Split(string(body), "\n")
	var headerCols, unitCols, dataCols []string
	for _, raw := range lines {
		line := strings.TrimSpace(raw)
		if line == "" {
			continue
		}
		fields := strings.Fields(line)
		if strings.HasPrefix(line, "#") {
			if len(headerCols) == 0 {
				headerCols = fields
			} else if len(unitCols) == 0 {
				unitCols = fields
			}
			continue
		}
		// First non-comment row is the most recent observation
		dataCols = fields
		break
	}

	if len(headerCols) == 0 || len(dataCols) == 0 {
		return fallbackWeather(station)
	}

	colIndex := make(map[string]int, len(headerCols))
	for i, name := range headerCols {
		colIndex[strings.TrimPrefix(name, "#")] = i
	}

	parseField := func(names ...string) (float64, bool) {
		for _, n := range names {
			if idx, ok := colIndex[n]; ok && idx < len(dataCols) {
				valStr := dataCols[idx]
				if valStr == "MM" || valStr == "999" || valStr == "9999" || valStr == "99.0" {
					continue
				}
				if v, err := strconv.ParseFloat(valStr, 64); err == nil {
					return v, true
				}
			}
		}
		return 0, false
	}

	wdir, okDir := parseField("WDIR")
	wspd, okSpd := parseField("WSPD")
	pres, okPres := parseField("PRES", "BAR")

	if !okDir || !okSpd || !okPres {
		return fallbackWeather(station)
	}

	return BuoyWeather{
		PressureHPa: pres,
		WindSpeedMS: wspd,
		WindDeg:     wdir,
		Source:      "NOAA NDBC " + station,
	}
}

func fallbackWeather(station string) BuoyWeather {
	now := time.Now().UTC()
	phase := float64(now.Unix()%86400) / 86400.0 * 2 * math.Pi
	return BuoyWeather{
		PressureHPa: 1013.25 + 9.5*math.Sin(phase),
		WindSpeedMS: 6.5 + 3.2*math.Cos(phase*1.3),
		WindDeg:     math.Mod(135.0+70.0*math.Sin(phase*0.7)+360.0, 360.0),
		Source:      "Synthetic Fallback (" + station + ")",
	}
}

// hslToRGBA converts integer hue (0..359), saturation (0..1), and lightness (0..1) to RGBA.
func hslToRGBA(hueDeg int, s, l float64, alpha uint8) color.RGBA {
	h := float64(((hueDeg%360)+360)%360) / 360.0
	var r, g, b float64
	if s == 0 {
		r, g, b = l, l, l
	} else {
		var q float64
		if l < 0.5 {
			q = l * (1 + s)
		} else {
			q = l + s - l*s
		}
		p := 2*l - q
		hue2rgb := func(t float64) float64 {
			if t < 0 {
				t += 1
			}
			if t > 1 {
				t -= 1
			}
			switch {
			case t < 1.0/6.0:
				return p + (q-p)*6*t
			case t < 1.0/2.0:
				return q
			case t < 2.0/3.0:
				return p + (q-p)*(2.0/3.0-t)*6
			default:
				return p
			}
		}
		r = hue2rgb(h + 1.0/3.0)
		g = hue2rgb(h)
		b = hue2rgb(h - 1.0/3.0)
	}
	return color.RGBA{
		R: uint8(math.Round(r * 255)),
		G: uint8(math.Round(g * 255)),
		B: uint8(math.Round(b * 255)),
		A: alpha,
	}
}

// Automaton governs the 2D cellular grid using live wind vectors and barometric pressure.
type Automaton struct {
	w, h    int
	cur     []Cell
	nxt     []Cell
	primes  []int
	weather BuoyWeather
	rng     *rand.Rand
}

func NewAutomaton(w, h int, weather BuoyWeather, primes []int) *Automaton {
	a := &Automaton{
		w:       w,
		h:       h,
		cur:     make([]Cell, w*h),
		nxt:     make([]Cell, w*h),
		primes:  primes,
		weather: weather,
		rng:     rand.New(rand.NewSource(time.Now().UnixNano())),
	}
	a.seedMural()
	return a
}

func (a *Automaton) idx(x, y int) int {
	xx := ((x % a.w) + a.w) % a.w
	yy := ((y % a.h) + a.h) % a.h
	return yy*a.w + xx
}

func (a *Automaton) seedMural() {
	// Seed pigment bands oriented along the wind vector across the canvas
	rad := a.weather.WindDeg * math.Pi / 180.0
	dx := math.Sin(rad)
	dy := -math.Cos(rad)
	for y := 0; y < a.h; y++ {
		for x := 0; x < a.w; x++ {
			proj := float64(x-a.w/2)*dx + float64(y-a.h/2)*dy
			if a.rng.Float64() < 0.28 {
				hue := int(math.Mod(math.Abs(proj)*1.7+float64(x)*0.8+a.weather.WindDeg, 360.0))
				lifespan := primeIndexForHue(hue, a.primes)
				a.cur[a.idx(x, y)] = Cell{
					Alive:    true,
					HueDeg:   hue,
					Age:      a.rng.Intn(maxInt(1, lifespan/2+1)),
					Lifespan: lifespan,
				}
			}
		}
	}
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

// Step advances the automaton by one tick.
// High pressure tightens birth/survival thresholds (calm high-pressure dome);
// low pressure lowers thresholds (stormy cyclonic activity); wind vector biases advection.
func (a *Automaton) Step() {
	pressureDelta := (a.weather.PressureHPa - 1013.25) / 25.0 // roughly -1..+1
	pressureDelta = math.Max(-1.0, math.Min(1.0, pressureDelta))

	windStrength := math.Min(a.weather.WindSpeedMS/15.0, 1.5)
	rad := a.weather.WindDeg * math.Pi / 180.0
	windVX := math.Sin(rad) * windStrength
	windVY := -math.Cos(rad) * windStrength

	// Pressure modulates effective neighbor energy required for birth & survival
	birthThreshold := 2.35 + pressureDelta*0.65
	surviveMin := 1.4 + pressureDelta*0.45
	surviveMax := 4.4 + pressureDelta*0.5

	for y := 0; y < a.h; y++ {
		for x := 0; x < a.w; x++ {
			var weightedNeighbors float64
			var hueSumSin, hueSumCos float64
			var aliveCount int

			for oy := -1; oy <= 1; oy++ {
				for ox := -1; ox <= 1; ox++ {
					if ox == 0 && oy == 0 {
						continue
					}
					nb := a.cur[a.idx(x+ox, y+oy)]
					if !nb.Alive {
						continue
					}
					// Align neighbor offset with wind vector so downwind neighbors carry extra weight
					align := float64(ox)*windVX + float64(oy)*windVY
					w := 1.0 + 0.45*align
					if w < 0.2 {
						w = 0.2
					}
					weightedNeighbors += w
					aliveCount++

					ang := float64(nb.HueDeg) * math.Pi / 180.0
					hueSumSin += math.Sin(ang) * w
					hueSumCos += math.Cos(ang) * w
				}
			}

			cell := a.cur[a.idx(x, y)]
			nextCell := Cell{}

			if cell.Alive {
				nextAge := cell.Age + 1
				// Self-erasing rule: a pixel erases itself once its age reaches its hue's prime index
				if nextAge >= cell.Lifespan {
					nextCell = Cell{Alive: false}
				} else if weightedNeighbors >= surviveMin && weightedNeighbors <= surviveMax {
					nextCell = Cell{
						Alive:    true,
						HueDeg:   cell.HueDeg,
						Age:      nextAge,
						Lifespan: cell.Lifespan,
					}
				} else {
					// Wind can gently advect surviving pigment one step downwind
					if a.rng.Float64() < 0.18*windStrength {
						tx := x + int(math.Round(windVX))
						ty := y + int(math.Round(windVY))
						tIdx := a.idx(tx, ty)
						if !a.nxt[tIdx].Alive {
							a.nxt[tIdx] = Cell{
								Alive:    true,
								HueDeg:   cell.HueDeg,
								Age:      nextAge,
								Lifespan: cell.Lifespan,
							}
						}
					}
					nextCell = Cell{Alive: false}
				}
			} else {
				// Birth occurs when wind-weighted neighbor energy clears the pressure-tuned threshold
				if weightedNeighbors >= birthThreshold && aliveCount >= 2 {
					avgAngle := math.Atan2(hueSumSin, hueSumCos) * 180.0 / math.Pi
					if avgAngle < 0 {
						avgAngle += 360.0
					}
					// Slight pressure-driven hue drift
					drift := int(math.Round(pressureDelta * 6.0))
					hue := (int(math.Round(avgAngle)) + drift + 360) % 360
					nextCell = Cell{
						Alive:    true,
						HueDeg:   hue,
						Age:      0,
						Lifespan: primeIndexForHue(hue, a.primes),
					}
				} else if a.rng.Float64() < 0.0025*(1.2-pressureDelta*0.5) {
					// Occasional fresh pigment injection from the weather stream
					hue := int(math.Mod(a.weather.WindDeg+float64(a.rng.Intn(90)), 360.0))
					nextCell = Cell{
						Alive:    true,
						HueDeg:   hue,
						Age:      0,
						Lifespan: primeIndexForHue(hue, a.primes),
					}
				}
			}

			if !a.nxt[a.idx(x, y)].Alive {
				a.nxt[a.idx(x, y)] = nextCell
			}
		}
	}

	a.cur, a.nxt = a.nxt, a.cur
	for i := range a.nxt {
		a.nxt[i] = Cell{}
	}
}

// RenderCanvas converts the current grid into an RGBA image where each pixel's brightness
// fades as it approaches its hue's prime-index lifespan.
func (a *Automaton) RenderCanvas(scale int) *image.RGBA {
	if scale < 1 {
		scale = 1
	}
	img := image.NewRGBA(image.Rect(0, 0, a.w*scale, a.h*scale))
	bg := color.RGBA{R: 12, G: 15, B: 22, A: 255}
	for i := range img.Pix {
		if i%4 == 0 {
			img.Pix[i] = bg.R
		} else if i%4 == 1 {
			img.Pix[i] = bg.G
		} else if i%4 == 2 {
			img.Pix[i] = bg.B
		} else {
			img.Pix[i] = bg.A
		}
	}

	for y := 0; y < a.h; y++ {
		for x := 0; x < a.w; x++ {
			c := a.cur[a.idx(x, y)]
			if !c.Alive {
				continue
			}
			lifeRatio := 1.0 - float64(c.Age)/float64(maxInt(1, c.Lifespan))
			if lifeRatio < 0.15 {
				lifeRatio = 0.15
			}
			lightness := 0.28 + 0.34*lifeRatio
			rgba := hslToRGBA(c.HueDeg, 0.85, lightness, 255)
			for sy := 0; sy < scale; sy++ {
				for sx := 0; sx < scale; sx++ {
					img.SetRGBA(x*scale+sx, y*scale+sy, rgba)
				}
			}
		}
	}
	return img
}

func savePNG(filename string, img *image.RGBA) error {
	f, err := os.Create(filename)
	if err != nil {
		return err
	}
	defer f.Close()
	return png.Encode(f, img)
}

func main() {
	primes := primeTable(400)
	weather := fetchBuoyWeather(buoyStation)

	fmt.Printf("Buoy source: %s | Pressure: %.2f hPa | Wind: %.1f m/s @ %.0f deg\n",
		weather.Source, weather.PressureHPa, weather.WindSpeedMS, weather.WindDeg)

	sim := NewAutomaton(gridW, gridH, weather, primes)

	for t := 1; t <= ticks; t++ {
		sim.Step()
		if t%saveEvery == 0 || t == ticks {
			fname := fmt.Sprintf("mural_tick_%03d.png", t)
			if err := savePNG(fname, sim.RenderCanvas(4)); err != nil {
				fmt.Fprintf(os.Stderr, "error saving %s: %v\n", fname, err)
				os.Exit(1)
			}
			alive := 0
			for _, cell := range sim.cur {
				if cell.Alive {
					alive++
				}
			}
			fmt.Printf("Tick %03d/%03d -> saved %s (active pixels: %d)\n", t, ticks, fname, alive)
		}
	}
}
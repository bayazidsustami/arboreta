package main

import (
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"math"
	"math/cmplx"
	"math/rand"
	"net/http"
	"os"
	"time"
)

// CityWeather holds live atmospheric pressure and wind gust data for a city.
type CityWeather struct {
	Name        string
	Lat, Lon    float64
	PressureHPa float64 // e.g., ~980 - 1040 hPa
	WindGustKmh float64 // e.g., 0 - 120 km/h
}

// PoincareCell represents a cell in the hyperbolic disk (Poincare model |z| < 1).
type PoincareCell struct {
	Z      complex128 // Poincare disk coordinate
	Radius float64    // Hyperbolic/Euclidean visual radius scale
	State  int        // 0 = dormant, 1..4 = active phase
	Ink    float64    // Accumulated ink density (0..1+)
	Angle  float64    // Stroke flow direction in radians
	Speed  float64    // Brush velocity / collision energy
}

// openMeteoResponse models the subset of Open-Meteo JSON we need.
type openMeteoResponse struct {
	Current struct {
		SurfacePressure float64 `json:"surface_pressure"`
		WindGusts10m    float64 `json:"wind_gusts_10m"`
	} `json:"current"`
}

// fetchCityWeather retrieves live surface pressure and wind gusts from Open-Meteo,
// falling back smoothly to deterministic harmonic values if offline.
func fetchCityWeather(name string, lat, lon float64, fallbackSeed int64) CityWeather {
	url := fmt.Sprintf(
		"[https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=surface_pressure,wind_gusts_10m](https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=surface_pressure,wind_gusts_10m)",
		lat, lon,
	)
	client := &http.Client{Timeout: 4 * time.Second}
	resp, err := client.Get(url)
	if err == nil {
		defer resp.Body.Close()
		if resp.StatusCode == http.StatusOK {
			body, readErr := io.ReadAll(resp.Body)
			if readErr == nil {
				var parsed openMeteoResponse
				if jsonErr := json.Unmarshal(body, &parsed); jsonErr == nil && parsed.Current.SurfacePressure > 0 {
					return CityWeather{
						Name:        name,
						Lat:         lat,
						Lon:         lon,
						PressureHPa: parsed.Current.SurfacePressure,
						WindGustKmh: parsed.Current.WindGusts10m,
					}
				}
			}
		}
	}

	// Deterministic weather-like fallback when network is unavailable.
	r := rand.New(rand.NewSource(fallbackSeed ^ time.Now().UTC().Unix()/3600))
	return CityWeather{
		Name:        name,
		Lat:         lat,
		Lon:         lon,
		PressureHPa: 995.0 + r.Float64()*35.0,
		WindGustKmh: 8.0 + r.Float64()*55.0,
	}
}

// mobiusTranslate applies a hyperbolic isometry (Mobius transformation) on the Poincare disk:
// T_a(z) = (z - a) / (1 - conj(a) * z), mapping hyperbolic point `a` to the origin.
func mobiusTranslate(z, a complex128) complex128 {
	num := z - a
	den := 1.0 - cmplx.Conj(a)*z
	res := num / den
	if cmplx.Abs(res) >= 0.999 {
		res = (res / complex(cmplx.Abs(res), 0)) * 0.998
	}
	return res
}

// hyperbolicDist computes the hyperbolic distance between two points in the Poincare disk.
func hyperbolicDist(z1, z2 complex128) float64 {
	num := 2.0 * cmplx.Abs(z1-z2) * cmplx.Abs(z1-z2)
	den := (1.0 - cmplx.Abs(z1)*cmplx.Abs(z1)) * (1.0 - cmplx.Abs(z2)*cmplx.Abs(z2))
	if den < 1e-9 {
		den = 1e-9
	}
	arg := 1.0 + num/den
	if arg < 1.0 {
		arg = 1.0
	}
	return math.Acosh(arg)
}

// buildHyperbolicGrid constructs a layered Poincare disk tessellation of cells.
func buildHyperbolicGrid() []PoincareCell {
	cells := []PoincareCell{{
		Z:      0,
		Radius: 0.14,
		State:  1,
		Ink:    0.3,
		Angle:  0,
		Speed:  0.5,
	}}

	rings := []struct {
		rHyper float64
		count  int
		scale  float64
	}{
		{0.35, 6, 0.11},
		{0.75, 12, 0.085},
		{1.20, 20, 0.065},
		{1.70, 28, 0.048},
		{2.25, 36, 0.032},
	}

	rng := rand.New(rand.NewSource(42))
	for rIdx, ring := range rings {
		// Poincare disk radius r_euc = tanh(r_hyper / 2)
		rEuc := math.Tanh(ring.rHyper / 2.0)
		for i := 0; i < ring.count; i++ {
			theta := 2.0*math.Pi*float64(i)/float64(ring.count) + float64(rIdx)*0.21
			z := cmplx.Rect(rEuc, theta)
			st := 0
			if rng.Float64() < 0.28 {
				st = 1 + rng.Intn(4)
			}
			cells = append(cells, PoincareCell{
				Z:      z,
				Radius: ring.scale * (1.0 - 0.55*rEuc*rEuc),
				State:  st,
				Ink:    rng.Float64() * 0.25,
				Angle:  theta + math.Pi/2,
				Speed:  0.3 + rng.Float64()*0.9,
			})
		}
	}
	return cells
}

// stepAutomaton evolves the chaotic hyperbolic cellular automaton using pressure and gusts
// from three distant cities to modulate neighborhood coupling, phase rotation, and collisions.
func stepAutomaton(cells []PoincareCell, cities [3]CityWeather, step int) {
	// Normalize atmospheric signals into chaotic coupling parameters.
	pNorm := ((cities[0].PressureHPa - 1013.25) + (cities[1].PressureHPa - 1013.25)*1.3 - (cities[2].PressureHPa - 1013.25)*0.8) / 25.0
	g0 := cities[0].WindGustKmh / 40.0
	g1 := cities[1].WindGustKmh / 40.0
	g2 := cities[2].WindGustKmh / 40.0
	gustEnergy := (g0 + g1 + g2) / 3.0

	// Mobius anchor shifts gently with city pressure & gust interplay.
	anchor := cmplx.Rect(math.Min(0.45, 0.15+0.12*math.Abs(pNorm)), pNorm*2.1+gustEnergy)

	n := len(cells)
	nextStates := make([]int, n)
	nextAngles := make([]float64, n)
	nextSpeeds := make([]float64, n)

	// Neighbor cutoff in hyperbolic distance.
	neighborRadius := 0.95 + 0.25*math.Tanh(gustEnergy)

	for i := 0; i < n; i++ {
		ci := cells[i]
		activeNeighbors := 0
		sumCos, sumSin := 0.0, 0.0
		collisionBoost := 0.0

		for j := 0; j < n; j++ {
			if i == j {
				continue
			}
			d := hyperbolicDist(ci.Z, cells[j].Z)
			if d <= neighborRadius && cells[j].State > 0 {
				activeNeighbors++
				sumCos += math.Cos(cells[j].Angle)
				sumSin += math.Sin(cells[j].Angle)
				// Detect opposing-phase / crossing trajectories as collisions.
				phaseDiff := math.Abs(math.Sin(ci.Angle - cells[j].Angle))
				if phaseDiff > 0.65 && d < 0.65 {
					collisionBoost += (1.0 / (0.2 + d)) * (0.5 + gustEnergy)
				}
			}
		}

		// Chaotic logistic/tent-like modulation driven by pressure & neighbor count.
		chaosDrive := math.Abs(math.Sin(float64(i)*0.73+float64(step)*0.19+pNorm*3.14159)) * (1.2 + gustEnergy)
		ruleScore := float64(activeNeighbors)*(0.65+0.35*math.Sin(pNorm*2.0)) + chaosDrive*2.2

		// State transitions (0 dormant, 1..4 cyclic/chaotic brush phases).
		newState := ci.State
		if ci.State == 0 {
			if ruleScore > 2.35 || collisionBoost > 1.1 {
				newState = 1 + (int(math.Abs(ruleScore*10)) % 4)
			}
		} else {
			if ruleScore < 1.15 && collisionBoost < 0.4 {
				newState = 0
			} else {
				shift := 1 + (int(gustEnergy*10) % 3)
				newState = ((ci.State - 1 + shift) % 4) + 1
			}
		}

		// Update stroke angle via Mobius flow + neighbor alignment + gust turbulence.
		translated := mobiusTranslate(ci.Z, anchor)
		flowAngle := cmplx.Phase(translated) + math.Pi*0.5
		avgNeighborAngle := math.Atan2(sumSin, sumCos)
		if activeNeighbors == 0 {
			avgNeighborAngle = ci.Angle
		}
		turbulence := g0*math.Sin(float64(step)*0.31+float64(i)) - g2*math.Cos(float64(step)*0.23-float64(i)*0.5)
		newAngle := 0.45*flowAngle + 0.35*avgNeighborAngle + 0.20*(ci.Angle+turbulence*0.6)

		newSpeed := math.Min(2.5, 0.35+0.4*g1+0.35*collisionBoost)

		nextStates[i] = newState
		nextAngles[i] = newAngle
		nextSpeeds[i] = newSpeed
	}

	for i := 0; i < n; i++ {
		cells[i].State = nextStates[i]
		cells[i].Angle = nextAngles[i]
		cells[i].Speed = nextSpeeds[i]
		if cells[i].State > 0 {
			cells[i].Ink = math.Min(1.0, cells[i].Ink+0.12+0.08*cells[i].Speed)
		} else {
			// Gentle ink evaporation on paper
			cells[i].Ink = math.Max(0.0, cells[i].Ink-0.025)
		}
	}
}

// stampInkStroke renders a tapered calligraphic sumi-e brush stroke along a quadratic/cubic
// curve with dry-brush bristle modulation and warm rice-paper bleed.
func stampInkStroke(canvas [][]float64, w, h int, x0, y0, angle, length, baseWidth, darkness float64, rng *rand.Rand) {
	steps := int(math.Max(16, length*1.5))
	// Slight calligraphic curve bend perpendicular to stroke direction.
	perpX := -math.Sin(angle)
	perpY := math.Cos(angle)
	dirX := math.Cos(angle)
	dirY := math.Sin(angle)
	bend := (rng.Float64() - 0.5) * length * 0.35

	for s := 0; s <= steps; s++ {
		t := float64(s) / float64(steps)
		// Brush envelope: swell into belly, taper into fine calligraphic tail.
		envelope := math.Sin(math.Pow(t, 0.72) * math.Pi)
		if t > 0.85 {
			envelope *= (1.0 - t) / 0.15
		}
		width := math.Max(0.8, baseWidth*(0.25+0.95*envelope))

		curveOffset := bend * math.Sin(t*math.Pi)
		cx := x0 + dirX*length*t + perpX*curveOffset
		cy := y0 + dirY*length*t + perpY*curveOffset

		// Bristle striations across brush width (dry-brush effect).
		bristles := int(math.Max(3, width*1.4))
		for b := 0; b < bristles; b++ {
			bt := (float64(b)/float64(bristles-1))*2.0 - 1.0 // -1..1
			// Occasional split-hair gap for authentic sumi-e texture.
			if math.Abs(bt) > 0.75 && rng.Float64() < 0.35 {
				continue
			}
			px := cx + perpX*(bt*width*0.5)
			py := cy + perpY*(bt*width*0.5)

			// Center bristles carry denser ink than outer bristles.
			bristleWeight := (1.0 - 0.55*math.Abs(bt)) * darkness * (0.65 + 0.45*envelope)
			ix := int(math.Round(px))
			iy := int(math.Round(py))

			// Soft feathering kernel for ink bleed into washi/xuan paper.
			rad := int(math.Ceil(width*0.35)) + 1
			for dy := -rad; dy <= rad; dy++ {
				ny := iy + dy
				if ny < 0 || ny >= h {
					continue
				}
				for dx := -rad; dx <= rad; dx++ {
					nx := ix + dx
					if nx < 0 || nx >= w {
						continue
					}
					dist2 := float64(dx*dx + dy*dy)
					bleed := math.Exp(-dist2 / (1.4 + 0.3*width))
					canvas[ny][nx] += bristleWeight * bleed
				}
			}
		}
	}
}

// renderCalligraphyPNG composites the Poincare boundary, subtle hyperbolic geodesics,
// and accumulated ink-wash strokes onto a warm rice-paper image and saves to outPath.
func renderCalligraphyPNG(cells []PoincareCell, outPath string, size int) error {
	inkField := make([][]float64, size)
	for y := 0; y < size; y++ {
		inkField[y] = make([]float64, size)
	}

	cx := float64(size) * 0.5
	cy := float64(size) * 0.5
	diskRadius := float64(size) * 0.44

	rng := rand.New(rand.NewSource(20261217))

	// Render strokes for cells with active states or strong ink trails.
	for i, c := range cells {
		if c.State == 0 && c.Ink < 0.18 {
			continue
		}
		px := cx + real(c.Z)*diskRadius
		py := cy + imag(c.Z)*diskRadius

		// Perspective foreshortening near the Poincare boundary.
		rNorm := cmplx.Abs(c.Z)
		foreshorten := math.Max(0.22, 1.0-0.75*rNorm*rNorm)

		strokeLen := (18.0 + 36.0*c.Speed) * foreshorten * (0.6 + 0.5*float64(c.State))
		strokeWidth := (2.2 + 5.5*c.Ink) * foreshorten * (0.7 + 0.2*float64(c.State))
		darkness := math.Min(0.85, 0.16+0.42*c.Ink+0.08*float64(c.State))

		// Primary calligraphic stroke + secondary colliding/harmonic sweep.
		stampInkStroke(inkField, size, size, px, py, c.Angle, strokeLen, strokeWidth, darkness, rng)
		if c.State >= 3 || (i%3 == 0 && c.Ink > 0.45) {
			stampInkStroke(
				inkField, size, size,
				px+math.Cos(c.Angle+0.6)*4.0*foreshorten,
				py+math.Sin(c.Angle+0.6)*4.0*foreshorten,
				c.Angle+0.42*(float64(c.State)-1.5),
				strokeLen*0.68,
				strokeWidth*0.62,
				darkness*0.65,
				rng,
			)
		}
	}

	img := image.NewRGBA(image.Rect(0, 0, size, size))
	// Warm aged rice-paper base RGB: (246, 240, 226)
	const paperR, paperG, paperB = 246.0, 240.0, 226.0
	// Deep sumi ink RGB: (20, 19, 22)
	const inkR, inkG, inkB = 20.0, 19.0, 22.0

	for y := 0; y < size; y++ {
		for x := 0; x < size; x++ {
			dx := (float64(x) - cx) / diskRadius
			dy := (float64(y) - cy) / diskRadius
			r := math.Hypot(dx, dy)

			// Subtle paper grain.
			grain := (rng.Float64() - 0.5) * 3.5
			baseR := paperR + grain
			baseG := paperG + grain
			baseB := paperB + grain

			// Soft hyperbolic boundary ring.
			ringDist := math.Abs(r - 1.0)
			boundaryInk := 0.0
			if ringDist < 0.018 {
				boundaryInk = 0.55 * (1.0 - ringDist/0.018)
			}

			// Mask outside the Poincare disk gently so strokes can slightly kiss the rim.
			diskMask := 1.0
			if r > 1.03 {
				diskMask = math.Max(0.0, 1.0-(r-1.03)*12.0)
			}

			// Nonlinear sumi-e ink accumulation (wash pooling + deep core).
			rawInk := inkField[y][x]*diskMask + boundaryInk
			alpha := 1.0 - math.Exp(-rawInk*1.35)
			if alpha > 1.0 {
				alpha = 1.0
			}
			if alpha < 0.0 {
				alpha = 0.0
			}

			fr := baseR*(1.0-alpha) + inkR*alpha
			fg := baseG*(1.0-alpha) + inkG*alpha
			fb := baseB*(1.0-alpha) + inkB*alpha

			img.SetRGBA(x, y, color.RGBA{
				R: uint8(math.Max(0, math.Min(255, fr))),
				G: uint8(math.Max(0, math.Min(255, fg))),
				B: uint8(math.Max(0, math.Min(255, fb))),
				A: 255,
			})
		}
	}

	f, err := os.Create(outPath)
	if err != nil {
		return err
	}
	defer f.Close()
	return png.Encode(f, img)
}

func main() {
	// Three distant cities driving the chaotic cellular automaton.
	cities := [3]CityWeather{
		fetchCityWeather("Tokyo", 35.6762, 139.6503, 1001),
		fetchCityWeather("Reykjavik", 64.1466, -21.9426, 2002),
		fetchCityWeather("Buenos Aires", -34.6037, -58.3816, 3003),
	}

	for _, c := range cities {
		fmt.Printf("%-14s | Pressure: %6.1f hPa | Wind Gust: %5.1f km/h\n", c.Name, c.PressureHPa, c.WindGustKmh)
	}

	cells := buildHyperbolicGrid()
	const iterations = 36
	for step := 1; step <= iterations; step++ {
		stepAutomaton(cells, cities, step)
	}

	outFile := "hyperbolic_calligraphy.png"
	if err := renderCalligraphyPNG(cells, outFile, 1200); err != nil {
		fmt.Fprintf(os.Stderr, "render error: %v\n", err)
		os.Exit(1)
	}
	fmt.Printf("Saved %s\n", outFile)
}
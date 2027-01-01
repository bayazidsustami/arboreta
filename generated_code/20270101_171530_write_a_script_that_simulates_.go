package main

import (
	"fmt"
	"math/rand"
	"strings"
	"time"
)

const (
	width      = 72
	height     = 22
	generations = 120
	frameDelay = 90 * time.Millisecond
)

// palette maps cell age (0 = dead, 1..len-1 = alive streak) to ANSI 256-color blocks.
var palette = []string{
	"\x1b[38;5;235m·\x1b[0m", // dead
	"\x1b[38;5;28m▪\x1b[0m",  // newborn
	"\x1b[38;5;35m▪\x1b[0m",  // young
	"\x1b[38;5;43m◆\x1b[0m",  // maturing
	"\x1b[38;5;121m◆\x1b[0m", // seasoned
	"\x1b[38;5;228m✦\x1b[0m", // elder
}

type World struct {
	grid [height][width]int
	next [height][width]int
}

func newWorld(seed int64) *World {
	rng := rand.New(rand.NewSource(seed))
	w := &World{}
	// Seed a central cluster plus sparse cosmic drift so patterns evolve organically.
	for y := 1; y < height-1; y++ {
		for x := 1; x < width-1; x++ {
			inCore := y > height/4 && y < 3*height/4 && x > width/4 && x < 3*width/4
			prob := 0.06
			if inCore {
				prob = 0.34
			}
			if rng.Float64() < prob {
				w.grid[y][x] = 1
			}
		}
	}
	return w
}

// liveNeighbors counts active cells around (x, y) using toroidal wrap-around.
func (w *World) liveNeighbors(x, y int) int {
	count := 0
	for dy := -1; dy <= 1; dy++ {
		ny := (y + dy + height) % height
		for dx := -1; dx <= 1; dx++ {
			if dx == 0 && dy == 0 {
				continue
			}
			nx := (x + dx + width) % width
			if w.grid[ny][nx] > 0 {
				count++
			}
		}
	}
	return count
}

// step advances Conway's Game of Life while tracking survival age for color shading.
func (w *World) step() {
	maxAge := len(palette) - 1
	for y := 0; y < height; y++ {
		for x := 0; x < width; x++ {
			n := w.liveNeighbors(x, y)
			age := w.grid[y][x]
			switch {
			case age > 0 && (n == 2 || n == 3):
				if age < maxAge {
					w.next[y][x] = age + 1
				} else {
					w.next[y][x] = maxAge
				}
			case age == 0 && n == 3:
				w.next[y][x] = 1
			default:
				w.next[y][x] = 0
			}
		}
	}
	w.grid, w.next = w.next, w.grid
}

func (w *World) render(gen int) string {
	var sb strings.Builder
	sb.Grow(width*height*16 + 128)
	// Home cursor and clear screen for smooth flicker-free terminal animation.
	sb.WriteString("\x1b[H\x1b[2J")
	fmt.Fprintf(&sb, "Cellular Automaton (Toroidal Life)  |  Gen %03d/%03d\n", gen, generations)
	sb.WriteString("┌" + strings.Repeat("─", width) + "┐\n")
	for y := 0; y < height; y++ {
		sb.WriteByte('│')
		for x := 0; x < width; x++ {
			sb.WriteString(palette[w.grid[y][x]])
		}
		sb.WriteString("│\n")
	}
	sb.WriteString("└" + strings.Repeat("─", width) + "┘\n")
	return sb.String()
}

func main() {
	world := newWorld(time.Now().UnixNano())
	// Hide cursor during animation and restore it on exit.
	fmt.Print("\x1b[?25l")
	defer fmt.Print("\x1b[?25h")

	for gen := 0; gen <= generations; gen++ {
		fmt.Print(world.render(gen))
		time.Sleep(frameDelay)
		world.step()
	}
}
// Self-reproducing quine that steps a cellular automaton on its 90°-rotated 2D grid.
// Run directly to emit this exact source; pass --rotated (or feed a 90°-rotated
// grid file) to interpret the rotated character matrix as a cellular automaton.

const SRC: &str = include_str!(file!());

fn rotate_90_cw(grid: &str) -> Vec<Vec<char>> {
    let rows: Vec<Vec<char>> = grid.lines().map(|l| l.chars().collect()).collect();
    let h = rows.len();
    let w = rows.iter().map(|r| r.len()).max().unwrap_or(0);
    if h == 0 || w == 0 {
        return Vec::new();
    }
    // Rotate 2D character matrix 90 degrees clockwise: (r, c) -> (c, h - 1 - r).
    (0..w)
        .map(|c| {
            (0..h)
                .rev()
                .map(|r| *rows[r].get(c).unwrap_or(&' '))
                .collect()
        })
        .collect()
}

fn is_live(ch: char) -> bool {
    !matches!(ch, ' ' | '.' | '\n' | '\r')
}

fn step_automaton(grid: &[Vec<char>]) -> Vec<Vec<char>> {
    let h = grid.len();
    let w = grid.iter().map(|r| r.len()).max().unwrap_or(0);
    // Conway-style rule (B3/S23) over the rotated source grid.
    (0..h)
        .map(|r| {
            (0..w)
                .map(|c| {
                    let alive = is_live(*grid[r].get(c).unwrap_or(&' '));
                    let mut live_neighbors = 0;
                    for dr in -1isize..=1 {
                        for dc in -1isize..=1 {
                            if dr == 0 && dc == 0 {
                                continue;
                            }
                            let nr = r as isize + dr;
                            let nc = c as isize + dc;
                            if nr >= 0 && (nr as usize) < h && nc >= 0 && (nc as usize) < w {
                                if is_live(*grid[nr as usize].get(nc as usize).unwrap_or(&' ')) {
                                    live_neighbors += 1;
                                }
                            }
                        }
                    }
                    if alive && (live_neighbors == 2 || live_neighbors == 3) {
                        '#'
                    } else if !alive && live_neighbors == 3 {
                        '*'
                    } else {
                        '.'
                    }
                })
                .collect()
        })
        .collect()
}

fn looks_rotated(src: &str) -> bool {
    let first_line = src.lines().next().unwrap_or("");
    let leading_slashes = src.lines().filter(|l| l.starts_with('/')).count();
    !first_line.starts_with("//") && leading_slashes >= 4
}

fn main() {
    let rotated_mode = std::env::args().any(|arg| arg == "--rotated") || looks_rotated(SRC);
    if rotated_mode {
        let rotated = rotate_90_cw(SRC);
        let next = step_automaton(&rotated);
        for row in next {
            let line: String = row.into_iter().collect();
            println!("{}", line.trim_end());
        }
    } else {
        print!("{}", SRC);
    }
}
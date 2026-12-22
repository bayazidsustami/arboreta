// Barometric Compiler: Syntax is governed by a distant weather station's
// barometric pressure (hPa) and wind speed (kph). High pressure lets programs
// "bloom" with richer constructs; falling pressure and high winds "warp"
// operators or "collapse" structures under squall shear.

use std::fmt;

#[derive(Clone, Copy, Debug)]
struct WeatherReading {
    station: &'static str,
    pressure_hpa: f64,
    wind_kph: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum AtmosphereRegime {
    /// High pressure, calm air: full syntax + "bloom" macro-like repeats
    Bloom,
    /// Moderate pressure, breeze: standard bindings & arithmetic, slight drift
    Steady,
    /// Dropping pressure, brisk wind: tokens/precedence warp under gusts
    Warp,
    /// Severe low pressure or gale: complex blocks collapse into gusts/sparks
    Collapse,
}

impl AtmosphereRegime {
    fn from_weather(w: WeatherReading) -> Self {
        let squall_index = (1013.25 - w.pressure_hpa) + (w.wind_kph * 0.45);
        if w.pressure_hpa >= 1020.0 && w.wind_kph < 18.0 {
            Self::Bloom
        } else if squall_index < 18.0 {
            Self::Steady
        } else if squall_index < 34.0 {
            Self::Warp
        } else {
            Self::Collapse
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
enum Token {
    Let,
    Bloom,
    Ident(String),
    Num(i64),
    Plus,
    Minus,
    Star,
    Eq,
    Semi,
    LBrace,
    RBrace,
    LParen,
    RParen,
    Tilde, // Wind-warped operator
    Spark(String), // Collapsed fragment
}

#[derive(Debug)]
struct CompileDiagnostic {
    line: usize,
    message: String,
}

impl fmt::Display for CompileDiagnostic {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "line {}: {}", self.line, self.message)
    }
}

#[derive(Clone, Debug)]
enum Stmt {
    Bind { name: String, expr: Expr },
    Bloom { count: usize, body: Vec<Stmt> },
    CollapsedGust { raw: String },
}

#[derive(Clone, Debug)]
enum Expr {
    Num(i64),
    Var(String),
    Add(Box<Expr>, Box<Expr>),
    Sub(Box<Expr>, Box<Expr>),
    Mul(Box<Expr>, Box<Expr>),
    /// Warped binary op whose behavior bends with wind speed
    WarpedBreeze(Box<Expr>, Box<Expr>, f64),
}

struct BaroCompiler {
    weather: WeatherReading,
    regime: AtmosphereRegime,
    diagnostics: Vec<CompileDiagnostic>,
}

impl BaroCompiler {
    fn new(weather: WeatherReading) -> Self {
        let regime = AtmosphereRegime::from_weather(weather);
        Self {
            weather,
            regime,
            diagnostics: Vec::new(),
        }
    }

    fn lex(&mut self, source: &str) -> Vec<(usize, Token)> {
        let mut out = Vec::new();
        for (idx, raw_line) in source.lines().enumerate() {
            let line_no = idx + 1;
            let line = raw_line.split("//").next().unwrap_or("").trim();
            if line.is_empty() {
                continue;
            }

            // Under Collapse, lines exceeding wind endurance shear into Sparks
            if self.regime == AtmosphereRegime::Collapse && line.len() > 26 && self.weather.wind_kph > 45.0 {
                self.diagnostics.push(CompileDiagnostic {
                    line: line_no,
                    message: format!(
                        "COLLAPSE: gale ({:.1} kph) sheared long statement into a gust",
                        self.weather.wind_kph
                    ),
                });
                out.push((line_no, Token::Spark(line.to_string())));
                continue;
            }

            let mut chars = line.chars().peekable();
            while let Some(&c) = chars.peek() {
                if c.is_whitespace() {
                    chars.next();
                    continue;
                }
                if c.is_ascii_alphabetic() || c == '_' {
                    let mut word = String::new();
                    while let Some(&ch) = chars.peek() {
                        if ch.is_ascii_alphanumeric() || ch == '_' {
                            word.push(ch);
                            chars.next();
                        } else {
                            break;
                        }
                    }
                    let tok = match word.as_str() {
                        "let" => Token::Let,
                        "bloom" => {
                            if self.regime == AtmosphereRegime::Bloom {
                                Token::Bloom
                            } else {
                                self.diagnostics.push(CompileDiagnostic {
                                    line: line_no,
                                    message: format!(
                                        "BLOOM DENIED: '{}' requires high pressure (>=1020 hPa) & calm wind, got {:.1} hPa",
                                        word, self.weather.pressure_hpa
                                    ),
                                });
                                Token::Spark(word)
                            }
                        }
                        _ => Token::Ident(word),
                    };
                    out.push((line_no, tok));
                } else if c.is_ascii_digit() {
                    let mut digits = String::new();
                    while let Some(&ch) = chars.peek() {
                        if ch.is_ascii_digit() {
                            digits.push(ch);
                            chars.next();
                        } else {
                            break;
                        }
                    }
                    let n = digits.parse::<i64>().unwrap_or(0);
                    out.push((line_no, Token::Num(n)));
                } else {
                    chars.next();
                    match c {
                        '+' => out.push((line_no, Token::Plus)),
                        '-' => out.push((line_no, Token::Minus)),
                        '*' => {
                            if self.regime == AtmosphereRegime::Warp && self.weather.wind_kph >= 25.0 {
                                self.diagnostics.push(CompileDiagnostic {
                                    line: line_no,
                                    message: "WARP: '*' bent into '~' cross-draft by crosswind".into(),
                                });
                                out.push((line_no, Token::Tilde));
                            } else {
                                out.push((line_no, Token::Star));
                            }
                        }
                        '~' => out.push((line_no, Token::Tilde)),
                        '=' => out.push((line_no, Token::Eq)),
                        ';' => out.push((line_no, Token::Semi)),
                        '{' => out.push((line_no, Token::LBrace)),
                        '}' => out.push((line_no, Token::RBrace)),
                        '(' => out.push((line_no, Token::LParen)),
                        ')' => out.push((line_no, Token::RParen)),
                        other => {
                            self.diagnostics.push(CompileDiagnostic {
                                line: line_no,
                                message: format!("unexpected glyph '{}' in {:.1} hPa air", other, self.weather.pressure_hpa),
                            });
                        }
                    }
                }
            }
        }
        out
    }

    fn parse(&mut self, tokens: &[(usize, Token)]) -> Vec<Stmt> {
        let mut pos = 0;
        let mut stmts = Vec::new();

        while pos < tokens.len() {
            let (line, tok) = &tokens[pos];
            match tok {
                Token::Spark(raw) => {
                    stmts.push(Stmt::CollapsedGust { raw: raw.clone() });
                    pos += 1;
                }
                Token::Let => {
                    pos += 1;
                    let name = match tokens.get(pos) {
                        Some((_, Token::Ident(n))) => {
                            pos += 1;
                            n.clone()
                        }
                        _ => {
                            self.diagnostics.push(CompileDiagnostic {
                                line: *line,
                                message: "expected identifier after 'let'".into(),
                            });
                            pos += 1;
                            continue;
                        }
                    };
                    if !matches!(tokens.get(pos), Some((_, Token::Eq))) {
                        self.diagnostics.push(CompileDiagnostic {
                            line: *line,
                            message: format!("expected '=' in binding '{}'", name),
                        });
                        continue;
                    }
                    pos += 1;
                    let expr = self.parse_expr(tokens, &mut pos, *line);
                    if matches!(tokens.get(pos), Some((_, Token::Semi))) {
                        pos += 1;
                    }
                    stmts.push(Stmt::Bind { name, expr });
                }
                Token::Bloom => {
                    pos += 1;
                    let count = match tokens.get(pos) {
                        Some((_, Token::Num(n))) if *n > 0 && *n <= 8 => {
                            pos += 1;
                            *n as usize
                        }
                        _ => {
                            self.diagnostics.push(CompileDiagnostic {
                                line: *line,
                                message: "bloom expects a calm repeat count (1..=8)".into(),
                            });
                            1
                        }
                    };
                    let mut body = Vec::new();
                    if matches!(tokens.get(pos), Some((_, Token::LBrace))) {
                        pos += 1;
                        let mut inner_tokens = Vec::new();
                        let mut depth = 1usize;
                        while pos < tokens.len() && depth > 0 {
                            match &tokens[pos].1 {
                                Token::LBrace => depth += 1,
                                Token::RBrace => {
                                    depth -= 1;
                                    if depth == 0 {
                                        pos += 1;
                                        break;
                                    }
                                }
                                _ => {}
                            }
                            inner_tokens.push(tokens[pos].clone());
                            pos += 1;
                        }
                        body = self.parse(&inner_tokens);
                    }
                    stmts.push(Stmt::Bloom { count, body });
                }
                _ => {
                    pos += 1;
                }
            }
        }

        stmts
    }

    fn parse_expr(&mut self, tokens: &[(usize, Token)], pos: &mut usize, line: usize) -> Expr {
        let mut left = self.parse_factor(tokens, pos, line);
        while let Some((_, op)) = tokens.get(*pos) {
            match op {
                Token::Plus => {
                    *pos += 1;
                    let right = self.parse_factor(tokens, pos, line);
                    left = Expr::Add(Box::new(left), Box::new(right));
                }
                Token::Minus => {
                    *pos += 1;
                    let right = self.parse_factor(tokens, pos, line);
                    left = Expr::Sub(Box::new(left), Box::new(right));
                }
                Token::Tilde => {
                    *pos += 1;
                    let right = self.parse_factor(tokens, pos, line);
                    left = Expr::WarpedBreeze(Box::new(left), Box::new(right), self.weather.wind_kph);
                }
                _ => break,
            }
        }
        left
    }

    fn parse_factor(&mut self, tokens: &[(usize, Token)], pos: &mut usize, line: usize) -> Expr {
        let mut node = self.parse_primary(tokens, pos, line);
        while let Some((_, Token::Star)) = tokens.get(*pos) {
            *pos += 1;
            let rhs = self.parse_primary(tokens, pos, line);
            node = Expr::Mul(Box::new(node), Box::new(rhs));
        }
        node
    }

    fn parse_primary(&mut self, tokens: &[(usize, Token)], pos: &mut usize, line: usize) -> Expr {
        match tokens.get(*pos) {
            Some((_, Token::Num(n))) => {
                *pos += 1;
                Expr::Num(*n)
            }
            Some((_, Token::Ident(name))) => {
                *pos += 1;
                Expr::Var(name.clone())
            }
            Some((_, Token::LParen)) => {
                *pos += 1;
                let inner = self.parse_expr(tokens, pos, line);
                if matches!(tokens.get(*pos), Some((_, Token::RParen))) {
                    *pos += 1;
                } else {
                    self.diagnostics.push(CompileDiagnostic {
                        line,
                        message: "unclosed '(' under shifting barometric load".into(),
                    });
                }
                inner
            }
            _ => {
                *pos += 1;
                self.diagnostics.push(CompileDiagnostic {
                    line,
                    message: "missing operand; defaulting to 0".into(),
                });
                Expr::Num(0)
            }
        }
    }

    fn eval_expr(&self, expr: &Expr, env: &std::collections::HashMap<String, i64>) -> i64 {
        match expr {
            Expr::Num(n) => *n,
            Expr::Var(name) => *env.get(name).unwrap_or(&0),
            Expr::Add(a, b) => self.eval_expr(a, env) + self.eval_expr(b, env),
            Expr::Sub(a, b) => self.eval_expr(a, env) - self.eval_expr(b, env),
            Expr::Mul(a, b) => self.eval_expr(a, env) * self.eval_expr(b, env),
            // Warped operator blends product and wind-scaled difference
            Expr::WarpedBreeze(a, b, wind) => {
                let va = self.eval_expr(a, env);
                let vb = self.eval_expr(b, env);
                let gust_bias = (*wind / 10.0).round() as i64;
                (va * vb) / 2 + (va - vb).abs() * gust_bias
            }
        }
    }

    fn execute(&mut self, source: &str) -> (i64, Vec<String>) {
        let tokens = self.lex(source);
        let program = self.parse(&tokens);
        let mut env = std::collections::HashMap::new();
        let mut trace = Vec::new();
        let mut last_val = 0i64;

        self.run_stmts(&program, &mut env, &mut trace, &mut last_val);
        (last_val, trace)
    }

    fn run_stmts(
        &self,
        stmts: &[Stmt],
        env: &mut std::collections::HashMap<String, i64>,
        trace: &mut Vec<String>,
        last_val: &mut i64,
    ) {
        for stmt in stmts {
            match stmt {
                Stmt::Bind { name, expr } => {
                    let val = self.eval_expr(expr, env);
                    env.insert(name.clone(), val);
                    *last_val = val;
                    trace.push(format!("  {} = {}", name, val));
                }
                Stmt::Bloom { count, body } => {
                    trace.push(format!("  [BLOOM x{}] unfolding calm petals:", count));
                    for cycle in 1..=*count {
                        trace.push(format!("    petal {}/{}:", cycle, count));
                        self.run_stmts(body, env, trace, last_val);
                    }
                }
                Stmt::CollapsedGust { raw } => {
                    let gust_val = raw.bytes().map(|b| (b % 17) as i64).sum::<i64>();
                    *last_val = gust_val;
                    trace.push(format!("  [GUST] collapsed \"{}\" -> {}", raw, gust_val));
                }
            }
        }
    }
}

fn main() {
    let source = r#"
let base = 6 + 4;
let surge = base * 3;
bloom 2 {
  let surge = surge + 2;
}
let final_yield = surge - 4;
"#;

    // Passing weather front at distant station KDSM-R: anticyclone -> squall -> storm -> clearing
    let front_sequence = [
        WeatherReading { station: "KDSM-R", pressure_hpa: 1026.0, wind_kph: 9.0 },
        WeatherReading { station: "KDSM-R", pressure_hpa: 1004.0, wind_kph: 31.0 },
        WeatherReading { station: "KDSM-R", pressure_hpa: 981.0,  wind_kph: 68.0 },
        WeatherReading { station: "KDSM-R", pressure_hpa: 1022.0, wind_kph: 11.0 },
    ];

    for (step, weather) in front_sequence.iter().enumerate() {
        let mut compiler = BaroCompiler::new(*weather);
        let (result, trace) = compiler.execute(source);

        println!(
            "=== Front Step {} | {} | {:.1} hPa | {:.1} kph | Regime: {:?} ===",
            step + 1,
            weather.station,
            weather.pressure_hpa,
            weather.wind_kph,
            compiler.regime
        );

        for diag in &compiler.diagnostics {
            println!("  ! {}", diag);
        }
        for line in trace {
            println!("{}", line);
        }
        println!("  => Output register: {}\n", result);
    }
}
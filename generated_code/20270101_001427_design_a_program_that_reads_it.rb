# Tectonic plate simulator: reads its own source, drifts lines horizontally,
# builds "mountain" indentation ridges on collision, and collapses into a poem.

Plate = Struct.new(:id, :text, :indent, :vx, keyword_init: true)

def load_source
  path = __FILE__
  if path && File.exist?(path) && !path.start_with?("(")
    File.readlines(path, chomp: true)
  else
    # Fallback when executed via stdin or -e
    [
      "def drift_crust(plates, step)",
      "  plates.each do |p|",
      "    p.indent += p.vx",
      "    p.vx = -p.vx if p.indent <= 0 || p.indent >= 36",
      "  end",
      "end",
      "def uplift_ridges(plates)",
      "  plates.each_cons(2) do |a, b|",
      "    if (a.indent - b.indent).abs < 4",
      "      peak = [a.indent, b.indent].max + 3",
      "      a.indent = [peak, 40].min",
      "      b.indent = [peak - 1, 0].max",
      "    end",
      "  end",
      "end"
    ]
  end
end

POEM_STANZAS = [
  "Slow continents of syntax drift across a quiet screen,",
  "Where brackets fold to granite peaks and semicolons lean;",
  "What once was law and logic now erodes to gentle rhyme,",
  "A range of quiet stanzas raised by pressure and by time."
].freeze

def render_epoch(plates, epoch, total_epochs, collapse_ratio)
  puts "=== EPOCH #{epoch}/#{total_epochs} ==="
  plates.each_with_index do |plate, idx|
    # Extract poetic words from comments/strings or blend toward a poem line
    raw_words = plate.text.scan(/[A-Za-z']+/)
    code_fragment = raw_words.first(5).join(" ")
    code_fragment = "stone and fault line" if code_fragment.empty?

    target_line = POEM_STANZAS[idx % POEM_STANZAS.length]
    blended = if collapse_ratio >= 1.0
                target_line
              elsif collapse_ratio > 0.55
                words_a = code_fragment.split
                words_b = target_line.split
                take_b = ((words_b.length) * ((collapse_ratio - 0.55) / 0.45)).round
                (words_b.first(take_b) + words_a.drop(take_b)).join(" ")
              else
                code_fragment
              end

    pad = " " * plate.indent.clamp(0, 44)
    ridge = plate.indent >= 18 ? "^" : "~"
    puts "#{pad}#{ridge} #{blended}"
  end
  puts
end

source_lines = load_source.reject { |l| l.strip.empty? }
plates = source_lines.each_with_index.map do |line, i|
  Plate.new(
    id: i,
    text: line,
    indent: (i * 3) % 16,
    vx: i.even? ? 2 : -2
  )
end

epochs = 14
(1..epochs).each do |epoch|
  # Drift plates horizontally
  plates.each do |p|
    p.indent += p.vx
    if p.indent <= 0
      p.indent = 0
      p.vx = p.vx.abs
    elsif p.indent >= 28
      p.indent = 28
      p.vx = -p.vx.abs
    end
  end

  # Mountain-building collisions: neighboring plates converging push indentation upward
  plates.each_cons(2) do |north, south|
    converging = north.vx > 0 && south.vx < 0
    if converging || (north.indent - south.indent).abs <= 2
      uplift = converging ? 4 : 2
      north.indent = (north.indent + uplift).clamp(0, 36)
      south.indent = (south.indent + (uplift / 2)).clamp(0, 36)
    end
  end

  # Late epochs trigger gravitational collapse into a calm poetic meter
  collapse_ratio = if epoch <= 8
                     0.0
                   else
                     ((epoch - 8).to_f / (epochs - 8)).clamp(0.0, 1.0)
                   end

  if collapse_ratio > 0.0
    plates.each_with_index do |p, idx|
      poetic_indent = (idx % 4) * 2 + 2
      delta = poetic_indent - p.indent
      p.indent = (p.indent + (delta * collapse_ratio).round).clamp(0, 36)
    end
  end

  render_epoch(plates, epoch, epochs, collapse_ratio)
  sleep(0.08) if $stdout.tty?
end

puts "--- COLLAPSED POEM ---"
POEM_STANZAS.each { |line| puts "  #{line}" }
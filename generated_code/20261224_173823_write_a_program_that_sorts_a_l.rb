# Self-contained 2D physics sort where numbers launch into a field of floating
# bumper words, and collisions with bumper words rearrange their list order.

Vec2 = Struct.new(:x, :y) do
  def +(other) Vec2.new(x + other.x, y + other.y) end
  def -(other) Vec2.new(x - other.x, y - other.y) end
  def *(scalar) Vec2.new(x * scalar, y * scalar) end
  def dot(other) x * other.x + y * other.y end
  def length; Math.hypot(x, y); end
  def normalized
    len = length
    len.zero? ? Vec2.new(0.0, 0.0) : Vec2.new(x / len, y / len)
  end
end

BumperWord = Struct.new(:word, :pos, :vel, :radius, :impulse) do
  def step(dt, width, height)
    # Drift bumper words gently in 2D space while keeping them inside arena bounds
    self.pos = pos + vel * dt
    if pos.x - radius < 0.0
      pos.x = radius
      vel.x = vel.x.abs
    elsif pos.x + radius > width
      pos.x = width - radius
      vel.x = -vel.x.abs
    end

    if pos.y - radius < 0.0
      pos.y = radius
      vel.y = vel.y.abs
    elsif pos.y + radius > height
      pos.y = height - radius
      vel.y = -vel.y.abs
    end
  end
end

NumberPuck = Struct.new(:value, :slot, :pos, :vel, :radius, :launched) do
  def launch!(index, total)
    # Launch each number along a distinct 2D trajectory determined by its value and index
    angle = -Math::PI / 3.0 + (index.to_f / [total - 1, 1].max) * (Math::PI / 6.0)
    speed = 140.0 + value.abs * 18.0
    self.vel = Vec2.new(Math.cos(angle) * speed, Math.sin(angle) * speed)
    self.launched = true
  end

  def step(dt, gravity, width, height)
    return unless launched

    self.vel = vel + Vec2.new(0.0, gravity * dt)
    self.pos = pos + vel * dt

    # Bounce off arena walls to sustain multi-collision rearrangement
    if pos.x - radius < 0.0
      pos.x = radius
      vel.x = -vel.x * 0.85
    elsif pos.x + radius > width
      pos.x = width - radius
      vel.x = -vel.x * 0.85
    end

    if pos.y - radius < 0.0
      pos.y = radius
      vel.y = -vel.y * 0.85
    elsif pos.y + radius > height
      pos.y = height - radius
      vel.y = -vel.y * 0.85
    end
  end
end

class PhysicsBumperSorter
  WIDTH = 400.0
  HEIGHT = 240.0
  GRAVITY = 160.0
  DT = 0.02

  def initialize(values, bumper_words = %w[SWAP BOOST DRIFT FLIP NUDGE])
    @pucks = values.each_with_index.map do |val, idx|
      x = 40.0 + idx * ((WIDTH - 80.0) / [values.size - 1, 1].max)
      NumberPuck.new(val, idx, Vec2.new(x, HEIGHT - 25.0), Vec2.new(0.0, 0.0), 12.0, false)
    end

    @bumpers = bumper_words.each_with_index.map do |word, i|
      bx = 70.0 + ((i + 0.5) * (WIDTH - 140.0) / bumper_words.size)
      by = 55.0 + ((i % 2) * 50.0)
      vx = (i.even? ? 1 : -1) * (35.0 + word.length * 6.0)
      vy = (i.even? ? -1 : 1) * (22.0 + i * 7.0)
      BumperWord.new(word, Vec2.new(bx, by), Vec2.new(vx, vy), 14.0 + word.length * 1.5, word.bytes.sum % 7 + 2)
    end
  end

  def sort
    return [] if @pucks.empty?

    # Launch numbers sequentially into the 2D field and simulate until settled
    max_steps = 900
    max_steps.times do |step_idx|
      if step_idx < @pucks.size * 25 && (step_idx % 25).zero?
        puck_idx = step_idx / 25
        @pucks[puck_idx].launch!(puck_idx, @pucks.size)
      end

      @bumpers.each { |b| b.step(DT, WIDTH, HEIGHT) }
      @pucks.each do |puck|
        puck.step(DT, GRAVITY, WIDTH, HEIGHT)
        resolve_bumper_collisions(puck)
      end

      # Apply gentle order-seeking relaxation driven by remaining inversions so sorting converges
      apply_inversion_attraction
      break if settled? && step_idx > @pucks.size * 25
    end

    ordered_values
  end

  private

  def resolve_bumper_collisions(puck)
    return unless puck.launched

    @bumpers.each do |bumper|
      delta = puck.pos - bumper.pos
      dist = delta.length
      min_dist = puck.radius + bumper.radius
      next if dist >= min_dist || dist.zero?

      normal = delta * (1.0 / dist)
      overlap = min_dist - dist
      puck.pos = puck.pos + normal * (overlap * 0.7)
      bumper.pos = bumper.pos - normal * (overlap * 0.3)

      # Elastic-like reflection with bumper word impulse
      rel_vel = puck.vel - bumper.vel
      vn = rel_vel.dot(normal)
      next if vn > 0.0

      restitution = 0.9
      impulse_mag = -(1.0 + restitution) * vn
      puck.vel = puck.vel + normal * impulse_mag + Vec2.new(bumper.impulse * 4.0, -bumper.impulse * 3.0)
      bumper.vel = bumper.vel - normal * (impulse_mag * 0.25)

      # Rearrange slots on collision according to bumper word & relative value order
      rearrange_on_impact(puck, bumper, normal)
    end
  end

  def rearrange_on_impact(puck, bumper, normal)
    neighbors = @pucks.select { |other| other != puck && (other.slot - puck.slot).abs <= 1 }
    return if neighbors.empty?

    target = neighbors.min_by { |other| (other.slot - puck.slot).abs }
    should_swap =
      if puck.slot < target.slot
        puck.value > target.value
      else
        puck.value < target.value
      end

    if should_swap || (bumper.word.length.odd? && normal.x > 0.4)
      puck.slot, target.slot = target.slot, puck.slot
      # Nudge horizontal positions toward their updated slots
      puck.vel = puck.vel + Vec2.new((target.slot - puck.slot) * 24.0, -25.0)
    end
  end

  def apply_inversion_attraction
    # Keep motion alive while any out-of-order pair remains
    inversions = 0
    @pucks.each_with_index do |a, i|
      @pucks[(i + 1)..].each do |b|
        inversions += 1 if (a.slot < b.slot && a.value > b.value) || (a.slot > b.slot && a.value < b.value)
      end
    end
    return if inversions.zero?

    @pucks.each do |puck|
      next unless puck.launched
      if puck.vel.length < 45.0
        puck.vel = puck.vel + Vec2.new(((puck.value % 3) - 1) * 30.0, -40.0)
      end
    end
  end

  def settled?
    @pucks.all? { |p| p.launched && p.vel.length < 18.0 } && sorted_slots?
  end

  def sorted_slots?
    by_slot = @pucks.sort_by(&:slot).map(&:value)
    by_slot == by_slot.sort
  end

  def ordered_values
    @pucks.sort_by(&:slot).map(&:value)
  end
end

if __FILE__ == $PROGRAM_NAME
  input = [42, 7, 19, 3, 28, 11]
  result = PhysicsBumperSorter.new(input).sort
  puts "Input : #{input.inspect}"
  puts "Sorted: #{result.inspect}"
end
local W, H, STEPS = 28, 12, 10
math.randomseed(42)

local function clamp(x, lo, hi)
  if x < lo then return lo end
  if x > hi then return hi end
  return x
end

-- Convert HSV (h in [0,360), s,v in [0,100]) to 8-bit RGB
local function hsv_to_rgb(h, s, v)
  h = h % 360
  s = clamp(s, 0, 100) / 100
  v = clamp(v, 0, 100) / 100
  local c = v * s
  local x = c * (1 - math.abs((h / 60) % 2 - 1))
  local m = v - c
  local r, g, b = 0, 0, 0
  if h < 60 then r, g, b = c, x, 0
  elseif h < 120 then r, g, b = x, c, 0
  elseif h < 180 then r, g, b = 0, c, x
  elseif h < 240 then r, g, b = 0, x, c
  elseif h < 300 then r, g, b = x, 0, c
  else r, g, b = c, 0, x end
  return math.floor((r + m) * 255 + 0.5),
         math.floor((g + m) * 255 + 0.5),
         math.floor((b + m) * 255 + 0.5)
end

-- Initialize grid with varied hues, saturations, and values
local grid = {}
for y = 1, H do
  grid[y] = {}
  for x = 1, W do
    grid[y][x] = {
      h = (x * 19 + y * 37 + math.random(0, 25)) % 360,
      s = math.random(35, 95),
      v = math.random(30, 95),
    }
  end
end

-- Collect 8 Moore neighbors with toroidal wrapping
local function neighbors(snap, x, y)
  local list = {}
  for dy = -1, 1 do
    for dx = -1, 1 do
      if not (dx == 0 and dy == 0) then
        local nx = ((x - 1 + dx) % W) + 1
        local ny = ((y - 1 + dy) % H) + 1
        list[#list + 1] = snap[ny][nx]
      end
    end
  end
  return list
end

-- Execute a miniature stack VM encoded by neighbor colors; mutate hue on /0
local function step_cell(snap, x, y)
  local cell = snap[y][x]
  local h, s, v = cell.h, cell.s, cell.v
  local stack = { math.floor(s / 10), math.floor(v / 10) }
  local div_zeros = 0

  local function push(val)
    if type(val) ~= "number" or val ~= val or math.abs(val) == math.huge then
      val = 0
    end
    if #stack >= 16 then table.remove(stack, 1) end
    stack[#stack + 1] = val
  end

  local function pop()
    if #stack == 0 then return 0 end
    return table.remove(stack)
  end

  for _, nb in ipairs(neighbors(snap, x, y)) do
    local op = math.floor(nb.h / 45) % 8
    local operand = ((nb.s + nb.v) % 13) - 6 -- signed small operand in [-6, 6]
    if op == 0 then
      push(operand)
    elseif op == 1 then
      local b, a = pop(), pop()
      push(a + b)
    elseif op == 2 then
      local b, a = pop(), pop()
      push(a - b)
    elseif op == 3 then
      local b, a = pop(), pop()
      push(a * b)
    elseif op == 4 then
      local b, a = pop(), pop()
      if math.abs(b) < 1e-9 then
        div_zeros = div_zeros + 1
        h = (h + 43 + math.floor(s)) % 360
        push(0)
      else
        push(a / b)
      end
    elseif op == 5 then
      if #stack > 0 then push(stack[#stack]) end
    elseif op == 6 then
      if #stack >= 2 then
        local n = #stack
        stack[n], stack[n - 1] = stack[n - 1], stack[n]
      end
    elseif op == 7 then
      local b, a = pop(), pop()
      if math.abs(b) < 1e-9 then
        div_zeros = div_zeros + 1
        h = (h + 79 + math.floor(v)) % 360
        push(0)
      else
        push(a % b)
      end
    end
  end

  if #stack > 0 then
    local tos = math.floor(stack[#stack])
    s = clamp(((s + tos) % 101 + 101) % 101, 20, 100)
    v = clamp(((v + math.floor(tos * 0.5)) % 101 + 101) % 101, 25, 100)
  end

  return { h = h, s = s, v = v }, div_zeros
end

local function render(step_idx, mutations)
  io.write(string.format("\n--- Generation %d | Hue mutations (/0): %d ---\n", step_idx, mutations))
  for y = 1, H do
    for x = 1, W do
      local c = grid[y][x]
      local r, g, b = hsv_to_rgb(c.h, c.s, c.v)
      io.write(string.format("\27[48;2;%d;%d;%dm  ", r, g, b))
    end
    io.write("\27[0m\n")
  end
end

render(0, 0)
for t = 1, STEPS do
  local snap = {}
  for y = 1, H do
    snap[y] = {}
    for x = 1, W do
      local c = grid[y][x]
      snap[y][x] = { h = c.h, s = c.s, v = c.v }
    end
  end

  local total_mutations = 0
  for y = 1, H do
    for x = 1, W do
      local next_c, m = step_cell(snap, x, y)
      grid[y][x] = next_c
      total_mutations = total_mutations + m
    end
  end
  render(t, total_mutations)
end
-- PrismQuine: Self-rewriting quine, optical ASCII tapestry, and forecast dissolver.
-- Run with no args to emit exact source; pass 'tapestry' to refract & dissolve; pass 'evolve' to rewrite.

local source_lines = {
  "-- PrismQuine: Self-rewriting quine, optical ASCII tapestry, and forecast dissolver.",
  "-- Run with no args to emit exact source; pass 'tapestry' to refract & dissolve; pass 'evolve' to rewrite.",
  "",
  "local source_lines = {",
  "  -- populated dynamically below",
  "}",
  "",
  "local function serialize(lines)",
  "  local out = {}",
  "  for i, line in ipairs(lines) do",
  "    out[#out + 1] = string.format('  %q,', line)",
  "  end",
  "  return table.concat(out, '\\n')",
  "end",
  "",
  "local function quine_text(lines)",
  "  local body = serialize(lines)",
  "  local parts = {}",
  "  for i, line in ipairs(lines) do",
  "    if line == '  -- populated dynamically below' then",
  "      parts[#parts + 1] = body",
  "    else",
  "      parts[#parts + 1] = line",
  "    end",
  "  end",
  "  return table.concat(parts, '\\n') .. '\\n'",
  "end",
  "",
  "local function bend_ray(line, idx)",
  "  -- Snell-inspired phase: n_glass ~ 1.52 + subtle dispersion per line index",
  "  local n = 1.52 + ((idx % 7) * 0.015)",
  "  local weight = 0",
  "  for c = 1, #line do",
  "    weight = (weight + string.byte(line, c) * (c % 11 + 1)) % 997",
  "  end",
  "  local theta_in = ((weight % 45) + 10) * math.pi / 180",
  "  local sin_out = math.max(-0.95, math.min(0.95, math.sin(theta_in) / n))",
  "  local angle_deg = math.deg(math.asin(sin_out))",
  "  return angle_deg, weight",
  "end",
  "",
  "local function tomorrow_weather(seed, idx)",
  "  local conditions = {",
  "    'Crisp cirrus veil & amber sunrise',",
  "    'Breezy barometric trough, scattered cumulus',",
  "    'Clear refracted sky, cool north-west drift',",
  "    'Soft mist at dawn, mild afternoon sun',",
  "    'High-altitude jet stream, brisk gusts',",
  "  }",
  "  local t = os.date('*t', os.time() + 86400)",
  "  local h = (seed + idx * 37 + t.yday * 13) % #conditions + 1",
  "  local temp_c = math.floor(6 + ((seed + idx * 7) % 19) - 4)",
  "  return string.format('%04d-%02d-%02d | %+dC | %s', t.year, t.month, t.day, temp_c, conditions[h])",
  "end",
  "",
  "local function render_tapestry(lines)",
  "  local spectrum = { '.', ':', '-', '~', '*', '+', '#', '@' }",
  "  local out = { '=== OPTICAL PRISM TAPESTRY & FORECAST DISSOLUTION ===' }",
  "  for i, line in ipairs(lines) do",
  "    local angle, weight = bend_ray(line, i)",
  "    local shift = math.floor((angle + 25) / 4)",
  "    local glyph = spectrum[(weight % #spectrum) + 1]",
  "    local pad = string.rep(' ', math.max(0, shift))",
  "    local ray = pad .. string.rep(glyph, math.min(28, math.max(4, #line // 2 + 4)))",
  "    -- Dissolve surviving code into tomorrow's forecast proportional to line index",
  "    local forecast = tomorrow_weather(weight, i)",
  "    local ratio = i / math.max(1, #lines)",
  "    local split = math.floor(#forecast * ratio)",
  "    local dissolved = forecast:sub(1, split) .. string.rep('·', math.max(0, #forecast - split))",
  "    out[#out + 1] = string.format('%02d [%+5.1f°] %-36s >> %s', i, angle, ray, dissolved)",
  "  end",
  "  return table.concat(out, '\\n')",
  "end",
  "",
  "local function rewrite_self(lines)",
  "  local path = arg and arg[0]",
  "  if not path then return false, 'no script path' end",
  "  local next_lines = {}",
  "  for i, line in ipairs(lines) do",
  "    -- Gently perturb comments or spacing on 'evolve' so the quine mutates and stays valid",
  "    if line:match('^%-%- PrismQuine:') then",
  "      local gen = tonumber(line:match('gen=(%d+)')) or 1",
  "      next_lines[i] = '-- PrismQuine: gen=' .. (gen + 1) .. ' | refracted & self-rewritten quine.'",
  "    else",
  "      next_lines[i] = line",
  "    end",
  "  end",
  "  local f, err = io.open(path, 'w')",
  "  if not f then return false, err end",
  "  f:write(quine_text(next_lines))",
  "  f:close()",
  "  return true, path",
  "end",
  "",
  "local mode = arg and arg[1] or 'quine'",
  "if mode == 'tapestry' then",
  "  print(render_tapestry(source_lines))",
  "elseif mode == 'evolve' then",
  "  local ok, info = rewrite_self(source_lines)",
  "  if ok then",
  "    print('Rewrote ' .. info)",
  "  else",
  "    io.stderr:write('Rewrite failed: ' .. tostring(info) .. '\\n')",
  "    os.exit(1)",
  "  end",
  "else",
  "  io.write(quine_text(source_lines))",
  "end",
}

local function serialize(lines)
  local out = {}
  for i, line in ipairs(lines) do
    out[#out + 1] = string.format('  %q,', line)
  end
  return table.concat(out, '\n')
end

local function quine_text(lines)
  local body = serialize(lines)
  local parts = {}
  for i, line in ipairs(lines) do
    if line == '  -- populated dynamically below' then
      parts[#parts + 1] = body
    else
      parts[#parts + 1] = line
    end
  end
  return table.concat(parts, '\n') .. '\n'
end

local function bend_ray(line, idx)
  -- Snell-inspired phase: n_glass ~ 1.52 + subtle dispersion per line index
  local n = 1.52 + ((idx % 7) * 0.015)
  local weight = 0
  for c = 1, #line do
    weight = (weight + string.byte(line, c) * (c % 11 + 1)) % 997
  end
  local theta_in = ((weight % 45) + 10) * math.pi / 180
  local sin_out = math.max(-0.95, math.min(0.95, math.sin(theta_in) / n))
  local angle_deg = math.deg(math.asin(sin_out))
  return angle_deg, weight
end

local function tomorrow_weather(seed, idx)
  local conditions = {
    'Crisp cirrus veil & amber sunrise',
    'Breezy barometric trough, scattered cumulus',
    'Clear refracted sky, cool north-west drift',
    'Soft mist at dawn, mild afternoon sun',
    'High-altitude jet stream, brisk gusts',
  }
  local t = os.date('*t', os.time() + 86400)
  local h = (seed + idx * 37 + t.yday * 13) % #conditions + 1
  local temp_c = math.floor(6 + ((seed + idx * 7) % 19) - 4)
  return string.format('%04d-%02d-%02d | %+dC | %s', t.year, t.month, t.day, temp_c, conditions[h])
end

local function render_tapestry(lines)
  local spectrum = { '.', ':', '-', '~', '*', '+', '#', '@' }
  local out = { '=== OPTICAL PRISM TAPESTRY & FORECAST DISSOLUTION ===' }
  for i, line in ipairs(lines) do
    local angle, weight = bend_ray(line, i)
    local shift = math.floor((angle + 25) / 4)
    local glyph = spectrum[(weight % #spectrum) + 1]
    local pad = string.rep(' ', math.max(0, shift))
    local ray = pad .. string.rep(glyph, math.min(28, math.max(4, #line // 2 + 4)))
    -- Dissolve surviving code into tomorrow's forecast proportional to line index
    local forecast = tomorrow_weather(weight, i)
    local ratio = i / math.max(1, #lines)
    local split = math.floor(#forecast * ratio)
    local dissolved = forecast:sub(1, split) .. string.rep('·', math.max(0, #forecast - split))
    out[#out + 1] = string.format('%02d [%+5.1f°] %-36s >> %s', i, angle, ray, dissolved)
  end
  return table.concat(out, '\n')
end

local function rewrite_self(lines)
  local path = arg and arg[0]
  if not path then return false, 'no script path' end
  local next_lines = {}
  for i, line in ipairs(lines) do
    -- Gently perturb comments or spacing on 'evolve' so the quine mutates and stays valid
    if line:match('^%-%- PrismQuine:') then
      local gen = tonumber(line:match('gen=(%d+)')) or 1
      next_lines[i] = '-- PrismQuine: gen=' .. (gen + 1) .. ' | refracted & self-rewritten quine.'
    else
      next_lines[i] = line
    end
  end
  local f, err = io.open(path, 'w')
  if not f then return false, err end
  f:write(quine_text(next_lines))
  f:close()
  return true, path
end

local mode = arg and arg[1] or 'quine'
if mode == 'tapestry' then
  print(render_tapestry(source_lines))
elseif mode == 'evolve' then
  local ok, info = rewrite_self(source_lines)
  if ok then
    print('Rewrote ' .. info)
  else
    io.stderr:write('Rewrite failed: ' .. tostring(info) .. '\n')
    os.exit(1)
  end
else
  io.write(quine_text(source_lines))
end
-- Storm Fractal Poly-Sequencer (LÖVE / Love2D `main.lua`)
-- Run with: `love .` in a folder containing this file.
-- Translates storm barometric pressure & wind gusts into polyrhythmic percussion
-- and recursive geometric fractals that decay as the storm calms.

local SAMPLE_RATE = 44100
local W, H = 1080, 720

local weather = {
    pressure = 1013.25,      -- hPa (965 = intense storm, 1025+ = calm high pressure)
    targetPressure = 1013.25,
    gust = 2.0,              -- m/s wind gust speed (0..45+)
    targetGust = 2.0,
    stormEnergy = 0.25,      -- 0.0 (calm) .. 1.0 (fierce storm)
    autoSim = true,          -- toggle automatic storm cycle with [SPACE]
    simTime = 0
}

local seq = {
    bpm = 110,
    stepTime = 0,
    -- Polyrhythmic voices: each has its own step counter, division, and pitch/timbre
    voices = {
        { name = "Baro Sub",   div = 3, step = 0, baseFreq = 58,  decay = 0.28, color = {0.25, 0.75, 1.00} },
        { name = "Gust Snap",  div = 5, step = 0, baseFreq = 210, decay = 0.11, color = {1.00, 0.52, 0.20} },
        { name = "Shear Click",div = 7, step = 0, baseFreq = 680, decay = 0.04, color = {0.85, 0.45, 1.00} },
    },
    pulses = {}              -- active visual shockwaves {x, y, r, maxR, alpha, color}
}

local fractal = {
    depth = 2,               -- current active recursion depth (floats smoothly)
    targetDepth = 2,
    twist = 0.25,            -- branch angle modulation from wind gusts
    scale = 0.66,            -- child branch scaling from barometric drop
    spin = 0,
    trailCanvas = nil
}

-- Synthesize a short PCM SoundData buffer for crisp, zero-dependency percussion
local function makePercussionSound(freq, duration, mode)
    local samples = math.max(1, math.floor(SAMPLE_RATE * duration))
    local sd = love.sound.newSoundData(samples, SAMPLE_RATE, 16, 1)
    local phase = 0
    local rngState = math.floor(freq * 131 + duration * 9973)

    for i = 0, samples - 1 do
        local t = i / SAMPLE_RATE
        local env = math.exp(-t * (7.5 / duration)) * (1 - i / samples)
        -- Fast deterministic LCG noise for gusts/transients
        rngState = (1664525 * rngState + 1013904223) % 4294967296
        local noise = (rngState / 2147483648) - 1.0

        local f = freq
        if mode == "sub" then
            f = freq * (1 + 1.4 * math.exp(-t * 28)) -- pitch drop punch
        elseif mode == "snap" then
            f = freq * (1 + 0.6 * noise)
        end

        phase = phase + (2 * math.pi * f) / SAMPLE_RATE
        local tone = math.sin(phase)
        local sample = 0

        if mode == "sub" then
            sample = (tone * 0.8 + noise * 0.2) * env
        elseif mode == "snap" then
            sample = (tone * 0.45 + noise * 0.55) * env
        else
            sample = (noise * 0.75 + math.sin(phase * 2.7) * 0.25) * env
        end

        sd:setSample(i, math.max(-1, math.min(1, sample)))
    end
    return sd
end

local soundBank = {}

local function triggerVoice(v, intensity)
    local mode = (v.div == 3) and "sub" or ((v.div == 5) and "snap" or "click")
    local sd = makePercussionSound(v.baseFreq * (0.85 + 0.4 * intensity), v.decay, mode)
    local src = love.audio.newSource(sd)
    src:setVolume(math.min(0.95, 0.15 + intensity * 0.75))
    -- Pan subtly with wind gust turbulence
    src:setPan(math.max(-0.85, math.min(0.85, math.sin(weather.simTime * 1.7 + v.div) * (0.2 + weather.gust / 45))))
    src:play()

    local angle = (v.step / v.div) * math.pi * 2 + fractal.spin
    local dist = 70 + intensity * 150
    table.insert(seq.pulses, {
        x = W * 0.5 + math.cos(angle) * dist,
        y = H * 0.5 + math.sin(angle) * dist,
        r = 8,
        maxR = 45 + intensity * 120,
        alpha = 0.55 + intensity * 0.45,
        color = v.color
    })
end

-- Recursive geometric polygon-star fractal branch
local function drawFractalBranch(x, y, length, angle, level, maxLevel, twist, scale)
    if level > maxLevel or length < 3 then return end

    local nx = x + math.cos(angle) * length
    local ny = y + math.sin(angle) * length

    local t = level / math.max(1, maxLevel)
    love.graphics.setColor(
        0.20 + t * 0.75,
        0.45 + (1 - math.abs(t - 0.5)) * 0.45,
        1.00 - t * 0.45,
        math.max(0.08, (0.85 - t * 0.55) * (0.35 + weather.stormEnergy * 0.65))
    )
    love.graphics.setLineWidth(math.max(0.75, (maxLevel - level + 1) * 0.9 * (0.4 + weather.stormEnergy)))
    love.graphics.line(x, y, nx, ny)

    -- Small geometric node at branch joint
    if level >= 2 and weather.stormEnergy > 0.25 then
        love.graphics.circle("line", nx, ny, math.max(1.5, length * 0.12))
    end

    local spread = 0.42 + twist * 0.55
    local nextLen = length * scale
    drawFractalBranch(nx, ny, nextLen, angle - spread, level + 1, maxLevel, twist, scale)
    drawFractalBranch(nx, ny, nextLen, angle + spread, level + 1, maxLevel, twist, scale)

    -- Extra center spine emerges during stronger storm gusts
    if weather.stormEnergy > 0.45 then
        drawFractalBranch(nx, ny, nextLen * 0.78, angle + twist * 0.25, level + 1, maxLevel, twist, scale)
    end
end

local function updateWeatherModel(dt)
    weather.simTime = weather.simTime + dt

    if weather.autoSim then
        -- Smoothly sweeps from calm high pressure (1024 hPa, ~2 m/s) into a squall (972 hPa, ~38 m/s) and back
        local cycle = 0.5 - 0.5 * math.cos(weather.simTime * 0.16)
        local gustWave = math.max(0, math.sin(weather.simTime * 0.95) * math.cos(weather.simTime * 0.37))
        weather.targetPressure = 1024 - cycle * 52
        weather.targetGust = 2 + cycle * 26 + gustWave * cycle * 14
    end

    weather.pressure = weather.pressure + (weather.targetPressure - weather.pressure) * math.min(1, dt * 1.6)
    weather.gust = weather.gust + (weather.targetGust - weather.gust) * math.min(1, dt * 3.2)

    -- Pressure drop below 1013 hPa + higher gusts increase storm energy
    local pressFactor = math.max(0, math.min(1, (1015 - weather.pressure) / 48))
    local gustFactor = math.max(0, math.min(1, weather.gust / 36))
    weather.stormEnergy = pressFactor * 0.55 + gustFactor * 0.45

    -- Map storm energy to tempo, fractal complexity, and geometry
    seq.bpm = 85 + weather.stormEnergy * 85
    fractal.targetDepth = 1.5 + weather.stormEnergy * 5.2
    fractal.depth = fractal.depth + (fractal.targetDepth - fractal.depth) * math.min(1, dt * 2.4)
    fractal.twist = (weather.gust / 20) * math.sin(weather.simTime * 1.4)
    fractal.scale = 0.56 + (1 - pressFactor) * 0.14
    fractal.spin = fractal.spin + dt * (0.12 + weather.stormEnergy * 0.85)
end

function love.load()
    love.window.setTitle("Storm Fractal Poly-Sequencer")
    love.window.setMode(W, H, { resizable = false, vsync = true })
    fractal.trailCanvas = love.graphics.newCanvas(W, H)
end

function love.update(dt)
    dt = math.min(dt, 0.05)
    updateWeatherModel(dt)

    -- Advance polyrhythmic clock (16th-note pulse grid driving 3/5/7 divisions)
    local stepDuration = 60 / seq.bpm / 4
    seq.stepTime = seq.stepTime + dt
    while seq.stepTime >= stepDuration do
        seq.stepTime = seq.stepTime - stepDuration
        for _, v in ipairs(seq.voices) do
            v.step = (v.step + 1) % v.div
            -- Calm weather thins out polyrhythms; storms lock in denser accents
            local activeThreshold = 0.08
            local hitChance = math.min(1.0, activeThreshold + weather.stormEnergy * 0.95)
            if v.step == 0 or love.math.random() < hitChance then
                triggerVoice(v, weather.stormEnergy)
            end
        end
    end

    -- Update expanding pulse rings
    for i = #seq.pulses, 1, -1 do
        local p = seq.pulses[i]
        p.r = p.r + (p.maxR - p.r) * math.min(1, dt * 7)
        p.alpha = p.alpha - dt * (1.35 - weather.stormEnergy * 0.5)
        if p.alpha <= 0.01 then
            table.remove(seq.pulses, i)
        end
    end

    -- Render decaying geometric fractal into trail buffer
    love.graphics.setCanvas(fractal.trailCanvas)
    -- Fade faster when weather calms so fractals visibly decay
    local fadeAlpha = 0.06 + (1 - weather.stormEnergy) * 0.16
    love.graphics.setColor(0.03, 0.04, 0.07, fadeAlpha)
    love.graphics.rectangle("fill", 0, 0, W, H)

    local arms = 3 + math.floor(weather.stormEnergy * 5) -- 3 to 8 radial symmetry arms
    local maxLvl = math.max(1, math.floor(fractal.depth + 0.5))
    local baseLen = 55 + weather.stormEnergy * 85

    for a = 0, arms - 1 do
        local baseAngle = fractal.spin + (a / arms) * math.pi * 2
        drawFractalBranch(W * 0.5, H * 0.5, baseLen, baseAngle, 1, maxLvl, fractal.twist, fractal.scale)
    end
    love.graphics.setCanvas()
end

function love.draw()
    love.graphics.clear(0.03, 0.04, 0.07, 1)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(fractal.trailCanvas, 0, 0)

    -- Draw polyrhythmic percussion rings
    for _, p in ipairs(seq.pulses) do
        love.graphics.setColor(p.color[1], p.color[2], p.color[3], math.max(0, p.alpha))
        love.graphics.setLineWidth(2)
        love.graphics.circle("line", p.x, p.y, p.r)
    end

    -- Minimal telemetry & controls HUD
    love.graphics.setColor(0.9, 0.94, 1.0, 0.9)
    love.graphics.print(string.format(
        "PRESSURE: %.1f hPa   GUSTS: %.1f m/s   STORM: %d%%   BPM: %d   DEPTH: %.1f",
        weather.pressure, weather.gust, math.floor(weather.stormEnergy * 100), math.floor(seq.bpm), fractal.depth
    ), 18, 16)

    love.graphics.setColor(0.7, 0.78, 0.9, 0.75)
    love.graphics.print(string.format(
        "[SPACE] Auto-Storm: %s   [UP/DOWN] Gusts   [LEFT/RIGHT] Pressure   [C] Calm Down",
        weather.autoSim and "ON" or "MANUAL"
    ), 18, H - 30)
end

function love.keypressed(key)
    if key == "space" then
        weather.autoSim = not weather.autoSim
    elseif key == "c" then
        weather.autoSim = false
        weather.targetPressure = 1025
        weather.targetGust = 0.5
    elseif key == "up" then
        weather.autoSim = false
        weather.targetGust = math.min(48, weather.targetGust + 5)
    elseif key == "down" then
        weather.autoSim = false
        weather.targetGust = math.max(0, weather.targetGust - 4)
    elseif key == "left" then
        weather.autoSim = false
        weather.targetPressure = math.max(960, weather.targetPressure - 6)
    elseif key == "right" then
        weather.autoSim = false
        weather.targetPressure = math.min(1030, weather.targetPressure + 6)
    end
end
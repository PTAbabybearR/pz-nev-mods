-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: powertrain logic without game objects.
-- Units: SOC is a 0..1 fraction, power in kW, energy in kWh, time in game
-- minutes, speed in km/h (the value the game reports).
require "NEVLib/Util"
require "NEVLib/Config"

local Util, Config = NEVLib.Util, NEVLib.Config
local Powertrain = {}
NEVLib.Powertrain = Powertrain

Powertrain.REX_BASE_RADIUS = 60    -- "vanilla engine = 100 %" in tiles
Powertrain.REGEN_GAME_FACTOR = 1   -- any higher breaks the energy
                                   -- balance: with acceleration paid for, any
                                   -- factor above 1 / (0.6 * 0.9) would make braking a profit
Powertrain.HYBRID_MIN_SPEED = 40   -- km/h
Powertrain.HYSTERESIS = 0.02       -- SOC band that stops on/off flapping at a threshold
Powertrain.HOLD_BAND = 0.08        -- hold points (hybrid 20 % floor, fuel-priority hold, EV 3 %): the
                                   -- range extender stops this much above where it starts. With 2 % a parked
                                   -- car started it every ~5 real minutes for ~1 minute, with 5 % 7 times a parked day
Powertrain.CAMPING_EXIT_SOC = 0.15 -- battery share
Powertrain.EV_REX_SOC = 0.03       -- EV mode: range extender only below this
Powertrain.MODE_EV_MIN_SOC = 0.20  -- EV mode may be picked at or above this
Powertrain.MODE_HYBRID_MIN_SOC = 0.03 -- below this only fuel priority
Powertrain.MAX_STEPS = 2000        -- cap on integration steps for long catch-ups
Powertrain.LIMP_RELEASE_SOC = 0.01 -- empty-battery speed limit ends at this charge
Powertrain.LIMP_MIN_SPEED = 5      -- km/h: the limit never goes below this

-- Vanilla only cuts the engine force above the vehicle's top speed and reaches
-- zero 20 km/h above it (CarController.java:603-609); Speed Demon cuts above
-- 1.15 x, Sunday Driver above 0.75 x (+ 20 each). So a limit of 81 set as the top speed would hold the car at about
-- 101. This returns the top speed that makes vanilla's force reach zero at `capKmh`.
Powertrain.VANILLA_OVERSPEED_BAND = 20
function Powertrain.maxSpeedForCap(capKmh, speedDemon, sundayDriver)
    local m = capKmh - Powertrain.VANILLA_OVERSPEED_BAND
    if speedDemon then
        m = m / 1.15
    elseif sundayDriver then
        m = m / 0.75
    end
    return math.max(1, m)
end

-- Load speed limit: the heavy roll tiers make a loaded car spin when braking
-- and steering hard at speed, so the running mass (BaseVehicle.getMass: script + fitted part items + container
-- contents, people not counted) rounded up to the next 100 picks a top speed. getMass is the mass the physics
-- uses: vanilla refreshes it (updateTotalMass) when the car enters the world, a part item is fitted / removed or
-- a fluid amount changes, not when items go into a container - the limit follows the physics mass, which is what
-- the spin depends on (projectzomboid.jar: only BaseVehicle / VehiclePart call it). One table for every car; tiers
-- not listed (1600 and below) are not limited, above the last one the last one applies (full load cap 1900).
-- How to choose a cap: at it, braking while steering 25 % must yaw no more than vanilla's SUV at 90 km/h (60.7 deg).
-- The table is empty - a loaded car reaches the same top speed as an
-- empty one, like the vanilla / workshop cars. The mechanism stays as the fallback: tiers put back here apply again.
Powertrain.LOAD_CAP_STEP = 100
Powertrain.LOAD_CAPS = {}
Powertrain.LOAD_CAP_TOP = 1900
function Powertrain.loadCapKmh(massKg)
    if not massKg then return nil end
    local tier = math.ceil(math.floor(massKg + 0.5) / Powertrain.LOAD_CAP_STEP) * Powertrain.LOAD_CAP_STEP
    return Powertrain.LOAD_CAPS[math.min(tier, Powertrain.LOAD_CAP_TOP)]
end

---------------------------------------------------------------------------
-- Consumption and regeneration
---------------------------------------------------------------------------

-- Power drawn by driving at `speed` (includes the powered-on idle draw).
function Powertrain.driveKW(cfg, speed)
    local v = math.abs(speed or 0)
    local kw = cfg.idleKW + cfg.driveA * v + cfg.driveB * v * v
    return kw * Config.get("EnergyUse")
end

-- Empty battery, range extender running: the
-- loads are capped at what it generates, like a real EREV's limp mode. The
-- speed at which driving draws `availKW` (generation minus the other loads):
-- solves idle + a v + b v^2 = availKW / EnergyUse.
function Powertrain.limpSpeed(cfg, availKW)
    local p = (availKW or 0) / Config.get("EnergyUse") - cfg.idleKW
    local v
    if p <= 0 then
        v = 0
    elseif cfg.driveB > 0 then
        v = (-cfg.driveA + math.sqrt(cfg.driveA * cfg.driveA + 4 * cfg.driveB * p)) / (2 * cfg.driveB)
    elseif cfg.driveA > 0 then
        v = p / cfg.driveA
    else
        v = 1e9
    end
    return math.max(Powertrain.LIMP_MIN_SPEED, v)
end

-- Kinetic energy difference in kWh between v1 and v2 (km/h).
local function kineticKWh(massKg, v1, v2)
    local a, b = v1 / 3.6, v2 / 3.6 -- m/s
    return 0.5 * massKg * math.abs(a * a - b * b) / 3600000
end

-- Energy to speed up from v1 to v2 (with speed-only power acceleration would be free and braking regen pure profit).
-- Paid at the same energy scale as driving, through a drivetrain efficiency.
Powertrain.DRIVE_EFFICIENCY = 0.9
function Powertrain.accelKWh(cfg, v1, v2)
    v1, v2 = math.abs(v1 or 0), math.abs(v2 or 0)
    if v2 <= v1 then return 0 end
    return kineticKWh(cfg.massKg, v1, v2) / Powertrain.DRIVE_EFFICIENCY * (cfg.energyScale or 1)
        * Config.get("EnergyUse")
end

-- Energy recovered when slowing from v1 to v2 (km/h) without throttle. Never
-- more than accelerating cost (regenEfficiency < DRIVE_EFFICIENCY^-1 at the
-- default sandbox values), so stop-and-go cannot gain charge.
function Powertrain.regenKWh(cfg, v1, v2)
    v1, v2 = math.abs(v1 or 0), math.abs(v2 or 0)
    if v2 >= v1 then return 0 end
    return kineticKWh(cfg.massKg, v1, v2) * cfg.regenEfficiency * (cfg.energyScale or 1)
        * Powertrain.REGEN_GAME_FACTOR * Config.get("Regen")
end

-- 松油门时电机往回拖的力。原版自己就有一份松油门减速（发动机拖滞，所有车一样），这是在它之上多给的。
-- 只管车减得多快；回收多少电仍由 regenKWh 按车速差算，所以从同一车速停下，力度大小不影响回收的电量。
-- 每单位脚本质量多大的力。每台车各记一档（车辆设置「动能回收」），没选过的是默认档
Powertrain.REGEN_LEVELS = { "off", "light", "mid", "strong" }
Powertrain.REGEN_FORCE = { off = 0, light = 1.2, mid = 2.3, strong = 3.8 }
Powertrain.REGEN_DEFAULT = "mid"
Powertrain.REGEN_SHIFT = 8         -- 滑行中换档，力每秒最多变这么多：从关到重约半秒，不会顿一下
Powertrain.REGEN_FADE_KMH = { 5, 15 }  -- 低速收力：到 15 开始减，到 5 没有，最后停下全靠原版，不会顿一下

-- 车上记着的那一档。老存档没有这个字段，别的版本写进来的也可能不认识，都按默认档
function Powertrain.regenLevel(st)
    local level = st.regenLevel
    return Powertrain.REGEN_FORCE[level or ""] and level or Powertrain.REGEN_DEFAULT
end

-- 多给的减速度，米/秒²。力按脚本质量定死，装了货减得就慢，和原版的刹车、拖滞一样。
function Powertrain.regenDecel(kmh, scriptMass, mass, force)
    if not (mass and mass > 0) then return 0 end
    local low, high = Powertrain.REGEN_FADE_KMH[1], Powertrain.REGEN_FADE_KMH[2]
    local share = Util.clamp(((kmh or 0) - low) / (high - low), 0, 1)
    return force * scriptMass / mass * share
end

-- Usable capacity: a worn battery holds less (placeholder curve). `kwh`: the nominal capacity of the
-- battery fitted; default the car's reference (its powertrain's middle battery).
function Powertrain.capacityKWh(cfg, condition, kwh)
    local c = Util.clamp((condition or 100) / 100, 0, 1)
    return (kwh or cfg.batteryKWh) * (0.5 + 0.5 * c)
end

---------------------------------------------------------------------------
-- Range extender
---------------------------------------------------------------------------

-- Should the range extender run? `wasOn` gives hysteresis.
--   mode: "ev" | "hybrid" | "fuel". "ev": the
--   range extender starts only below 3 % (which modes may be picked at which charge: NEVLib/EnergyMode).
--   holdSoc: fuel priority target captured when the mode was selected
--   floor: optional, while the car powers its area (V2L): outside "ev" the charge thresholds below
--     it are raised to it (hybrid's 20 % hold, the fuel priority target), the band kept; hybrid's 80 % speed rule
--     stays as it is
function Powertrain.rexDecide(mode, soc, speed, wasOn, holdSoc, floor)
    local function below(threshold, band)
        if wasOn then return soc < threshold + band end
        return soc < threshold
    end
    local hold = Powertrain.HOLD_BAND
    if mode == "fuel" then
        local target = Util.clamp(holdSoc or 0.8, 0.2, 0.8)
        if floor and floor > target then target = floor end
        return below(target, hold)
    end
    if mode == "hybrid" then
        local low = 0.20
        if floor and floor > low then low = floor end
        if below(low, hold) then return true end -- after draining to 20 % it holds there
        local minSpeed = Powertrain.HYBRID_MIN_SPEED - (wasOn and 5 or 0)
        return math.abs(speed or 0) >= minSpeed and below(0.80, Powertrain.HYSTERESIS)
    end
    return below(Powertrain.EV_REX_SOC, hold)
end

-- Range extender noise in percent of the vanilla engine.
function Powertrain.rexNoisePercent(mode)
    if mode == "fuel" then return Config.get("RexNoiseFuel") end
    return Config.get("RexNoiseHybrid")
end

-- The vanilla "engine loudness to zombies" sandbox multiplier (SandboxVars.ZombieAttractionMultiplier, 0-100,
-- default 1; vanilla multiplies the engine's loudness by it) scales the range extender's noise too. 0 = silent, like
-- the vanilla engine. Capped at REX_MAX_RADIUS: at the multiplier's top (100) the radius would be 6000 tiles and
-- addSound would sweep every loaded zombie each update; 300 is already past the loaded area.
Powertrain.REX_MAX_RADIUS = 300
function Powertrain.rexNoiseRadius(mode)
    local pct = Powertrain.rexNoisePercent(mode) or 0
    if pct <= 0 then return 0 end
    local mult = tonumber(Config.vanilla("ZombieAttractionMultiplier", 1)) or 1
    if mult <= 0 then return 0 end
    return math.min(Powertrain.REX_MAX_RADIUS, math.floor(Powertrain.REX_BASE_RADIUS * pct / 100 * mult + 0.5))
end

-- electricity per litre the range extender gets out of the tank: the library's one price E (cfg.rexFuelKWhPerL)
-- divided by the vanilla "gas consumption" sandbox multiplier (SandboxVars.CarGasConsumption, 0-100, default 1), so
-- the range extender burns fuel like a vanilla engine on that server (electricity itself follows our
-- own consumption option, not this one). nil = fuel is free (multiplier 0, vanilla allows it): nothing is burnt.
-- Used by every path that burns the car's tank for electricity: driving / parked top-up (Parts), the range estimate
-- (rangeKm) and vehicle-to-load (V2L.payBack).
function Powertrain.fuelKWhPerL(cfg)
    local e = cfg and tonumber(cfg.rexFuelKWhPerL) or 0
    if e <= 0 then return 0 end
    local mult = tonumber(Config.vanilla("CarGasConsumption", 1)) or 1
    if mult <= 0 then return nil end
    return e / mult
end

function Powertrain.rexOutputKW(cfg, mode)
    if mode == "fuel" then return cfg.rexKW * cfg.rexFuelPriorityFactor end
    return cfg.rexKW
end

---------------------------------------------------------------------------
-- Energy integration over one part update (seconds of driving or a long
-- catch-up after the area was unloaded). Thresholds (range extender start /
-- stop, camping auto-exit, empty battery, full charge) are evaluated inside
-- the interval, not only at its end.
--
-- p = {
--   soc, capKWh, minutes,
--   driveKW,        -- while powered on (0 when off)
--   heaterKW,       -- heater/AC while powered
--   campingKW,      -- camping mode extra load (0 when not camping)
--   accessoryKW,    -- the screen while on, the pedestrian monitor while powered
--   chargeKW,       -- from a charger (0 when not charging); 充满后继续供电，负载由桩出
--   chargeKWhMax,   -- nil = unlimited; else the most the charger can deliver
--                   -- (a generator's fuel left)
--   rex = nil | { mode, holdSoc, speed, wasOn, fuelL, kw, fuelKWhPerL, healthy, allowed, parked, floor }
--                 (fuelKWhPerL: Powertrain.fuelKWhPerL, nil = free fuel)
--                 (floor: Powertrain.rexDecide, while powering the area)
--                 (parked: 停着、没露营；桩中途没电时电量低于 3 %，从那时起停车补电)
-- }
-- returns { soc, rexOn, fuelUsedL, rexMinutes, campingExit, depleted,
--           chargedKWh,   -- what the charger put in (nothing past full)
--           limited, genKW } -- empty battery and the loads above generation:
--            -- the caller limits the speed
---------------------------------------------------------------------------
function Powertrain.simulate(p)
    local out = { soc = p.soc, rexOn = p.rex ~= nil and p.rex.wasOn or false, fuelUsedL = 0, rexMinutes = 0,
                  campingExit = false, depleted = false, chargedKWh = 0,
                  limited = false, genKW = 0 }
    local minutes = p.minutes or 0
    if minutes <= 0 or not p.capKWh or p.capKWh <= 0 then return out end
    local steps = math.min(Powertrain.MAX_STEPS, math.max(1, math.ceil(minutes)))
    local dt = minutes / steps
    local soc = p.soc
    local driveKW, heaterKW, campingKW, chargeKW = p.driveKW or 0, p.heaterKW or 0, p.campingKW or 0, p.chargeKW or 0
    local accessoryKW = p.accessoryKW or 0
    local rex = p.rex
    local fuel = rex and rex.fuelL or 0
    local rexOn = out.rexOn
    local rexAllowed, wasPlugged = rex and rex.allowed, false
    for _ = 1, steps do
        local gen = 0
        -- 桩供得上电时增程器不启动；发电机的油在这次补算里用完，从那一步起照原来的规则
        local plugged = chargeKW > 0 and (not p.chargeKWhMax or p.chargeKWhMax - out.chargedKWh > 1e-9)
        if wasPlugged and not plugged and rex and rex.parked and soc < Powertrain.EV_REX_SOC then
            rexAllowed, out.parkedRex = true, true
        end
        wasPlugged = plugged
        if rex and rexAllowed and rex.healthy and fuel > 0 and not plugged then
            rexOn = Powertrain.rexDecide(rex.mode, soc, rex.speed, rexOn, rex.holdSoc, rex.floor)
        else
            rexOn = false
        end
        if rexOn then
            local kw = rex.kw
            local need = rex.fuelKWhPerL and kw * dt / 60 / rex.fuelKWhPerL or 0 -- nil: free fuel
            if need > fuel then
                kw = kw * fuel / need
                need = fuel
            end
            fuel = fuel - need
            out.fuelUsedL = out.fuelUsedL + need
            out.rexMinutes = out.rexMinutes + dt
            gen = kw
        end
        local load = driveKW + heaterKW + campingKW + accessoryKW
        local charged = chargeKW * dt / 60
        if p.chargeKWhMax and charged > p.chargeKWhMax - out.chargedKWh then
            charged = math.max(0, p.chargeKWhMax - out.chargedKWh)
        end
        soc = soc + ((gen - load) * dt / 60 + charged) / p.capKWh
        if soc >= 1 then
            -- what overflows came from the charger first (it is what fills it up)
            charged = math.max(0, charged - (soc - 1) * p.capKWh)
            soc = 1
        end
        out.chargedKWh = out.chargedKWh + charged
        if soc <= 0 then
            soc = 0
            -- a running range extender keeps supplying the loads (series
            -- hybrid): only an empty battery with no generation is "depleted"
            if gen <= 0 then
                if driveKW > 0 or heaterKW > 0 or campingKW > 0 then out.depleted = true end
                driveKW, heaterKW, campingKW, accessoryKW = 0, 0, 0, 0
            elseif load > gen then
                -- what is missing is not drawn from nowhere: the speed comes down
                out.limited = true
                out.genKW = gen
            end
        end
        if campingKW > 0 and soc < Powertrain.CAMPING_EXIT_SOC then
            out.campingExit = true
            campingKW = 0
            -- 没通电的车退出露营时，暖风、中控屏和行人监测都会被关掉（Camping.set 在这次
            -- 更新之后才执行），长时间补算要从退出那一刻就停掉它们的用电，不能扣到整段结束
            if driveKW <= 0 then heaterKW, accessoryKW = 0, 0 end
        end
    end
    out.soc = soc
    out.rexOn = rexOn
    return out
end

---------------------------------------------------------------------------
-- Range estimate (dashboard)
---------------------------------------------------------------------------

function Powertrain.defaultKwhPerKm(cfg)
    return Powertrain.driveKW(cfg, 60) / 60
end

-- "Recent consumption" for the range estimate: kWh per km averaged over about the last
-- RANGE_HORIZON_KM driven, weighted by distance (1 - e^(-km / horizon)), so the same drive gives the same reading
-- however often the part update ran (a fixed 10 % per update would follow the speed within seconds). With no
-- history yet it starts from the car's default (`cfg`), not from the first sample (pulling away at walking pace would
-- drop a full car's range by a fifth).
Powertrain.RANGE_HORIZON_KM = 20
function Powertrain.updateKwhPerKm(prev, kwh, km, cfg)
    if km <= 0.001 then return prev end
    local sample = kwh / km
    prev = prev or (cfg and Powertrain.defaultKwhPerKm(cfg))
    if not prev then return sample end
    return prev + (sample - prev) * (1 - math.exp(-km / Powertrain.RANGE_HORIZON_KM))
end

-- km left on electricity, plus on fuel through the range extender.
-- Returns ev, total, fuelUnlimited. fuel km at the vanilla gas consumption multiplier; at multiplier 0 the
-- range extender burns nothing, so with fuel in the tank the fuel does not limit the range: fuelUnlimited = true and
-- total = ev (callers show "no limit" instead of a number). An empty tank is battery range only, as always.
function Powertrain.rangeKm(cfg, soc, capKWh, kwhPerKm, fuelL)
    local per = kwhPerKm or Powertrain.defaultKwhPerKm(cfg)
    if per <= 0 then return 0, 0, false end
    local ev = soc * capKWh / per
    local fuelKm = 0
    if cfg.powertrain == "EREV" and fuelL and fuelL > 0 then
        local perL = Powertrain.fuelKWhPerL(cfg)
        if not perL then return ev, ev, true end
        fuelKm = fuelL * perL / per
    end
    return ev, ev + fuelKm, false
end

return Powertrain

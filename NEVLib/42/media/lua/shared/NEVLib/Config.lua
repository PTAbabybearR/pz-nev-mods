-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: sandbox options (DESIGN 10) with defaults. Everything reads options
-- through here so tests can inject values and a missing page never errors.
require "NEVLib/Util"

local Config = {}
NEVLib.Config = Config

Config.DEFAULTS = {
    SpawnRate = 1.0,          -- NEV spawn rate multiplier, 0 = none (per-car switches: DESIGN 10.1)
    EnergyUse = 1.0,          -- driving / idle consumption multiplier
    Regen = 1.0,              -- regenerative braking multiplier
    FastChargeSpeed = 1.0,    -- fast charge speed, larger = faster (DESIGN 6.2 / 10, revision 66)
    SlowChargeSpeed = 1.0,    -- home charger speed, larger = faster
    PowerStationSpeed = 1.0,  -- portable power station charge / discharge speed, larger = faster
    ArmorWear = 1.0,          -- x the armor points one hit costs (DESIGN 9.1)
    FastChargeTime = 2.0,     -- old (revision 13 - 65): fast charge = vanilla full refuel x this; read once more, see below
    SlowChargeHours = 7.0,    -- old (I-235 - revision 65): home charger hours for the BEV reference; read once more, see below
    RexNoiseHybrid = 40,      -- range extender noise, % of vanilla engine (hybrid / EV-priority hold)
    RexNoiseFuel = 80,        -- range extender noise, % of vanilla engine (fuel priority)
    AccessoryEnergyUse = 1.0, -- fridge / camping consumption multiplier
    GeneratorFuelFactor = 1.0, -- x the fuel per kWh charged on generator power (DESIGN 6.3, #393)
    FridgeOffCarHours = 24,   -- the fridge works this long after power-off (DESIGN 7.1 revision 15, C5)
    V2LCutoff = 20,           -- vehicle-to-load stops at this charge, % (#180, v2l-design.md 3.6)
    DashSize = 1,             -- the driver's screen: 1 = default, 2 = small (NEVLib/DashSkin)
    ZombieWakeRadius = 15,    -- asleep in an NEV: a zombie this many tiles away wakes the player (DESIGN 11, #182)
}

-- min / max of every numeric option, the same as sandbox-options.txt (L1 checks the two agree; the txt minimum of
-- the TXT_ZERO_MIN options below is 0 for one more y version).
-- Config.get clamps to these, overrides included (DESIGN 10 "clamping", revision 66).
Config.RANGES = {
    SpawnRate = { 0.0, 10.0 },
    EnergyUse = { 0.1, 10.0 },
    Regen = { 0.1, 10.0 },
    FastChargeSpeed = { 0.1, 10.0 },
    SlowChargeSpeed = { 0.1, 10.0 },
    PowerStationSpeed = { 0.1, 10.0 },
    ArmorWear = { 0.1, 10.0 },
    FastChargeTime = { 0.1, 50.0 },
    SlowChargeHours = { 0.5, 48.0 },
    RexNoiseHybrid = { 1, 200 },
    RexNoiseFuel = { 1, 200 },
    AccessoryEnergyUse = { 0.1, 10.0 },
    GeneratorFuelFactor = { 0.1, 10.0 },
    FridgeOffCarHours = { 1, 720 },
    V2LCutoff = { 15, 80 },
    ZombieWakeRadius = { 1, 50 },
    DashSize = { 1, 2 },
}

-- Options whose sandbox-options.txt minimum stays 0 one more y version (DESIGN 10 "clamping", result 3 fallback;
-- user 12-07 "b"): an old save's 0 must reach Lua - the engine replaces a value below the txt minimum with the
-- default when it loads a save (#429 live probe A) - and is clamped here to the RANGES minimum. Raise the txt
-- minimum to RANGES and drop the name from this list in the next y version.
Config.TXT_ZERO_MIN = {
    Regen = true, RexNoiseHybrid = true, RexNoiseFuel = true, AccessoryEnergyUse = true,
    GeneratorFuelFactor = true, FridgeOffCarHours = true, ZombieWakeRadius = true,
}

-- Old saves: before revision 66 the fridge's 0 meant "no limit"; it reads as the maximum.
Config.FRIDGE_OLD_ZERO = 720

-- Old charge options, kept one version (DESIGN 10 "old options"): new speed -> old option, old default, base.
-- Speed of an old value = base / old value; get(old name) returns base / effective speed.
Config.OLD_CHARGE = {
    FastChargeSpeed = { old = "FastChargeTime", base = 2.0 },
    SlowChargeSpeed = { old = "SlowChargeHours", base = 7.0 },
}
local OLD_NAME = {}
for speed, o in pairs(Config.OLD_CHARGE) do OLD_NAME[o.old] = speed end

Config.overrides = nil -- tests: table of option -> value

-- overrides -> SandboxVars.NEVLib -> DEFAULTS, no clamping.
function Config.raw(name)
    if Config.overrides and Config.overrides[name] ~= nil then
        return Config.overrides[name]
    end
    local page = SandboxVars and SandboxVars.NEVLib
    if page and page[name] ~= nil then return page[name] end
    return Config.DEFAULTS[name]
end

local function clamp(name, v)
    local r = Config.RANGES[name]
    if not r or type(v) ~= "number" then return v end
    if v < r[1] then return r[1] end
    if v > r[2] then return r[2] end
    return v
end

-- Effective charge speed: the new option unless it is 1; else the old value's base / value (its default gives 1).
local function chargeSpeed(name)
    local v = clamp(name, Config.raw(name))
    if v ~= 1 then return v end
    local o = Config.OLD_CHARGE[name]
    local old = clamp(o.old, Config.raw(o.old))
    if type(old) ~= "number" then return v end
    return clamp(name, o.base / old)
end

function Config.get(name)
    if Config.OLD_CHARGE[name] then return chargeSpeed(name) end
    local speed = OLD_NAME[name]
    if speed then return Config.OLD_CHARGE[speed].base / chargeSpeed(speed) end
    local v = Config.raw(name)
    if name == "FridgeOffCarHours" and v == 0 then return Config.FRIDGE_OLD_ZERO end
    return clamp(name, v)
end

-- Vanilla sandbox option (top-level SandboxVars.X) with a default.
function Config.vanilla(name, default)
    if SandboxVars and SandboxVars[name] ~= nil then return SandboxVars[name] end
    return default
end

return Config

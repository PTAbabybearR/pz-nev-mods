-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: where NEVs spawn, by the car's price class (docs/design/spawns-loot.md section 1).
-- Each NEV is a SHARE of the cars a zone table spawns: the weight is worked out from the table's final total, so
-- other vehicle mods (KI5 adds 1-5 per car to the same tables) cannot dilute it away; crowding out vanilla's and
-- other mods' cars is accepted, the number of our cars is what counts. A car spawns only in the zones it declares
-- in `spawn`:
--   parkingstall, trailerpark, bad, sport, junkyard = its share of that table (the traffic jams take the
--     parkingstall share: the same everyday cars);
--   medium, good = its weight in the zone's POOL: all installed NEVs together hold POOL of the table, split by
--     weight, so a new car does not raise the total.
-- x the sandbox SpawnRate, the NEVs of one table capped at CAP together (scaled down evenly).
-- The tables are written when the world is set up and again once the save's sandbox values are loaded
-- (OnLoadMapZones): OnInitWorld fires before vanilla loads them (IsoWorld.init), so a continued save would see the
-- default 1 there.
require "NEVLib/Util"
require "NEVLib/Config"
require "NEVLib/Registry"

local Util, Config, Registry = NEVLib.Util, NEVLib.Config, NEVLib.Registry
local Spawns = {}
NEVLib.Spawns = Spawns

-- vanilla's ordinary-car tables (shared/VehicleZoneDefinition.lua, B42): parking stalls (unnamed zones), trailer
-- parks, poor / middle / rich areas, sports cars, junkyards, the road traffic jams (one table shared by the four
-- directions; random jams use them too). Themed lots (police, Spiffo ...) spawn parking stall cars most of the
-- time (chanceToSpawnNormal); story-only tables (trades, evacuee ...) are not map zones.
Spawns.ZONES = { "parkingstall", "trailerpark", "bad", "medium", "good", "sport", "junkyard",
                 "trafficjamw", "trafficjame", "trafficjamn", "trafficjams" }
-- the zones a car declares a share of; the traffic jams follow parkingstall
Spawns.SHARE_ZONES = { parkingstall = true, trailerpark = true, bad = true, sport = true, junkyard = true }
Spawns.JAM_ZONES = { trafficjamw = true, trafficjame = true, trafficjamn = true, trafficjams = true }
-- all NEVs together in these zones at SpawnRate 1, split by the cars' weights
Spawns.POOL = { medium = 0.40, good = 0.50 }
-- all NEVs of one table together, after SpawnRate: the rich areas hold 50 % at 1, so a lower cap would make a
-- larger SpawnRate do nothing there
Spawns.CAP = 0.95

-- Problems of a model's `spawn` declaration, for Registry.validate.
function Spawns.validate(spawn)
    local problems = {}
    if spawn == nil or spawn == false then return problems end
    if type(spawn) ~= "table" then return { "spawn must be a table" } end
    for zone, v in pairs(spawn) do
        if Spawns.SHARE_ZONES[zone] then
            if type(v) ~= "number" or v < 0 or v > Spawns.CAP then
                problems[#problems + 1] = "spawn share " .. tostring(zone) .. "=" .. tostring(v)
            end
        elseif Spawns.POOL[zone] then
            if type(v) ~= "number" or v < 0 then
                problems[#problems + 1] = "spawn weight " .. tostring(zone) .. "=" .. tostring(v)
            end
        else
            problems[#problems + 1] = "spawn zone " .. tostring(zone)
        end
    end
    return problems
end

-- The number a model declares for a zone (a share or a pool weight; a traffic jam reads parkingstall), 0 if none.
local function declared(model, zone)
    local spawn = model and model.spawn
    if type(spawn) ~= "table" then return 0 end
    local v = spawn[Spawns.JAM_ZONES[zone] and "parkingstall" or zone]
    return (type(v) == "number" and v > 0) and v or 0
end

-- { [zone] = { [script] = share of that table } } of every registered model at `mult`, CAP applied.
function Spawns.targets(mult)
    mult = math.max(0, tonumber(mult) or 1)
    local out = {}
    local models = Registry.all()
    for _, zone in ipairs(Spawns.ZONES) do
        local want, total = {}, 0
        local pool = Spawns.POOL[zone]
        if pool then
            local wsum = 0
            for _, m in pairs(models) do wsum = wsum + declared(m, zone) end
            local zoneTotal = math.min(pool * mult, Spawns.CAP)
            for _, m in pairs(models) do
                want[m.scriptName] = wsum > 0 and zoneTotal * declared(m, zone) / wsum or 0
            end
        else
            for _, m in pairs(models) do
                want[m.scriptName] = declared(m, zone) * mult
                total = total + want[m.scriptName]
            end
            if total > Spawns.CAP then
                for n, s in pairs(want) do want[n] = s * Spawns.CAP / total end
            end
        end
        out[zone] = want
    end
    return out
end

-- { [burnt script] = share of vanilla's normalburnt table }: each car's wreck holds the car's parking stall share,
-- the wrecks together capped at CAP.
function Spawns.burntTargets(mult)
    mult = math.max(0, tonumber(mult) or 1)
    local want, total = {}, 0
    for _, m in pairs(Registry.all()) do
        if type(m.burnt) == "string" then
            local s = declared(m, "parkingstall") * mult
            want[m.burnt] = (want[m.burnt] or 0) + s
            total = total + s
        end
    end
    if total > Spawns.CAP then
        for b, s in pairs(want) do want[b] = s * Spawns.CAP / total end
    end
    return want
end

-- Write `want` ({ [name] = share }) into vanilla table `t`, the weights worked out from the table's entries that
-- are not ours (`ours`: every name we may have written before, also those now at 0). Returns { [name] = weight }.
local function write(t, want, ours)
    local others, nevShare = 0, 0
    for name, def in pairs(t) do
        if not ours[name] and type(def) == "table" and type(def.spawnChance) == "number" then
            others = others + def.spawnChance
        end
    end
    for _, s in pairs(want) do nevShare = nevShare + s end
    local result = {}
    for name in pairs(ours) do
        local share = want[name] or 0
        if share > 0 and others > 0 then
            -- weight w gives w / (others + all NEV weights) = share
            local w = others * share / (1 - nevShare)
            t[name] = { index = -1, spawnChance = w }
            result[name] = w
        else
            t[name] = nil
        end
    end
    return result
end

-- Write every registered NEV into the zone tables of `vzd` (VehicleZoneDistribution) at `mult`.
-- Returns { [zone] = { [script] = weight } } for the log and the tests.
function Spawns.apply(mult, vzd)
    vzd = vzd or VehicleZoneDistribution
    local result = {}
    if not vzd then return result end
    local nev, burnt = {}, {}
    for _, m in pairs(Registry.all()) do
        nev[m.scriptName] = true
        if type(m.burnt) == "string" then burnt[m.burnt] = true end
    end
    local bt = vzd.normalburnt and vzd.normalburnt.vehicles
    if bt then write(bt, Spawns.burntTargets(mult), burnt) end
    local targets = Spawns.targets(mult)
    local done = {}                           -- the traffic jam tables are one table
    for _, zone in ipairs(Spawns.ZONES) do
        local t = vzd[zone] and vzd[zone].vehicles
        if t and not done[t] then
            done[t] = true
            result[zone] = write(t, targets[zone], nev)
        elseif not t then
            Util.log("SPAWN", { event = "missingZone", zone = zone })
        end
    end
    return result
end

local function applyFromSandbox(when)
    local mult = Config.get("SpawnRate")
    local r = Spawns.apply(mult)
    local fields = { when = when, mult = mult }
    for _, zone in ipairs({ "parkingstall", "good", "medium" }) do
        for n, w in pairs(r[zone] or {}) do fields[zone .. ":" .. n] = string.format("%.2f", w) end
    end
    Util.log("SPAWN", fields)
end

-- the first: a new game (the sandbox screen has set the values); the second: every load, after vanilla has read
-- the save's sandbox values and before any chunk spawns cars
Events.OnInitWorld.Add(Util.guard("spawnsInitWorld", function() applyFromSandbox("initWorld") end))
Events.OnLoadMapZones.Add(Util.guard("spawnsMapZones", function() applyFromSandbox("mapZones") end))

return Spawns

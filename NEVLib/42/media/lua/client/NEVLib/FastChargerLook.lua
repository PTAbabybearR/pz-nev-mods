-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: the DC fast charger's three looks (#316; user 11-15 12:1x "通电断电样子最好分开做，要能明显区分出来正在充电",
-- coordinator 11-15: off / powered and idle / charging). Tiles nev_dcfast_01_<state + facing>: 0-3 idle, 4-7 off,
-- 8-11 charging, each S / E / N / W (FastChargers.FACE_TILE). What the server places and books is always the idle
-- tile (FastChargers.spriteFor); each side only shows its own look with setSprite(IsoSprite), which changes the tile
-- drawn and sends nothing. A dedicated server never loads this file, so its objects (and its saves) keep the idle
-- tile. In single player client and server share the object: IsoObject.save writes the shown sprite's id first
-- (IsoObject.save :1415 in 42.22, the spriteName field only after it) and load takes the sprite back by that id, so a
-- charger saved there comes back with the look it had - harmless: all twelve tiles have the same properties, finding
-- a charger, the ledger and the sledgehammer go by the tile prefix, and the next refresh shows the right look. Charging = a loaded NEV holds a fast charge from that square (the same
-- test as Charging.fastChargerBusy; the car's state reaches every client with its modData); powered =
-- Charging.squarePowered (the same rule a start asks); otherwise off. Every EVERY_MS of real time, the chargers of
-- the stations within RANGE of the local player.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Charging"
require "NEVLib/FastChargerSites"
require "NEVLib/Schedule"

local Registry, State, Charging, Schedule = NEVLib.Registry, NEVLib.State, NEVLib.Charging, NEVLib.Schedule
local Look = {}
NEVLib.FastChargerLook = Look

Look.IDLE, Look.OFF, Look.CHARGING = 0, 4, 8
Look.EVERY_MS = 1000
Look.RANGE = 60          -- a station whose centre is this near the player (its chargers lie up to 42 from it since the #316 v4
                         -- table, st40's row west of the lot: a player within 18 of a charger always refreshes it)

local function key(x, y, z) return x .. "," .. y .. "," .. z end

-- The facing (0-3) of a fast charger object, whatever look it shows now; + Charging.HALF_TILE for one drawn half a
-- square west (16-27, design 21.3), which keeps that whatever look it shows.
function Look.face(obj)
    local sp = obj and obj:getSprite()
    local name = sp and sp:getName()
    local n = name and tonumber(string.sub(name, #Charging.FAST_CHARGER_TILESET + 1))
    if not n then return 0 end
    return (n % 4) + (n >= Charging.HALF_TILE and Charging.HALF_TILE or 0)   -- kahlua-mod-ok (a tile number, never negative)
end

-- "x,y,z" -> true for every source square a loaded NEV fast charges from (a Java Set: iterator(), DESIGN 13.5-2).
function Look.chargingSquares()
    local out = {}
    local cell = getCell()
    if not cell then return out end
    local it = cell:getVehicles():iterator()
    while it:hasNext() do
        local v = it:next()
        if Registry.isNEV(v) then
            local c = State.get(v).charge
            if c and c.kind == "fast" then out[key(c.x, c.y, c.z)] = true end
        end
    end
    return out
end

-- The look (IDLE / OFF / CHARGING) of the charger on `sq`.
function Look.stateOf(sq, charging)
    if charging[key(sq:getX(), sq:getY(), sq:getZ())] then return Look.CHARGING end
    return Charging.squarePowered(sq) and Look.IDLE or Look.OFF
end

-- Show the look on that charger -> the tile name it shows now.
function Look.apply(obj, sq, charging)
    local want = Charging.FAST_CHARGER_TILESET .. (Look.stateOf(sq, charging) + Look.face(obj))
    if obj:getSprite():getName() ~= want then
        local spr = getSprite(want)
        if spr then obj:setSprite(spr) end
    end
    return obj:getSprite():getName()
end

-- Station centres, worked out once.
local centres
local function stationCentres()
    if centres then return centres end
    centres = {}
    for _, st in pairs(NEVLib.FastChargerSites.stations) do
        local sx, sy = 0, 0
        for _, p in ipairs(st.pumps) do sx, sy = sx + p[1], sy + p[2] end
        centres[#centres + 1] = { x = sx / #st.pumps, y = sy / #st.pumps, st = st }
    end
    return centres
end

-- Every charger of the stations within RANGE of (x, y) -> how many were looked at.
-- The cell's cars are walked (chargingSquares: a Java call or two a car) only once a charger is found, and once per
-- refresh: away from every station - most of the map - a refresh is the centres' box test and nothing else. #393's
-- F group (11-17, its lot 400 squares from the nearest station) measured the walk alone at 45-187 us/s, rising with
-- the cars around (10 / 30 / 60 of ours plus as many vanilla ones).
-- F11 11-20: even "away from every station" cost 27 us a refresh (the box test of every centre, Kahlua). A refresh that found
-- no centre within RANGE keeps where it stood and how far the nearest centre was beyond the box: the player has to move that
-- far (the largest of |dx|, |dy|, the box's own metric) before a centre can be within RANGE, so until then the answer is
-- the same 0 without looking. Near a station, or with the squares not loaded, nothing is kept: as before.
local quietX, quietY, quietBy, quietRange
function Look.quiet() return quietBy end   -- tests: how far the player may move before the next real look, nil when none is kept
function Look.refresh(x, y)
    if quietBy and quietRange == Look.RANGE and math.max(math.abs(x - quietX), math.abs(y - quietY)) < quietBy then
        return 0
    end
    local cell = getCell()
    if not cell then return 0 end
    local charging = nil
    local n = 0
    local nearest = math.huge
    for _, c in ipairs(stationCentres()) do
        local d = math.max(math.abs(c.x - x), math.abs(c.y - y))
        if d < nearest then nearest = d end
        if d <= Look.RANGE then
            for _, s in ipairs(c.st.sites) do
                local sq = cell:getGridSquare(s[1], s[2], s[3])
                local obj = sq and Charging.fastChargerOn(sq)
                if obj then
                    charging = charging or Look.chargingSquares()
                    Look.apply(obj, sq, charging)
                    n = n + 1
                end
            end
        end
    end
    if nearest > Look.RANGE then
        quietX, quietY, quietBy, quietRange = x, y, nearest - Look.RANGE, Look.RANGE
    else
        quietBy = nil
    end
    return n
end

local function task()
    local player = getPlayer()
    if player then Look.refresh(player:getX(), player:getY()) end
end

Schedule.every("fastChargerLook", Look.EVERY_MS, task)

return Look

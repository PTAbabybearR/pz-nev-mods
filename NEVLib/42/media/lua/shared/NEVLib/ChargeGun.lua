-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: the charging gun on the car and the cable to the charger (#402, docs/design/energy/charge-gun-design.md).
-- Pure helpers, no events: where the cable ends on the car and on the charger, the sagging line between them, the
-- home charger's "charging" tile names. The client module ChargeLook uses them every second and every frame; the
-- server's load callback (Server.lua) and the pick-up wrapper (WallCharger.lua) use the tile names.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Charging"
require "NEVLib/ChargeGunPoints"

local Charging, Points = NEVLib.Charging, NEVLib.ChargeGunPoints
local ChargeGun = {}
NEVLib.ChargeGun = ChargeGun

ChargeGun.PART = "NEVChargeGun"                     -- the car part with the two gun models (vehicle scripts)
ChargeGun.MODEL = { fast = "Fast", slow = "Slow" }   -- charge.kind -> its model id in that part
ChargeGun.FLOOR_H = 2.44949                          -- tile units per floor (design 5.1 step 3)
ChargeGun.FACINGS = { "S", "E", "N", "W" }           -- tile order 0-3 (art/items/gen_tiles.py)
ChargeGun.SEGS = 12                                  -- design 6: the prototype's line, as the user saw it
ChargeGun.SAG = 0.30                                 -- floors of sag at the middle of a line 3 tiles or longer
ChargeGun.SAG_LEN = 3
ChargeGun.GROUND = 0.005                             -- floors above the charger's floor the line never goes below
ChargeGun.RGB = { 0.10, 0.10, 0.11 }                 -- black, times the light (no minimum: user 11-16 "做，用黑线")
ChargeGun.THICK = 2

local OFFSET = Charging.CHARGER_CHARGING_OFFSET     -- slow "charging" tile = standby + 8 (design 7.1)

-- the tile number after `prefix` in a sprite name, or nil
local function tileNo(name, prefix)
    if type(name) ~= "string" or string.sub(name, 1, #prefix) ~= prefix then return nil end
    return tonumber(string.sub(name, #prefix + 1))
end

-- Home charger "charging" look: the standby tile 0-7 -> its charging tile 8-15; anything else -> nil.
function ChargeGun.chargingName(name)
    local n = tileNo(name, Charging.CHARGER_TILESET)
    if n and n >= 0 and n < OFFSET then return Charging.CHARGER_TILESET .. (n + OFFSET) end
    return nil
end

-- A home charger's charging tile 8-15 -> its standby tile 0-7; anything else unchanged.
function ChargeGun.standbyName(name)
    local n = tileNo(name, Charging.CHARGER_TILESET)
    if n and n >= OFFSET and n < 2 * OFFSET then return Charging.CHARGER_TILESET .. (n - OFFSET) end
    return name
end

-- True for a home charger charging tile (8-15).
function ChargeGun.isChargingName(name)
    return ChargeGun.standbyName(name) ~= name
end

-- The eight charging tile names (the load callback, design 7.4).
ChargeGun.CHARGING_NAMES = {}
for n = 0, OFFSET - 1 do
    ChargeGun.CHARGING_NAMES[#ChargeGun.CHARGING_NAMES + 1] = Charging.CHARGER_TILESET .. (n + OFFSET)
end

-- Load callback (Server.lua, server and single player; design 7.4): a single player save holds the tile the object
-- showed, so a charger saved while it looked "charging" loads with that tile; back to standby (a car still charging
-- from it gets the charging look again at the next scan). Only the look changes: the two tiles have the same
-- properties but the CustomName (gen_tiles.py charging_props), so the square needs nothing worked out again.
function ChargeGun.onLoadCharging(obj)
    local spr = obj and obj:getSprite()
    local name = spr and spr:getName()
    local standby = ChargeGun.standbyName(name)
    if not name or standby == name then return end
    local tile = getSprite(standby)
    if tile then obj:setSprite(tile) end
end

-- The charger's kind and facing from its tile name, whatever look it shows (design 5.2): fast = nev_dcfast_01_<n>,
-- facing n % 4; home charger nev_charger_01_<n>: n % 8 in 0-3 pole, 4-7 wall, facing n % 4. -> "fast" / "pole" /
-- "wall", "S" / "E" / "N" / "W"; nil for any other name.
function ChargeGun.stubOf(name)
    local n = tileNo(name, Charging.FAST_CHARGER_TILESET)
    if n then return "fast", ChargeGun.FACINGS[n % 4 + 1] end      -- kahlua-mod-ok (a tile number, never negative)
    n = tileNo(name, Charging.CHARGER_TILESET)
    if not n then return nil end
    local m = n % 8                                                   -- kahlua-mod-ok (a tile number, never negative)
    return (m < 4) and "pole" or "wall", ChargeGun.FACINGS[m % 4 + 1] -- kahlua-mod-ok (same)
end

-- The charger's cable end in the world for the charger tile `name` on square (x, y, z) -> wx, wy, wz, or nil.
function ChargeGun.stubPoint(name, x, y, z)
    local kind, face = ChargeGun.stubOf(name)
    local p = kind and Points.stubs[kind] and Points.stubs[kind][face]
    if not p then return nil end
    return x + p[1], y + p[2], z + p[3]
end

local function shortName(full)
    if not full then return nil end
    local dot = string.find(full, ".", 1, true)
    return dot and string.sub(full, dot + 1) or full
end

-- The gun's cable end in the car's local frame (engine units: script x, y up, z front), with the script's model
-- offset y added (design 5.1 step 2) -> lx, ly, lz, or nil (no point for that car / kind).
function ChargeGun.localPoint(vehicle, kind)
    local car = Points.cars[shortName(vehicle:getScriptName())]
    local p = car and car[kind]
    if not p then return nil end
    local oy = 0
    local script = vehicle:getScript()
    local model = script and script:getModel()
    local off = model and model:getOffset()
    if off then oy = off:y() end
    return p[1], p[2] + oy, p[3]
end

local tmp0, tmp1
-- The gun's cable end in the world -> x, y, z (z in floors), or nil. getWorldPos turns the local point right but
-- adds its vertical part to the floor number as it is (42.22 BaseVehicle.java:1840-1851), so the vertical part is
-- taken apart and divided by the floor height (design 5.1 step 3).
function ChargeGun.carPoint(vehicle, kind)
    local lx, ly, lz = ChargeGun.localPoint(vehicle, kind)
    if not lx then return nil end
    tmp0 = tmp0 or Vector3f.new()
    tmp1 = tmp1 or Vector3f.new()
    local w0 = vehicle:getWorldPos(0, 0, 0, tmp0)
    local z0 = w0:z()
    local w1 = vehicle:getWorldPos(lx, ly, lz, tmp1)
    return w1:x(), w1:y(), z0 + (w1:z() - z0) / ChargeGun.FLOOR_H
end

-- The sagging line from the charger end (ex, ey, ez) to the car end (px, py, pz): calls emit(x0, y0, z0, x1, y1, z1)
-- for each of SEGS segments -> SEGS. Parabola sag * 4t(1-t), sag = SAG * min(1, length / SAG_LEN); never below
-- `ground` (design 6).
function ChargeGun.polyline(ex, ey, ez, px, py, pz, ground, emit)
    local dx, dy = px - ex, py - ey
    local sag = ChargeGun.SAG * math.min(1, math.sqrt(dx * dx + dy * dy) / ChargeGun.SAG_LEN)
    local n = ChargeGun.SEGS
    local x0, y0, z0 = ex, ey, ez
    for i = 1, n do
        local t = i / n
        local x1, y1 = ex + dx * t, ey + dy * t
        local z1 = ez + (pz - ez) * t - sag * 4 * t * (1 - t)
        if z1 < ground then z1 = ground end
        emit(x0, y0, z0, x1, y1, z1)
        x0, y0, z0 = x1, y1, z1
    end
    return n
end

-- The light of a square for player index `pi`, 0..1; 0 for a square that is not there (design 6: no minimum).
function ChargeGun.light(sq, pi)
    if not sq then return 0 end
    local l = sq:getLightLevel(pi) or 0
    if l < 0 then return 0 end
    if l > 1 then return 1 end
    return l
end

-- The line's colour for light `l` -> r, g, b.
function ChargeGun.colour(l)
    local c = ChargeGun.RGB
    return c[1] * l, c[2] * l, c[3] * l
end

return ChargeGun

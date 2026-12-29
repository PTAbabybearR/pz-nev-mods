-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: the charging gun on the car and the cable to the charger.
-- Pure helpers, no events: where the cable ends on the car and on the charger, the sagging line between them, the
-- home charger's "charging" tile names. The client module ChargeLook uses them every second and every frame; the
-- server's load callback (Server.lua) and the pick-up wrapper (WallCharger.lua) use the tile names.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Charging"
require "NEVLib/ChargeGunPoints"
require "NEVLib/HideWhenOpen"

local Charging, Points = NEVLib.Charging, NEVLib.ChargeGunPoints
local ChargeGun = {}
NEVLib.ChargeGun = ChargeGun

ChargeGun.PART = "NEVChargeGun"                     -- the car part with the two gun models (vehicle scripts)
ChargeGun.MODEL = { fast = "Fast", slow = "Slow" }   -- charge.kind -> its model id in that part
-- 有盖板的车在同一个零件里再放两个模型：合上的和打开的。两个都有才算有盖板。
ChargeGun.LID_CLOSED, ChargeGun.LID_OPEN = "Closed", "Open"
ChargeGun.FLOOR_H = 2.44949                          -- tile units per floor
ChargeGun.FACINGS = { "S", "E", "N", "W" }           -- tile order 0-3
ChargeGun.SEGS = 12                                  -- the line's shape
ChargeGun.SAG = 0.30                                 -- floors of sag at the middle of a line 3 tiles or longer
ChargeGun.SAG_LEN = 3
ChargeGun.GROUND = 0.005                             -- floors above the charger's floor the line never goes below
ChargeGun.RGB = { 0.10, 0.10, 0.11 }                 -- black, times the light (no minimum)
ChargeGun.THICK = 2

local OFFSET = Charging.CHARGER_CHARGING_OFFSET     -- slow "charging" tile = standby + 8

-- 盖板跟着充电枪开合：没在充电显示合上的，快充慢充显示打开的。没有盖板的车什么都不做，返回 false。
function ChargeGun.showLid(vehicle, kind)
    local part = vehicle:getPartById(ChargeGun.PART)
    local script = part and part:getScriptPart()
    if not script or not script:getModelById(ChargeGun.LID_CLOSED) or not script:getModelById(ChargeGun.LID_OPEN) then
        return false
    end
    local open = kind ~= nil and ChargeGun.MODEL[kind] ~= nil
    local H = NEVLib.HideWhenOpen
    -- 盖板和枪都只有客户端知道，会被清单一起收掉：盖板没被动过，枪也就还在
    if H.keepModel(vehicle, part, open and ChargeGun.LID_OPEN or ChargeGun.LID_CLOSED) then
        H.setModel(vehicle, part, open and ChargeGun.LID_CLOSED or ChargeGun.LID_OPEN, false)
        if open then H.setModel(vehicle, part, ChargeGun.MODEL[kind], true) end
    end
    return true
end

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

-- True for a home charger charging tile.
function ChargeGun.isChargingName(name)
    return ChargeGun.standbyName(name) ~= name
end

-- The eight charging tile names (the load callback).
ChargeGun.CHARGING_NAMES = {}
for n = 0, OFFSET - 1 do
    ChargeGun.CHARGING_NAMES[#ChargeGun.CHARGING_NAMES + 1] = Charging.CHARGER_TILESET .. (n + OFFSET)
end

-- Load callback (Server.lua, server and single player): a single player save holds the tile the object
-- showed, so a charger saved while it looked "charging" loads with that tile; back to standby (a car still charging
-- from it gets the charging look again at the next scan). Only the look changes: the two tiles have the same
-- properties but the CustomName, so the square needs nothing worked out again.
function ChargeGun.onLoadCharging(obj)
    local spr = obj and obj:getSprite()
    local name = spr and spr:getName()
    local standby = ChargeGun.standbyName(name)
    if not name or standby == name then return end
    local tile = getSprite(standby)
    if tile then obj:setSprite(tile) end
end

-- The charger's kind and facing from its tile name, whatever look it shows: fast = nev_dcfast_01_<n>,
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
-- offset y added -> lx, ly, lz, or nil (no point for that car / kind).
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
-- taken apart and divided by the floor height.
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
-- `ground`.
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

-- polyline drawn by a cut: segment i whole when cut[i] is nil, not at all when false, its part
-- u0..u1 when { u0, u1 } -> segments drawn. One call of draw per drawn segment and none for the rest: what polyline +
-- emitCut give, without the wrapper and emitCut per segment (0.03 ms a frame on 8 lines). The
-- points and the arithmetic are polyline's and emitCut's, line for line;
-- `cut` must be a table (a line with no cut goes through polyline, ChargeLook.drawOne).
function ChargeGun.polylineCut(ex, ey, ez, px, py, pz, ground, cut, draw)
    local dx, dy = px - ex, py - ey
    local sag = ChargeGun.SAG * math.min(1, math.sqrt(dx * dx + dy * dy) / ChargeGun.SAG_LEN)
    local n = ChargeGun.SEGS
    local x0, y0, z0 = ex, ey, ez
    local drawn = 0
    for i = 1, n do
        local t = i / n
        local x1, y1 = ex + dx * t, ey + dy * t
        local z1 = ez + (pz - ez) * t - sag * 4 * t * (1 - t)
        if z1 < ground then z1 = ground end
        local c = cut[i]
        if c == nil then
            draw(x0, y0, z0, x1, y1, z1)
            drawn = drawn + 1
        elseif c then
            local u0, u1 = c[1], c[2]
            draw(x0 + (x1 - x0) * u0, y0 + (y1 - y0) * u0, z0 + (z1 - z0) * u0,
                 x0 + (x1 - x0) * u1, y0 + (y1 - y0) * u1, z0 + (z1 - z0) * u1)
            drawn = drawn + 1
        end
        x0, y0, z0 = x1, y1, z1
    end
    return drawn
end

-- The part of the line the car's own body hides is not drawn; walls and other cars still are not looked at, on
-- purpose. The camera looks along one fixed direction: a point and the point
-- (1, 1) tiles east-south and 1/3 floor up of it land on the same screen spot (42.22 IsoUtils.XToScreen / YToScreen:
-- 64 (x - y), 32 (x + y) - 192 z), and the larger x + y is drawn later, nearer the eye. So a point of the line is
-- behind the car when the ray from it toward (1, 1, 1/3 floor) goes through the body. The body is the boxes of
-- ChargeGunPoints.bodies (generated from the body mesh), in the car's local frame like the gun's end.
ChargeGun.EYE = { 1, 1, 1 / 3 }                      -- toward the camera: tiles x, y and floors
ChargeGun.TAU = 0.05                                 -- engine units of body the ray must cross to hide a point
ChargeGun.CUT_STEPS = 8                              -- halvings to find where a half-hidden segment goes behind

local bodies = {}                                    -- script short name -> { bound = box, boxes } (or false)
-- The body boxes of this car with their bound -> body, or nil (no boxes for that car: nothing is cut).
function ChargeGun.bodyOf(vehicle)
    local name = shortName(vehicle:getScriptName())
    local b = name and bodies[name]
    if b ~= nil then return b or nil end
    local boxes = name and Points.bodies and Points.bodies[name]
    if not boxes or #boxes == 0 then
        if name then bodies[name] = false end
        return nil
    end
    local u = { boxes[1][1], boxes[1][2], boxes[1][3], boxes[1][4], boxes[1][5], boxes[1][6] }
    for _, x in ipairs(boxes) do
        for k = 1, 5, 2 do
            if x[k] < u[k] then u[k] = x[k] end
            if x[k + 1] > u[k + 1] then u[k + 1] = x[k + 1] end
        end
    end
    b = { bound = u, boxes = boxes }
    bodies[name] = b
    return b
end

local fv = {}
-- The car's frame now: origin, the inverse of its turn (getWorldPos's, vertical in engine units), the model offset y
-- and the camera ray in the local frame -> fr, or nil (a frame that cannot be inverted).
function ChargeGun.frameOf(vehicle)
    for i = 1, 4 do fv[i] = fv[i] or Vector3f.new() end
    local o = vehicle:getWorldPos(0, 0, 0, fv[1])
    local ox, oy, oz = o:x(), o:y(), o:z()
    local c = {}
    for i = 1, 3 do
        local w = vehicle:getWorldPos(i == 1 and 1 or 0, i == 2 and 1 or 0, i == 3 and 1 or 0, fv[i + 1])
        c[i] = { w:x() - ox, w:y() - oy, w:z() - oz }   -- column i: where local axis i goes (vertical as it is)
    end
    local a, b, cc = c[1], c[2], c[3]
    -- rows of the inverse = cross products of the columns / determinant
    local det = a[1] * (b[2] * cc[3] - b[3] * cc[2]) - b[1] * (a[2] * cc[3] - a[3] * cc[2])
        + cc[1] * (a[2] * b[3] - a[3] * b[2])
    if math.abs(det) < 1e-9 then return nil end
    local inv = {
        (b[2] * cc[3] - b[3] * cc[2]) / det, (b[3] * cc[1] - b[1] * cc[3]) / det, (b[1] * cc[2] - b[2] * cc[1]) / det,
        (cc[2] * a[3] - cc[3] * a[2]) / det, (cc[3] * a[1] - cc[1] * a[3]) / det, (cc[1] * a[2] - cc[2] * a[1]) / det,
        (a[2] * b[3] - a[3] * b[2]) / det, (a[3] * b[1] - a[1] * b[3]) / det, (a[1] * b[2] - a[2] * b[1]) / det }
    local offY = 0
    local script = vehicle:getScript()
    local model = script and script:getModel()
    local off = model and model:getOffset()
    if off then offY = off:y() end
    local e = ChargeGun.EYE
    local ex, ey, ez = e[1], e[2], e[3] * ChargeGun.FLOOR_H
    local dx = inv[1] * ex + inv[2] * ey + inv[3] * ez
    local dy = inv[4] * ex + inv[5] * ey + inv[6] * ez
    local dz = inv[7] * ex + inv[8] * ey + inv[9] * ez
    return { ox = ox, oy = oy, oz = oz, inv = inv, offY = offY, dx = dx, dy = dy, dz = dz,
             dlen = math.sqrt(dx * dx + dy * dy + dz * dz),
             rec = true, rx = dx ~= 0 and 1 / dx or nil, ry = dy ~= 0 and 1 / dy or nil, rz = dz ~= 0 and 1 / dz or nil }
end

-- A world point (tiles, floors) -> the car's local frame, the model offset taken off (the boxes are without it,
-- like ChargeGunPoints.cars) -> lx, ly, lz.
function ChargeGun.toLocal(fr, x, y, z)
    local a, b, c = x - fr.ox, y - fr.oy, (z - fr.oz) * ChargeGun.FLOOR_H
    local m = fr.inv
    return m[1] * a + m[2] * b + m[3] * c, m[4] * a + m[5] * b + m[6] * c - fr.offY, m[7] * a + m[8] * b + m[9] * c
end

-- How far (in ray steps, s >= 0) the ray p + s d runs inside the box { x0, x1, y0, y1, z0, z1 } -> 0 when it misses.
local function through(bx, px, py, pz, dx, dy, dz)
    local t0, t1 = 0, math.huge
    if dx == 0 then
        if px < bx[1] or px > bx[2] then return 0 end
    else
        local a, b = (bx[1] - px) / dx, (bx[2] - px) / dx
        if a > b then a, b = b, a end
        if a > t0 then t0 = a end
        if b < t1 then t1 = b end
        if t0 >= t1 then return 0 end
    end
    if dy == 0 then
        if py < bx[3] or py > bx[4] then return 0 end
    else
        local a, b = (bx[3] - py) / dy, (bx[4] - py) / dy
        if a > b then a, b = b, a end
        if a > t0 then t0 = a end
        if b < t1 then t1 = b end
        if t0 >= t1 then return 0 end
    end
    if dz == 0 then
        if pz < bx[5] or pz > bx[6] then return 0 end
    else
        local a, b = (bx[5] - pz) / dz, (bx[6] - pz) / dz
        if a > b then a, b = b, a end
        if a > t0 then t0 = a end
        if b < t1 then t1 = b end
        if t0 >= t1 then return 0 end
    end
    return t1 - t0
end
ChargeGun.through = through

-- Is the world point (x, y, z) behind the body: does the ray from it toward the camera cross more than TAU of it?
-- (The boxes do not overlap - one slab of height each - so the lengths add up.) A point just inside the body's skin
-- on the camera's side (the CT's gun end, 12 mm in) crosses less than TAU and stays drawn.
function ChargeGun.hidden(body, fr, x, y, z)
    local px, py, pz = ChargeGun.toLocal(fr, x, y, z)
    return ChargeGun.hiddenLocal(body, fr, px, py, pz)
end

-- The same for a point already in the car's local frame (cutOf turns each point once and halves in the local frame:
-- the turn is affine, so a point between two turned points is the turned point between them). The slab test is
-- `through` written out over the boxes with the ray's reciprocals (fr.rx, ry, rz; nil = that part of the ray is 0):
-- as function calls they would be nearly all of the cut's cost, about 3 ms a scan on a car with many boxes. A frame
-- not made by frameOf (no fr.rec) gets its reciprocals here, once.
local huge = math.huge
function ChargeGun.hiddenLocal(body, fr, px, py, pz)
    return ChargeGun.depthLocal(body, fr, px, py, pz, true) > ChargeGun.TAU / fr.dlen
end

-- A ray with a 0 part (only a frame made by hand: a car's turn never makes one exact): the slab test as `through`,
-- written out over the boxes.
local function depthSlow(body, fr, px, py, pz, early, lim)
    local rx, ry, rz = fr.rx, fr.ry, fr.rz
    local boxes = body.boxes
    local s = 0
    -- y (up) first: the boxes are horizontal slabs and the ray toward the camera rises, so a box below the point
    -- is left on its first test (the order of the three tests does not change their answer)
    for k = 0, #boxes do
        local bx = k == 0 and body.bound or boxes[k]
        local t0, t1 = 0, huge
        local a, b
        if ry then
            a, b = (bx[3] - py) * ry, (bx[4] - py) * ry
            if a > b then a, b = b, a end
            if a > t0 then t0 = a end
            if b < t1 then t1 = b end
        elseif py < bx[3] or py > bx[4] then
            t1 = 0
        end
        if t0 < t1 then
            if rx then
                a, b = (bx[1] - px) * rx, (bx[2] - px) * rx
                if a > b then a, b = b, a end
                if a > t0 then t0 = a end
                if b < t1 then t1 = b end
            elseif px < bx[1] or px > bx[2] then
                t1 = 0
            end
        end
        if t0 < t1 then
            if rz then
                a, b = (bx[5] - pz) * rz, (bx[6] - pz) * rz
                if a > b then a, b = b, a end
                if a > t0 then t0 = a end
                if b < t1 then t1 = b end
            elseif pz < bx[5] or pz > bx[6] then
                t1 = 0
            end
        end
        local d = t0 < t1 and t1 - t0 or 0
        if k == 0 then
            if early and d <= lim then return d end  -- the bound: the ray misses the body or only grazes it
        elseif d > 0 then
            s = s + d
            if early and s > lim then return s end
        end
    end
    return s
end

-- fr.tb: each box's (bound first) six planes in ray steps from the local origin, x, y, z each low then high: a point
-- then takes three products and each box only differences and comparisons (the products and swaps per box would be
-- most of a test). Made once per frame, the first time the frame is asked.
local function planes(body, fr)
    local rx, ry, rz = fr.rx, fr.ry, fr.rz
    local tb, boxes = {}, body.boxes
    for k = 0, #boxes do
        local bx = k == 0 and body.bound or boxes[k]
        local a, b = bx[1] * rx, bx[2] * rx
        if a > b then a, b = b, a end
        local c, d = bx[3] * ry, bx[4] * ry
        if c > d then c, d = d, c end
        local e, f = bx[5] * rz, bx[6] * rz
        if e > f then e, f = f, e end
        local j = 6 * k
        tb[j + 1], tb[j + 2], tb[j + 3], tb[j + 4], tb[j + 5], tb[j + 6] = a, b, c, d, e, f
    end
    fr.tb, fr.tbody = tb, body
    return tb
end

-- How much of the body (in ray steps; times fr.dlen = engine units) the ray from the local point (px, py, pz) toward
-- the camera crosses: the boxes do not overlap and lie inside their bound, so the lengths add up and the sum is never
-- more than the bound's. early: return as soon as the bound or the accumulated length settles the TAU test;
-- without early, return the full depth. Along the ray t = (plane - p) * r for each axis, as in through.
function ChargeGun.depthLocal(body, fr, px, py, pz, early)
    if not fr.rec then
        fr.rx = fr.dx ~= 0 and 1 / fr.dx or nil
        fr.ry = fr.dy ~= 0 and 1 / fr.dy or nil
        fr.rz = fr.dz ~= 0 and 1 / fr.dz or nil
        fr.rec = true
    end
    local lim = ChargeGun.TAU / fr.dlen
    local rx, ry, rz = fr.rx, fr.ry, fr.rz
    if not (rx and ry and rz) then return depthSlow(body, fr, px, py, pz, early, lim) end
    local tb = fr.tbody == body and fr.tb or planes(body, fr)
    local X, Y, Z = px * rx, py * ry, pz * rz
    -- Find the ray's interval inside the bound once, before walking the slabs.
    local enter, out = tb[3] - Y, tb[4] - Y
    if enter < 0 then enter = 0 end
    if enter >= out then return 0 end
    local a = tb[1] - X
    if a > enter then enter = a end
    a = tb[2] - X
    if a < out then out = a end
    if enter >= out then return 0 end
    a = tb[5] - Z
    if a > enter then enter = a end
    a = tb[6] - Z
    if a < out then out = a end
    if enter >= out then return 0 end
    if early and out - enter <= lim then return out - enter end
    local s = 0
    -- The boxes go bottom up: with the ray rising (ry > 0, a car on its wheels), a box the ray
    -- reaches only after leaving the bound ends the loop. The ones above it come later still.
    local rising = ry > 0
    for j = 6, 6 * #body.boxes, 6 do
        local t1 = tb[j + 4] - Y
        -- A slab the ray leaves before entering the bound cannot contribute any length either.
        if t1 > enter then
            local t0 = tb[j + 3] - Y
            if rising and t0 >= out then break end
            if t0 < enter then t0 = enter end
            if t1 > out then t1 = out end
            local a = tb[j + 1] - X
            if a > t0 then t0 = a end
            a = tb[j + 2] - X
            if a < t1 then t1 = a end
            if t0 < t1 then
                a = tb[j + 5] - Z
                if a > t0 then t0 = a end
                a = tb[j + 6] - Z
                if a < t1 then t1 = a end
                if t0 < t1 then
                    s = s + (t1 - t0)
                    -- Each contribution is nonnegative; the hidden test is already decided.
                    if early and s > lim then return s end
                end
            end
        end
    end
    return s
end

local pts, hidT, locT = {}, {}, {}
local np = 0
local function collect(x0, y0, z0, x1, y1, z1)
    pts[np + 1], pts[np + 2], pts[np + 3] = x1, y1, z1
    np = np + 3
end
-- The line from the charger end (ex, ey, ez) to the car's gun end, as polyline draws it, against this car's body ->
-- cut, or nil when the car has no boxes or nothing is hidden. cut[i] for segment i (1..SEGS): false = not drawn;
-- { u0, u1 } = only u0..u1 of it drawn (0 = its charger end, 1 = its car end); no entry = drawn whole. Where a
-- segment goes behind is found by halving it CUT_STEPS times (1/256 of a segment), in the car's local frame.
function ChargeGun.cutOf(vehicle, kind, ex, ey, ez, ground)
    local body = ChargeGun.bodyOf(vehicle)
    if not body then return nil end
    local px, py, pz = ChargeGun.carPoint(vehicle, kind)
    if not px then return nil end
    local fr = ChargeGun.frameOf(vehicle)
    if not fr then return nil end
    pts[1], pts[2], pts[3] = ex, ey, ez
    np = 3                                        -- polyline's points follow (only 1..3n+3 is read below)
    local n = ChargeGun.polyline(ex, ey, ez, px, py, pz, ground, collect)
    local hid, loc = hidT, locT                   -- reused: indices 0..n (and 1..3n+3) all written below
    for i = 0, n do
        local lx, ly, lz = ChargeGun.toLocal(fr, pts[3 * i + 1], pts[3 * i + 2], pts[3 * i + 3])
        loc[3 * i + 1], loc[3 * i + 2], loc[3 * i + 3] = lx, ly, lz
        hid[i] = ChargeGun.hiddenLocal(body, fr, lx, ly, lz)
    end
    local cut
    for i = 1, n do
        local a, b = hid[i - 1], hid[i]
        if a or b then
            cut = cut or {}
            if a and b then
                cut[i] = false
            else
                local j, k = 3 * (i - 1), 3 * i
                local x0, y0, z0 = loc[j + 1], loc[j + 2], loc[j + 3]
                local x1, y1, z1 = loc[k + 1], loc[k + 2], loc[k + 3]
                local lo, hi = 0, 1                       -- lo: same as the charger end of it, hi: as the car end
                for _ = 1, ChargeGun.CUT_STEPS do
                    local m = (lo + hi) / 2
                    if ChargeGun.hiddenLocal(body, fr, x0 + (x1 - x0) * m, y0 + (y1 - y0) * m, z0 + (z1 - z0) * m) == a then
                        lo = m
                    else
                        hi = m
                    end
                end
                local u = (lo + hi) / 2
                cut[i] = a and { u, 1 } or { 0, u }
            end
        end
    end
    return cut
end

-- Segment i of a line with `cut` (see cutOf): calls emit for the part of it drawn -> 1 when something was drawn, 0
-- when nothing.
function ChargeGun.emitCut(cut, i, emit, x0, y0, z0, x1, y1, z1)
    local c = cut and cut[i]
    if c == nil then
        emit(x0, y0, z0, x1, y1, z1)
        return 1
    end
    if c == false then return 0 end
    local u0, u1 = c[1], c[2]
    emit(x0 + (x1 - x0) * u0, y0 + (y1 - y0) * u0, z0 + (z1 - z0) * u0,
         x0 + (x1 - x0) * u1, y0 + (y1 - y0) * u1, z0 + (z1 - z0) * u1)
    return 1
end

-- The light of a square for player index `pi`, 0..1; 0 for a square that is not there (no minimum).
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

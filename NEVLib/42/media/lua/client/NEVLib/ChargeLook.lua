-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: what charging looks like on this side.
-- Every SCAN_MS of real time, every loaded NEV in the cell (not Nearby: a zoomed-out camera sees cars further than
-- 30 tiles, and their guns must go when they stop):
--   - its gun part NEVChargeGun shows the model of charge.kind (Fast / Slow), none while not charging; set only
--     when it changes (setModelVisible changes this side only, VehiclePart.java:514-519);
--   - a home charger it charges from shows its "charging" tile (standby + 8); a charger this side switched and no
--     car charges from any more goes back to standby (a square not loaded waits until it is);
--   - the list of lines to draw, each with the part of it the car's own body hides (ChargeGun.cutOf;
--     worked out here, once a second, so a frame only looks up which segments to draw).
-- Every frame (OnPostRender: the world is drawn, depth test off, so nothing hides the line by itself: walls never do,
-- on purpose; the car's own body hides it by the cut), a sagging black line from the charger's cable end to the
-- gun's, unless no local player can see either end. Like FastChargerLook, nothing is sent: the server and its saves
-- always hold the standby tile, and every client works from the car's charge state, which reaches it with the car's
-- modData. A dedicated server never loads this.
require "NEVLib/Util"
require "NEVLib/HideWhenOpen"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Charging"
require "NEVLib/ChargeGun"
require "NEVLib/Schedule"

local Util, Registry, State, Charging, ChargeGun, Schedule =
    NEVLib.Util, NEVLib.Registry, NEVLib.State, NEVLib.Charging, NEVLib.ChargeGun, NEVLib.Schedule
local Look = {}
NEVLib.ChargeLook = Look

Look.SCAN_MS = 1000
Look.lines = {}                                  -- { v, kind, sq, sx, sy, sz, z, cut } of the last scan
Look.lit = {}                                    -- "x,y,z" -> true: home chargers this side shows charging
Look.shown = setmetatable({}, { __mode = "k" })  -- vehicle -> the kind its gun shows ("none" when hidden)
Look.marker = false                              -- calibration: a cross at each end (red car, green charger)
Look.lastErr = nil                               -- the last drawing error (not logged: it would repeat each frame)
Look.drawing = false                             -- chargeLookDraw is on OnPostRender (only while there are lines)
-- vehicle -> is it an NEV: a car's script never changes (one Java call less a car a scan). The one exception is the vanilla
-- debug menu (ISVehicleMenu.onDebugSetScript), which swaps a car's script: not handled, debug only (like Nearby's cfgMemo).
local isNev = setmetatable({}, { __mode = "k" })

local function key(x, y, z) return x .. "," .. y .. "," .. z end

-- The gun part shows the model of `kind` (nil = none). Only when it changes. -> true when it set something.
function Look.showGun(vehicle, kind)
    local want = (kind and ChargeGun.MODEL[kind]) and kind or "none"
    if Look.shown[vehicle] == want then
        -- 盖板的模型只有客户端知道：服务器发来整车的模型清单时会把它收掉，所以每次扫描都再摆一次（已经在就什么都不做）
        ChargeGun.showLid(vehicle, kind)
        return false
    end
    local part = vehicle:getPartById(ChargeGun.PART)
    if not part then return false end              -- a car without the part (an old car pack): nothing to show
    for k, model in pairs(ChargeGun.MODEL) do
        NEVLib.HideWhenOpen.setModel(vehicle, part, model, k == want)
    end
    ChargeGun.showLid(vehicle, kind)
    Look.shown[vehicle] = want
    return true
end

-- Show the charging tile on the home charger object -> true when it changed it.
local function setTile(obj, name)
    if not name or obj:getSprite():getName() == name then return false end
    local spr = getSprite(name)
    if not spr then return false end
    obj:setSprite(spr)
    return true
end

-- The part of a line the car's body hides (ChargeGun.cutOf) -> cut or nil. An error leaves the line whole and is kept
-- in lastErr: one car's frame must not stop the scan of the others.
function Look.cut(v, kind, sx, sy, sz, ground)
    local ok, cut = pcall(ChargeGun.cutOf, v, kind, sx, sy, sz, ground)
    if ok then return cut end
    Look.lastErr = tostring(cut)
    return nil
end

-- One pass over the cell's cars -> the new line list. `cell` defaults to getCell().
function Look.scan(cell)
    cell = cell or getCell()
    local lines, want = {}, {}
    if not cell then return lines end
    local it = cell:getVehicles():iterator()
    while it:hasNext() do
        local v = it:next()
        local nev = isNev[v]
        if nev == nil then
            nev = Registry.isNEV(v)
            isNev[v] = nev
        end
        if nev then
            local c = State.get(v).charge
            local kind = c and ChargeGun.MODEL[c.kind] and c.kind or nil
            Look.showGun(v, kind)
            if kind then
                local sq = cell:getGridSquare(c.x, c.y, c.z)
                local obj = sq and Charging.findSource(c, sq)
                if obj then
                    local name = obj:getSprite():getName()
                    if kind == "slow" then
                        local k = key(c.x, c.y, c.z)
                        want[k] = true
                        setTile(obj, ChargeGun.chargingName(name))
                        if ChargeGun.isChargingName(obj:getSprite():getName()) then Look.lit[k] = true end
                    end
                    local sx, sy, sz = ChargeGun.stubPoint(obj:getSprite():getName(), c.x, c.y, c.z)
                    if sx then
                        lines[#lines + 1] = { v = v, kind = kind, sq = sq, sx = sx, sy = sy, sz = sz, z = c.z,
                                              cut = Look.cut(v, kind, sx, sy, sz, c.z + ChargeGun.GROUND) }
                    end
                end
            end
        end
    end
    -- back to standby: switched here, not charged from any more
    for k in pairs(Look.lit) do
        if not want[k] then
            local x, y, z = string.match(k, "^(-?%d+),(-?%d+),(-?%d+)$")
            local sq = cell:getGridSquare(tonumber(x), tonumber(y), tonumber(z))
            if sq then
                local obj = Charging.chargerOn(sq)
                if obj then setTile(obj, ChargeGun.standbyName(obj:getSprite():getName())) end
                Look.lit[k] = nil                   -- gone (picked up) or back: either way done
            end
        end
    end
    Look.lines = lines
    Look.setDrawing(#lines > 0)
    return lines
end

local function cross(x, y, z, r, g, b)
    renderIsoLine(x - 0.15, y, z, x + 0.15, y, z, 2, r, g, b, 1)
    renderIsoLine(x, y - 0.15, z, x, y + 0.15, z, 2, r, g, b, 1)
end

local seg = { r = 0, g = 0, b = 0 }
local function draw(x0, y0, z0, x1, y1, z1)
    renderIsoLine(x0, y0, z0, x1, y1, z1, ChargeGun.THICK, seg.r, seg.g, seg.b, 1)
end

-- An end counts as seen by player pi when its square or one of the 8 around it is: a solid DC
-- fast charger hides its own square from a player on its camera side, and the car's port square behind it with it,
-- although the charger and the car stand in plain view. -> the square seen (its own first), or nil.
Look.NEAR = 1
local function seenNear(cell, sq, pi)
    if not sq then return nil end
    if sq:isCouldSee(pi) then return sq end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    for dx = -Look.NEAR, Look.NEAR do
        for dy = -Look.NEAR, Look.NEAR do
            if dx ~= 0 or dy ~= 0 then
                local q = cell:getGridSquare(x + dx, y + dy, z)
                if q and q:isCouldSee(pi) then return q end
            end
        end
    end
    return nil
end

-- Draw one line for the local players 0..players-1 -> segments drawn (0 when nobody sees either end or a square
-- next to it; fewer than SEGS when the car's body hides some). The light: the brightest of the seen squares,
-- over the players who see the line.
function Look.drawOne(e, players, cell)
    local px, py, pz = ChargeGun.carPoint(e.v, e.kind)
    if not px then return 0 end
    local sqA = e.sq
    local sqB = cell:getGridSquare(math.floor(px), math.floor(py), math.floor(pz))
    local seen, l = false, 0
    for pi = 0, players - 1 do
        local a, b = seenNear(cell, sqA, pi), seenNear(cell, sqB, pi)
        if a or b then
            seen = true
            l = math.max(l, ChargeGun.light(a, pi), ChargeGun.light(b, pi))
        end
    end
    if not seen then return 0 end
    seg.r, seg.g, seg.b = ChargeGun.colour(l)
    -- A line the body hides part of is drawn by its cut (polylineCut: one call per drawn segment); a line with
    -- no cut is one polyline
    local n
    if e.cut then
        n = ChargeGun.polylineCut(e.sx, e.sy, e.sz, px, py, pz, e.z + ChargeGun.GROUND, e.cut, draw)
    else
        n = ChargeGun.polyline(e.sx, e.sy, e.sz, px, py, pz, e.z + ChargeGun.GROUND, draw)
    end
    if Look.marker then
        cross(px, py, pz, 1, 0.2, 0.2)
        cross(e.sx, e.sy, e.sz, 0.2, 1, 0.2)
    end
    return n
end

-- OnPostRender: every line, each in its own pcall (one car's error does not stop the others) -> segments drawn.
function Look.draw()
    local cell = getCell()
    if not cell or #Look.lines == 0 then return 0 end
    local players = getNumActivePlayers and getNumActivePlayers() or 1
    if players < 1 then players = 1 end
    local segs = 0
    for _, e in ipairs(Look.lines) do
        local ok, n = pcall(Look.drawOne, e, players, cell)
        if ok then segs = segs + n else Look.lastErr = tostring(n) end
    end
    return segs
end

-- The per-frame draw is hooked only while there is a line to draw (always hooked, an empty scene would pay for the
-- call and its timer every frame). The scan decides, so a line starts drawing at the scan that finds it - the lines
-- list itself is only filled by the scan, so the first frame it could have been drawn is the same - and stops with
-- the scan that finds none. -> true when it changed the hook.
local drawHandler = Util.guardKeep("chargeLookDraw", Look.draw)
function Look.setDrawing(on)
    on = on and true or false
    if on == Look.drawing then return false end
    Look.drawing = on
    if on then Events.OnPostRender.Add(drawHandler) else Events.OnPostRender.Remove(drawHandler) end
    return true
end

-- 没在充电时盖板也要显示合上的那个；车一出现就摆好，不等下一次扫描，免得口上先空着
Events.OnSpawnVehicleEnd.Add(Util.guardKeep("chargeLid", function(vehicle)
    if not Registry.isNEV(vehicle) then return end
    local c = State.get(vehicle).charge
    ChargeGun.showLid(vehicle, c and c.kind)
end))

Schedule.every("chargeLook", Look.SCAN_MS, function() Look.scan() end)

return Look

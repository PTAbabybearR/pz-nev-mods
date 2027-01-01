-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 带电前护杠：找碰到护杠的活物，扣血、耗电、磨损。单机和服务器跑，客户端不跑。
require "NEVLib/Util"
require "NEVLib/Battery"
require "NEV_LiL6_Extra/Bullbar"
require "NEV_LiL6_Extra/Friends"
require "NEV_LiL6_Extra/ShockDamage"

local Util, Battery = NEVLib.Util, NEVLib.Battery
local Bullbar, Friends, ShockDamage = NEV_LiL6_Extra.Bullbar, NEV_LiL6_Extra.Friends, NEV_LiL6_Extra.ShockDamage
local BullbarShock = {}
NEV_LiL6_Extra.BullbarShock = BullbarShock

BullbarShock.SCAN_MS = 1000      -- 多久找一遍加载着的本车
BullbarShock.MAX_STEP = 4        -- 一帧走得比这还远（格），是被挪了位置，不是开过去的
BullbarShock.FRESH_MS = 5000     -- 这么久没挨过电的，再挨时算第一下，会踉跄
BullbarShock.HITS_KEY = "nevExtraShockHits"

local cars = {}         -- { vehicle, x, y }
local lastHit = {}      -- 目标 -> 上次挨电的时刻
local scanAt = 0
local v1, v2            -- 算坐标用，反复用同一个

local function scan(now)
    local old = {}
    for _, c in ipairs(cars) do old[c.vehicle] = c end
    cars = {}
    local it = getCell():getVehicles():iterator()
    while it:hasNext() do
        local v = it:next()
        if Bullbar.isCar(v) then cars[#cars + 1] = old[v] or { vehicle = v } end
    end
    for target, at in pairs(lastHit) do
        if now - at > BullbarShock.FRESH_MS then lastHit[target] = nil end
    end
end

-- 上次看过以后车往前走了多少格；倒车和横移不算
local function movedForward(car)
    v1, v2 = v1 or Vector3f.new(), v2 or Vector3f.new()
    local o = car.vehicle:getWorldPos(0, 0, 0, v1)
    local x, y = o:x(), o:y()
    local f = car.vehicle:getWorldPos(0, 0, 1, v2)
    local step = car.x and (x - car.x) * (f:x() - x) + (y - car.y) * (f:y() - y) or 0
    car.x, car.y = x, y
    if step < 0 or step > BullbarShock.MAX_STEP then return 0 end
    return step
end

-- 护杠前沿碰到的、该电的、离上次够一秒的：{ { target, kind }, ... }。先收齐再动手，扣血会改格子上的名单
function BullbarShock.touching(vehicle, moved, now)
    local zone, sq0 = Bullbar.ZONE, vehicle:getSquare()
    local out = {}
    if not sq0 then return out end
    local x0, y0, x1, y1
    for _, lx in ipairs({ -zone.half, zone.half }) do
        for _, lz in ipairs({ zone.back - moved, zone.front }) do
            local p = vehicle:getWorldPos(lx, 0, lz, v1)
            local px, py = p:x(), p:y()
            x0, y0 = math.min(x0 or px, px), math.min(y0 or py, py)
            x1, y1 = math.max(x1 or px, px), math.max(y1 or py, py)
        end
    end
    local cell, z = getCell(), sq0:getZ()
    for x = math.floor(x0 - zone.reach), math.floor(x1 + zone.reach) do
        for y = math.floor(y0 - zone.reach), math.floor(y1 + zone.reach) do
            local sq = cell:getGridSquare(x, y, z)
            local list = sq and sq:getMovingObjects()
            for i = 0, list and list:size() - 1 or -1 do
                local o = list:get(i)
                local at = lastHit[o]
                if o ~= vehicle and not (at and now - at < Bullbar.PARAMS.intervalMs) then
                    local p = vehicle:getLocalPos(o:getX(), o:getY(), 0, v1)
                    if Bullbar.touches(p:x(), p:z(), moved) then
                        local kind = Friends.shockable(o)
                        if kind then out[#out + 1] = { target = o, kind = kind } end
                    end
                end
            end
        end
    end
    return out
end

-- 放一次电的账：耗电，每 hitsPerWear 次护杠掉 1 点耐久
local function pay(vehicle)
    Battery.drainKWh(vehicle, Bullbar.PARAMS.kWh)
    local part = vehicle:getPartById(Bullbar.PART)
    local md = part:getModData()
    local n = (md[BullbarShock.HITS_KEY] or 0) + 1
    if n >= Bullbar.PARAMS.hitsPerWear then
        n = 0
        part:setCondition(part:getCondition() - 1)
        vehicle:transmitPartCondition(part)
    end
    md[BullbarShock.HITS_KEY] = n
end

-- 特效交给客户端画：联机广播，单机直接画。出错不影响上面已经扣的血
local show = Util.guard("extraShockShow", function(vehicle, hits)
    local args = { vehicle = vehicle:getId(), hits = hits }
    if isServer() then
        sendServerCommand(Bullbar.MODULE, "shock", args)
    elseif NEV_LiL6_Extra.ShockLook then
        NEV_LiL6_Extra.ShockLook.show(args)
    end
end)

function BullbarShock.update(car, now)
    local vehicle = car.vehicle
    local moved = movedForward(car)
    if Bullbar.blocked(vehicle) then return end
    local hits, driver = {}, vehicle:getDriver()
    for _, t in ipairs(BullbarShock.touching(vehicle, moved, now)) do
        if Bullbar.blocked(vehicle) then break end      -- 前一下把电用到了下限，或把护杠用坏了
        local o = t.target
        local hit = { x = o:getX(), y = o:getY(), z = o:getZ(), first = lastHit[o] == nil }
        lastHit[o] = now
        pay(vehicle)
        if t.kind == "zombie" then
            hit.id = o:getOnlineID()
            if o:isFakeDead() then o:setFakeDead(false) end
            hit.dead = ShockDamage.hit(o, Bullbar.PARAMS.damage, driver)
        else
            hit.dead = ShockDamage.hitAnimal(o, Bullbar.PARAMS.damage)
        end
        hits[#hits + 1] = hit
    end
    if #hits > 0 then show(vehicle, hits) end
end

function BullbarShock.onTick()
    local now = getTimestampMs()
    if now >= scanAt then
        scanAt = now + BullbarShock.SCAN_MS
        scan(now)
    end
    for _, car in ipairs(cars) do
        if not car.vehicle:isRemovedFromWorld() then BullbarShock.update(car, now) end
    end
end

-- 单测用
function BullbarShock.reset() cars, lastHit, scanAt = {}, {}, 0 end

if not isClient() then
    Events.OnTick.Add(Util.guardKeep("extraBullbarShock", BullbarShock.onTick))
end

return BullbarShock

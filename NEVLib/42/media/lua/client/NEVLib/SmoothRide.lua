-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 坦途模式：车轮压过尸体、动物尸体和倒地丧尸时车身不颠、不歪。登记里写了 smoothRide 的车才有。
-- 引擎（BaseVehicle.testCollisionWithProneCharacter）在压到的那个车轮处给车一个向上的推力，存着等下一步
-- 物理时施加。这里在 OnTick 里按同一条公式算出它，再加一个正好相反的，两个在同一步里抵消。
-- 只管本机玩家自己开的车：车的物理在司机的电脑上算，别人的电脑上不用做。
-- 不碰尸体自己的数据，所以不会留进存档，也不影响同一具尸体被别的车压到。
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Schedule"

local Util, Registry = NEVLib.Util, NEVLib.Registry
local SmoothRide = {}
NEVLib.SmoothRide = SmoothRide

SmoothRide.enabled = true      -- 调试菜单可以关掉，用来和原版对比

-- 下面都是引擎里的数，要和它一致才抵消得掉
local MIN_KMH = 3              -- 再慢引擎就不推
local HALF_BODY = 0.65         -- 身体当成一条线段，中心到头、到脚的长度
local IMPULSE = 0.065          -- 每个车轮的推力 = 这个数 × 质量 × max(时速, 10) / 10 × 尸体大小
local FORCE_LIMIT = 0.15       -- 合力的上限 = 这个数 × 质量；扭矩没有上限，开快了就是它把车掀翻的
local GROUND_GAP = 0.05        -- 车轮离地超过半径加这个数，引擎就不推
local MAX_WHEELS = 4

local wheelAt, facing = nil, nil

-- 引擎给这个东西的推力倍数和朝向；不会推车的返回 nil
local function bodyOf(obj, moving)
    if moving then
        if not instanceof(obj, "IsoZombie") or not obj:isProne() then return nil end
        local dir = obj:getAnimVector(facing)
        return 1, dir:getX(), dir:getY()
    end
    if not instanceof(obj, "IsoDeadBody") then return nil end
    local a = obj:getAngle()
    return obj:getModData().corpseSize or 1, math.cos(a), math.sin(a)
end

-- 点到身体线段的距离的平方
local function distSqToBody(px, py, x, y, dx, dy)
    local along = Util.clamp((px - x) * dx + (py - y) * dy, -HALF_BODY, HALF_BODY)
    local ex, ey = px - x - dx * along, py - y - dy * along
    return ex * ex + ey * ey
end

-- 一格里的东西对各个车轮的推力。同一个车轮压到几个时引擎只留最后算的那个，所以照它的顺序覆盖。
-- first、last：1 是倒地丧尸，2 是尸体；引擎这时不管的那一种不看
local function squareImpulses(sq, wheels, radiusSq, first, last)
    for pass = first, last do
        local list = pass == 1 and sq:getMovingObjects() or sq:getStaticMovingObjects()
        for i = 0, list:size() - 1 do
            local obj = list:get(i)
            local size, dx, dy = bodyOf(obj, pass == 1)
            if size then
                local x, y = obj:getX(), obj:getY()
                for w = 1, #wheels do
                    local wheel = wheels[w]
                    if distSqToBody(wheel.x, wheel.y, x, y, dx, dy) <= radiusSq then wheel.size = size end
                end
            end
        end
    end
end

-- 着地的车轮在世界里的位置
local function groundedWheels(vehicle, script, radius)
    local wheels = {}
    local rest = script:getSuspensionRestLength()
    for i = 0, math.min(script:getWheelCount(), MAX_WHEELS) - 1 do
        local p = vehicle:getWorldPos(script:getWheel(i):getOffset(), wheelAt)
        -- 引擎用悬挂当时的长度，Lua 读不到，按静止长度算：只有整个车轮离了地才会被排除
        if p:z() - rest <= radius + GROUND_GAP then
            wheels[#wheels + 1] = { x = p:x(), y = p:y() }
        end
    end
    return wheels
end

-- 引擎这一帧给车的推力：合力，和它等效的作用点（相对车中心）。没压到东西返回 nil。
function SmoothRide.lift(vehicle, cfg)
    local kmh = vehicle:getCurrentAbsoluteSpeedKmHour()
    if kmh < MIN_KMH then return nil end
    -- 断电滑行时引擎只推倒地丧尸，不推尸体
    local first = vehicle:shouldCollideWithCharacters() and 1 or 2
    local last = vehicle:shouldCollideWithObjects() and 2 or 1
    if first > last then return nil end
    wheelAt, facing = wheelAt or Vector3f.new(), facing or Vector2.new()
    local script = vehicle:getScript()
    local radius = cfg.wheelRadius * script:getModelScale()
    local wheels = groundedWheels(vehicle, script, radius)
    if #wheels == 0 then return nil end

    -- 只看车轮够得着的格子
    local reach = HALF_BODY + radius
    local x1, y1, x2, y2 = wheels[1].x, wheels[1].y, wheels[1].x, wheels[1].y
    for _, w in ipairs(wheels) do
        x1, y1, x2, y2 = math.min(x1, w.x), math.min(y1, w.y), math.max(x2, w.x), math.max(y2, w.y)
    end
    local cell, z = getCell(), vehicle:getZ()
    for y = math.floor(y1 - reach), math.floor(y2 + reach) do
        for x = math.floor(x1 - reach), math.floor(x2 + reach) do
            local sq = cell:getGridSquare(x, y, z)
            if sq then squareImpulses(sq, wheels, radius * radius, first, last) end
        end
    end

    local mass = vehicle:getMass()
    local each = IMPULSE * mass * math.max(kmh, 10) / 10
    local sum, atX, atY = 0, 0, 0
    for _, w in ipairs(wheels) do
        if w.size then
            local f = each * w.size
            sum = sum + f
            atX = atX + (w.x - vehicle:getX()) * f
            atY = atY + (w.y - vehicle:getY()) * f
        end
    end
    if sum <= 0 then return nil end
    -- 合力封顶而扭矩不封顶，所以等效作用点可能落在车外面，这是对的
    local force = math.min(sum, FORCE_LIMIT * mass)
    return force, atX / force, atY / force
end

-- 每个玩家上次算的时候车在哪。车没动过说明这一帧物理还没走，上次加的还存在引擎里，再加就抵消过头了。
local last = {}

local function tickPlayer(num)
    local player = getSpecificPlayer(num)
    local vehicle = player and player:getVehicle()
    local cfg = vehicle and Registry.get(vehicle)
    if not cfg or not cfg.smoothRide or not vehicle:isDriver(player) then
        last[num] = nil
        return
    end
    local x, y = vehicle:getX(), vehicle:getY()
    local l = last[num]
    if l and l.vehicle == vehicle and l.x == x and l.y == y then return end
    l = l or {}
    l.vehicle, l.x, l.y = vehicle, x, y
    last[num] = l
    local force, atX, atY = SmoothRide.lift(vehicle, cfg.smoothRide)
    if force then
        -- 引擎每次调用都写一行日志，所以几个车轮合成一次
        vehicle:applyImpulseGeneric(x + atX, y + atY, vehicle:getZ(), 0, 0, -1, force)
    end
end

function SmoothRide.tick()
    if not SmoothRide.enabled then return end
    for num = 0, getNumActivePlayers() - 1 do tickPlayer(num) end
end

-- 逐帧的部分只在本机有人坐在这种车的驾驶位时才挂；别的时候每 LOOK_MS 看一眼。
-- 坐下就挂，不等通电和起步：踩油门到引擎开始推车（MIN_KMH）可能比 LOOK_MS 还短，而上车动画有两秒多。
SmoothRide.LOOK_MS = 250
local tickFn = Util.guard("smoothRide", function() SmoothRide.tick() end)
local hooked = false

local function driving(num)
    local player = getSpecificPlayer(num)
    local vehicle = player and player:getVehicle()
    local cfg = vehicle and Registry.get(vehicle)
    return cfg and cfg.smoothRide and vehicle:isDriver(player) or false
end

function SmoothRide.look()
    local on = false
    for num = 0, getNumActivePlayers() - 1 do on = on or driving(num) end
    if on == hooked then return end
    hooked = on
    if on then
        Events.OnTick.Add(tickFn)
    else
        Events.OnTick.Remove(tickFn)
        last = {}
    end
end
NEVLib.Schedule.every("smoothRideLook", SmoothRide.LOOK_MS, SmoothRide.look)
-- 换座位在动画结束时才生效，换到驾驶位马上就能踩油门，等不及下一次看
Events.OnSwitchVehicleSeat.Add(Util.guardKeep("smoothRideSeat", function() SmoothRide.look() end))

return SmoothRide

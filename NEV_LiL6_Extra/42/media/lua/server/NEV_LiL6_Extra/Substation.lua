-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 变电站现场：每个存档只布置一次。单机和服务器做，联机的客户端不做。
--   1. 车位、铁皮柜和大门都加载后先定放不放：院子里有玩家造的东西、有安全屋，或者车位的地面和原版地图不一样，
--      就整个不放，记进账本，以后也不补；
--   2. 定了放，就逐步做 steps 里的事，做完一件记一件。暂时做不了的（没加载、被占着）下一秒再试；
--   3. 某一步出错也记成做过：宁可少一样，不能每秒重来、放出两份。
require "NEVLib/Util"
require "NEV_LiL6_Extra/Yard"
require "NEV_LiL6_Extra/PlaceCar"
require "NEV_LiL6_Extra/MaxOut"
require "NEV_LiL6_Extra/ZombieSpots"
require "NEV_LiL6_Extra/Story"

NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local Substation = {}
NEV_LiL6_Extra.Substation = Substation
local Util, Yard, PlaceCar, MaxOut = NEVLib.Util, NEV_LiL6_Extra.Yard, NEV_LiL6_Extra.PlaceCar, NEV_LiL6_Extra.MaxOut
local Story = NEV_LiL6_Extra.Story

Substation.CAR = { x = 7173, y = 12562 }
-- 车占 5 x 3 格，车头朝东
Substation.CAR_HALF_X, Substation.CAR_HALF_Y = 2, 1
Substation.CAR_FLOORS = { blends_street_01_16 = true, blends_street_01_21 = true }
Substation.WORK_MS = 1000
-- 205 只分开刷：每 50 毫秒最多 2 只，5 秒多刷完，配置低的电脑也不会一下卡住
Substation.ZOMBIES_PER_TICK = 2
Substation.MORE_MS = 50
Substation.CLEAR_OF_PLAYER = 12   -- 不在玩家 10 格内凭空冒出来，等人走开再刷这一只。多 2 格：会换到邻格，格子里的位置也随机

local function square(x, y) return getCell():getGridSquare(x, y, 0) end
Substation.square = square

local function log(event, fields)
    fields = fields or {}
    fields.event = event
    Util.log("SUBSTATION", fields)
end

---------------------------------------------------------------------------
-- 放不放
---------------------------------------------------------------------------

local function carSquares()
    local c, list = Substation.CAR, {}
    for x = c.x - Substation.CAR_HALF_X, c.x + Substation.CAR_HALF_X do
        for y = c.y - Substation.CAR_HALF_Y, c.y + Substation.CAR_HALF_Y do
            local sq = square(x, y)
            if not sq then return nil end
            list[#list + 1] = sq
        end
    end
    return list
end

local function gateSquares()
    local list = {}
    for y = Yard.GATE_Y1, Yard.GATE_Y2 do
        local sq = square(Yard.GATE_X, y)
        if not sq then return nil end
        list[#list + 1] = sq
    end
    return list
end

-- 桶炉和地图自带的壁炉是同一种物体，只能看图块
local BARREL_OVEN = { crafted_05_4 = true, crafted_05_5 = true, crafted_05_6 = true, crafted_05_7 = true }

local function playerMade(obj)
    local sprite = obj:getSprite()
    if sprite and BARREL_OVEN[sprite:getName()] then return true end
    return instanceof(obj, "IsoThumpable") or instanceof(obj, "IsoBarricade") or instanceof(obj, "IsoGenerator")
        or instanceof(obj, "IsoHutch") or instanceof(obj, "IsoButcherHook") or obj:isMovedThumpable()
end

local function builtIn(sq)
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        if playerMade(objs:get(i)) then return true end
    end
    return false
end

-- 不放的原因；nil 是可以放
local function objection(car)
    if SafeHouse.getSafehouseOverlapping(Yard.X1, Yard.Y1, Yard.X2 + 1, Yard.Y2 + 1) then return "safehouse" end
    for _, sq in ipairs(car) do
        local floor = sq:getFloor()
        local sprite = floor and floor:getSprite()
        if not (sprite and Substation.CAR_FLOORS[sprite:getName()]) then
            return "floor " .. tostring(sprite and sprite:getName())
        end
    end
    -- 院子最西边一条这时可能还没加载，看不到就当没有
    for x = Yard.X1, Yard.X2 do
        for y = Yard.Y1, Yard.Y2 do
            local ground = square(x, y)
            -- 楼上也看：有人会拆掉楼梯，只留楼上的房子
            for z = 0, ground and ground:getChunk():getMaxLevel() or -1 do
                local sq = getCell():getGridSquare(x, y, z)
                if sq and builtIn(sq) then return "built " .. x .. "," .. y .. "," .. z end
            end
        end
    end
    return nil
end

local function decide(led)
    local car = carSquares()
    if not car or not gateSquares() or not square(Story.LOCKER.x, Story.LOCKER.y) then return false end
    local why = objection(car)
    led.state = why and "blocked" or "go"
    led.why = why
    led.done, led.zombies = {}, {}
    log("decided", { state = led.state, why = why })
    if isServer() then ModData.transmit(Yard.LEDGER) end
    return true
end

---------------------------------------------------------------------------
-- 每一步返回 true 是做完了，否则返回做不了的原因
---------------------------------------------------------------------------

-- 原来的大门开着时，门扇会转到旁边几格，所以多看一圈
local function removeOldGate()
    local old = {}
    for x = Yard.GATE_X - 2, Yard.GATE_X + 2 do
        for y = Yard.GATE_Y1 - 1, Yard.GATE_Y2 + 1 do
            local sq = square(x, y)
            local objs = sq and sq:getObjects()
            for i = 0, objs and objs:size() - 1 or -1 do
                local obj = objs:get(i)
                if instanceof(obj, "IsoDoor") and obj:getProperties():has("DoubleDoor") then old[#old + 1] = obj end
            end
        end
    end
    -- 逐格拿走：整扇一起拿要求 4 格都在，老存档里可能已经缺了
    for _, obj in ipairs(old) do obj:getSquare():transmitRemoveItemFromSquare(obj, false) end
    return #old
end

local function placeGate()
    local squares = gateSquares()
    if not squares then return "notLoaded" end
    for _, sq in ipairs(squares) do
        if sq:isVehicleIntersecting() then return "occupied" end
    end
    local removed = removeOldGate()
    for i, sq in ipairs(squares) do
        sq:transmitAddObjectToSquare(IsoObject.new(sq, Yard.GATE_TILE .. (i - 1), "NEVBrokenGate"), -1)
    end
    log("gate", { removed = removed })
    return true
end

local function lock(vehicle)
    for i = 0, vehicle:getPartCount() - 1 do
        local part = vehicle:getPartByIndex(i)
        local id = part:getId()
        if part:getDoor() and (string.find(id, "^Door") or id == "TrunkDoor") then
            part:getDoor():setOpen(false)
            part:getDoor():setLocked(true)
            part:getDoor():setLockBroken(false)
            vehicle:transmitPartDoor(part)
        end
    end
end

local function putKey(vehicle)
    local key = vehicle:createVehicleKey()
    key:setName(key:getName() .. getText("IGUI_NEV_Extra_KeyTag"))
    return Story.toLocker(square, key, 0.5, 0.5)
end

local function placeCar(led)
    local squares = carSquares()
    if not squares or not Story.lockerLoaded(square) then return "notLoaded" end
    for _, sq in ipairs(squares) do
        if sq:isVehicleIntersecting() or not sq:isFree(true) then return "occupied" end
    end
    local v, why = PlaceCar.at(MaxOut.SCRIPT, Substation.CAR.x, Substation.CAR.y, 0, IsoDirections.E)
    if not v then return why end
    v:setPreviouslyMoved(true)        -- 当作开过的车：不然翻别处的柜子时，游戏还会给它再配一把钥匙
    log("car", { key = putKey(v) })   -- 钥匙先放：后面万一出错，车至少还能开
    MaxOut.apply(v)
    lock(v)
    return true
end

local function nearPlayer(x, y)
    local r = Substation.CLEAR_OF_PLAYER
    local function near(p)
        return p ~= nil and math.abs(p:getX() - x) < r and math.abs(p:getY() - y) < r
    end
    if isServer() then
        local list = getOnlinePlayers()
        for i = 0, list:size() - 1 do if near(list:get(i)) then return true end end
        return false
    end
    for i = 0, getNumActivePlayers() - 1 do if near(getSpecificPlayer(i)) then return true end end
    return false
end

local function empty(sq) return sq:isFree(false) and not sq:isVehicleIntersecting() end

-- 这一格被占了就用紧挨着的空格，不出院子，也不穿墙
local function freeSpot(x, y)
    local sq = square(x, y)
    if not sq then return nil end
    if empty(sq) then return sq end
    for dx = -1, 1 do
        for dy = -1, 1 do
            local n = square(x + dx, y + dy)
            if n and n:getRoom() == sq:getRoom() and x + dx >= Yard.X1 and x + dx <= Yard.X2
                and y + dy >= Yard.Y1 and y + dy <= Yard.Y2 and empty(n) and not n:isBlockedTo(sq) then return n end
        end
    end
    return nil
end

local function placeZombies(led)
    if IsoWorld.getZombiesDisabled() then
        log("zombies", { count = 0, why = "disabled" })
        return true
    end
    local made, left = 0, 0
    for i, spot in ipairs(NEV_LiL6_Extra.ZombieSpots) do
        if not led.zombies[i] then
            left = left + 1
            local sq = made < Substation.ZOMBIES_PER_TICK and not nearPlayer(spot[1], spot[2]) and freeSpot(spot[1], spot[2])
            if sq and addZombiesInOutfit(sq:getX(), sq:getY(), 0, 1, nil, nil):size() > 0 then
                led.zombies[i] = true
                made, left = made + 1, left - 1
            end
        end
    end
    if left > 0 then return made > 0 and "more" or "waiting" end
    log("zombies", { count = #NEV_LiL6_Extra.ZombieSpots })
    return true
end

-- 按这个顺序做；往现场加别的东西，就在这里加一步。大锤单独一步：别的出错也不能少了它
Substation.steps = {
    { id = "gate", run = placeGate },
    { id = "car", run = placeCar },
    { id = "door", run = function() return Story.unlockDoor(square) end },
    { id = "hammer", run = function() return Story.hammer(square) end },
    { id = "story", run = function() return Story.place(square) end },
    { id = "zombies", run = placeZombies },
}

---------------------------------------------------------------------------

local said = {}

-- 返回 "finished"（以后不用再来）、"more"（隔 MORE_MS 接着做）或 "wait"
function Substation.work()
    local led = Yard.ledger()
    if not led.state and not decide(led) then return "wait" end
    if led.state ~= "go" then return "finished" end
    local out = "finished"
    for _, step in ipairs(Substation.steps) do
        if not led.done[step.id] then
            local ok, r = pcall(step.run, led)
            if not ok then
                led.done[step.id] = "error"
                log("stepError", { step = step.id, err = tostring(r) })
            elseif r == true then
                led.done[step.id] = true
            else
                if r ~= "more" and said[step.id] ~= r then
                    said[step.id] = r
                    log("stepWaits", { step = step.id, why = r })
                end
                if r == "more" or out ~= "more" then out = r == "more" and "more" or "wait" end
            end
        end
    end
    return out
end

local nextAt, finished = 0, false

function Substation.onTick()
    if finished then return end
    local now = getTimestampMs()
    if now < nextAt then return end
    local r = Substation.work()
    finished = r == "finished"
    nextAt = now + (r == "more" and Substation.MORE_MS or Substation.WORK_MS)
end

-- 单测用：忘掉这次开游戏以来的状态，账本不动
function Substation.reset() said, nextAt, finished = {}, 0, false end

if not isClient() then
    Events.OnTick.Add(Util.guardKeep("substation", Substation.onTick))
end

return Substation

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 零重力座椅：停车、通电、坐着时打开。酸痛和压力降得更快，疲劳和无聊不再上涨，但也不往下降，不能代替睡觉。
-- 车型登记写 zeroGravity = { seats = { 座位号, ... } }。每个座位各开各的；开着的座位记在车的存档状态里，
-- 连同坐的人的名字，换个人坐上来就不算开着。
-- 这些数值单机在本机算，联机只在服务器算，所以联机客户端什么都不做。
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Battery"
require "NEVLib/Camping"
require "NEVLib/Net"

local Util, Registry, State, Battery, Net = NEVLib.Util, NEVLib.Registry, NEVLib.State, NEVLib.Battery, NEVLib.Net
local ZeroGravity = {}
NEVLib.ZeroGravity = ZeroGravity

ZeroGravity.KW = 0.1                  -- 真车一把座椅的调节、按摩和通风，乘车型的 energyScale
-- 每游戏小时额外减少的量。原版一天一小时时，酸痛自然消退约 14，压力约 0.11；
-- 锻炼后的酸痛累积期每小时加 15，座椅要压得过它
ZeroGravity.STIFFNESS_PER_HOUR = 30
ZeroGravity.STRESS_PER_HOUR = 0.2
ZeroGravity.STEP_HOURS = 1 / 60

-- 原版自然上涨的每步上限，只扣回不超过它的上涨：吃安眠药、吃东西造成的一次性变化要留着
local BOREDOM_RATE, FATIGUE_RATE = 0.0010, 0.0000345   -- defines.lua 的默认值
local MARGIN = 6                                       -- 沙盒倍率、特质和一次走几步的余量

local function hasSeat(cfg, seat)
    if not cfg or not cfg.zeroGravity then return false end
    for _, s in ipairs(cfg.zeroGravity.seats) do if s == seat then return true end end
    return false
end

-- 这个人坐的座位有没有零重力功能；有就返回座位号
function ZeroGravity.seatOf(vehicle, player)
    local seat = vehicle:getSeat(player)
    return hasSeat(Registry.get(vehicle), seat) and seat or nil
end

local function key(seat) return "s" .. tostring(seat) end

function ZeroGravity.isOn(vehicle, player)
    local z = State.get(vehicle).zeroG
    if not z then return false end
    local seat = vehicle:getSeat(player)
    return seat >= 0 and z[key(seat)] == player:getUsername()
end

function ZeroGravity.blocker(vehicle)
    if not Battery.isPowered(vehicle) then return "carOff" end
    if math.abs(vehicle:getCurrentSpeedKmHour()) > NEVLib.Camping.MAX_SPEED then return "moving" end
end

function ZeroGravity.drawKW(vehicle)
    local cfg = Registry.get(vehicle)
    local z = cfg and cfg.zeroGravity and State.get(vehicle).zeroG
    if not z then return 0 end
    local kw = 0
    for _, s in ipairs(cfg.zeroGravity.seats) do
        local chr = z[key(s)] and vehicle:getCharacter(s)
        if chr and ZeroGravity.isOn(vehicle, chr) then kw = kw + ZeroGravity.KW * cfg.energyScale end
    end
    return kw
end

local active = {}                     -- 开着座椅的人 -> { vehicle, seat, ... }

-- 只在有座椅开着时逐帧算
local hooked = false
local tickFn = Util.guardKeep("zeroGravity", function() ZeroGravity.tick() end)
local function hookTick()
    local on = false
    for _ in pairs(active) do on = true end            -- Kahlua 没有 next()
    if on == hooked then return end
    hooked = on
    if on then Events.OnTick.Add(tickFn) else Events.OnTick.Remove(tickFn) end
end

local function begin(player, vehicle, seat)
    active[player] = { vehicle = vehicle, seat = seat, hours = getGameTime():getWorldAgeHours() }
    hookTick()
end

local function finish(player, vehicle, seat, why)
    active[player] = nil
    hookTick()
    local z = State.get(vehicle).zeroG
    if z and z[key(seat)] == player:getUsername() then z[key(seat)] = nil end
    Util.log("SEAT", { zeroGravity = false, seat = seat, why = why })
end

Net.actions.toggleZeroGravity = function(vehicle, args, player)
    local seat = player and ZeroGravity.seatOf(vehicle, player)
    if not seat then return false, "notSupported" end
    Battery.settle(vehicle, "zeroGravity")             -- 按改之前的耗电结清
    if ZeroGravity.isOn(vehicle, player) then
        finish(player, vehicle, seat, "menu")
        return true
    end
    local why = ZeroGravity.blocker(vehicle)
    if why then return false, why end
    local st = State.get(vehicle)
    st.zeroG = st.zeroG or {}
    st.zeroG[key(seat)] = player:getUsername()
    begin(player, vehicle, seat)
    Util.log("SEAT", { zeroGravity = true, seat = seat, why = "menu" })
    return true
end
Net.RULES.toggleZeroGravity = "inside"

local function hold(stats, stat, last, limit)
    local now = stats:get(stat)
    if last and now > last and now - last <= limit then
        stats:set(stat, last)
        return last
    end
    return now
end

local function relax(player, e)
    local gt, stats = getGameTime(), player:getStats()
    local mult = gt:getMultiplier() * MARGIN
    e.boredom = hold(stats, CharacterStat.BOREDOM, e.boredom, BOREDOM_RATE * mult)
    e.fatigue = hold(stats, CharacterStat.FATIGUE, e.fatigue, FATIGUE_RATE * mult)
    local hours = gt:getWorldAgeHours()
    local dt = hours - e.hours
    if dt >= 0 and dt < ZeroGravity.STEP_HOURS then return end
    e.hours = hours
    if dt < 0 then return end
    stats:remove(CharacterStat.STRESS, ZeroGravity.STRESS_PER_HOUR * dt)
    local parts = player:getBodyDamage():getBodyParts()
    for i = 0, parts:size() - 1 do
        local part = parts:get(i)
        local s = part:getStiffness()
        if s > 0 then part:setStiffness(math.max(0, s - ZeroGravity.STIFFNESS_PER_HOUR * dt)) end
    end
end

local function stopReason(player, e)
    if player:isDead() or player:getVehicle() ~= e.vehicle or e.vehicle:getSeat(player) ~= e.seat then return "left" end
    return ZeroGravity.blocker(e.vehicle)
end

-- 读档或重新进服时，座椅还开着的人要接着算。坐下时由 Power.onSeated 叫一次（读档后也算坐下）；
-- 分屏的第二个人没有那一次，由每游戏分钟的 look 接上
function ZeroGravity.resume(player)
    if not player or active[player] or player:isDead() then return end
    local vehicle = player:getVehicle()
    if not vehicle or not Registry.isNEV(vehicle) then return end
    local seat = ZeroGravity.seatOf(vehicle, player)
    if seat and ZeroGravity.isOn(vehicle, player) then begin(player, vehicle, seat) end
end

function ZeroGravity.look()
    if isClient() then return end
    if isServer() then
        local players = getOnlinePlayers()
        for i = 0, players:size() - 1 do ZeroGravity.resume(players:get(i)) end
    else
        for i = 0, getNumActivePlayers() - 1 do ZeroGravity.resume(getSpecificPlayer(i)) end
    end
end
Events.EveryOneMinute.Add(Util.guardKeep("zeroGravityLook", ZeroGravity.look))

function ZeroGravity.tick()
    if isClient() then return end
    for player, e in pairs(active) do
        local why = stopReason(player, e)
        if why then
            finish(player, e.vehicle, e.seat, why)
            if isServer() then e.vehicle:transmitModData() end
        else
            relax(player, e)
        end
    end
end

function ZeroGravity.reset() active = {}; hookTick() end   -- 测试用

return ZeroGravity

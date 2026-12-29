-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 主动迎宾：带着这辆车的钥匙从远处走近，车灯亮几秒并解锁。车型登记写 welcome = true，车辆设置里可以关。
-- 灯光本身不引丧尸，只会让站在光里的人更容易被看见；解锁不放声音，也不发世界声音。
-- 开关灯在单机不出声；联机时客户端收到灯光变化，引擎自己会放一声开关声，只有玩家听得到。
-- 走近由客户端判断（client/NEVLib/WelcomeWatch.lua），解锁和亮灯在单机的本机或联机的服务器上做，条件在那里再查一遍。
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Battery"
require "NEVLib/Power"
require "NEVLib/Net"

local Util, Registry, State, Battery, Power, Net =
    NEVLib.Util, NEVLib.Registry, NEVLib.State, NEVLib.Battery, NEVLib.Power, NEVLib.Net
local Welcome = {}
NEVLib.Welcome = Welcome

Welcome.LIGHT_MS = 5000
Welcome.MIN_SOC = 0.03

function Welcome.enabled(vehicle)
    local cfg = Registry.get(vehicle)
    return cfg ~= nil and cfg.welcome == true and State.get(vehicle).welcomeOff ~= true
end

-- 能不能迎接这个人：带着钥匙、车里没人、没通电、有电
function Welcome.allowed(vehicle, player)
    if not Welcome.enabled(vehicle) or player:getVehicle() then return false end
    if Power.occupants(vehicle) > 0 or Battery.isPowered(vehicle) then return false end
    local soc, part = Battery.getSoc(vehicle)
    if not part or soc < Welcome.MIN_SOC then return false end
    return player:getInventory():haveThisKeyId(vehicle:getKeyId()) ~= nil
end

function Welcome.unlock(vehicle)
    for seat = 0, vehicle:getMaxPassengers() - 1 do
        local part = vehicle:getPassengerDoor(seat)
        local door = part and part:getDoor()
        if door and door:isLocked() and not door:isLockBroken() then
            door:setLocked(false)
            vehicle:transmitPartDoor(part)
        end
    end
    vehicle:setTrunkLocked(false)
end

local lit = {}                        -- 由迎宾点亮的车 -> { untilMs, restore }

-- 只在有灯亮着的几秒里逐帧看
local hooked = false
local tickFn = Util.guardKeep("welcomeLights", function() Welcome.tick() end)
local function hookTick()
    local on = false
    for _ in pairs(lit) do on = true end               -- Kahlua 没有 next()
    if on == hooked then return end
    hooked = on
    if on then Events.OnTick.Add(tickFn) else Events.OnTick.Remove(tickFn) end
end

local function lightsOn(vehicle)
    if vehicle:getHeadlightsOn() then return end
    local st = State.get(vehicle)
    -- 上次断电时灯是开着的，通电会照样点亮：那种情况下有人上车后不能去关
    lit[vehicle] = { untilMs = getTimestampMs() + Welcome.LIGHT_MS, restore = st.snap ~= nil and st.snap.headlights == true }
    hookTick()
    st.welcomeLit = true               -- 亮着时存档退出或车被卸载，下次加载时关掉
    vehicle:setHeadlightsOnSilently(true)
    vehicle:setNeedPartsUpdate(true)
end

local function lightsOff(vehicle)
    local e = lit[vehicle]
    lit[vehicle] = nil
    State.get(vehicle).welcomeLit = nil
    if not (e and e.restore and Battery.isPowered(vehicle)) then vehicle:setHeadlightsOnSilently(false) end
end

Net.actions.welcome = function(vehicle, args, player)
    if not player or not Welcome.allowed(vehicle, player) then return false end
    Welcome.unlock(vehicle)
    lightsOn(vehicle)
    Util.log("WELCOME", { player = player:getUsername() })
    return true
end
Net.actions.toggleWelcome = function(vehicle)
    local st = State.get(vehicle)
    st.welcomeOff = st.welcomeOff ~= true
    Util.log("SETTING", { welcomeOff = st.welcomeOff })
    return true
end
Net.RULES.welcome, Net.RULES.toggleWelcome = "near", "inside"

function Welcome.tick()
    local now = getTimestampMs()
    for vehicle, e in pairs(lit) do
        if vehicle:isRemovedFromWorld() then
            lit[vehicle] = nil
        elseif now >= e.untilMs or Power.occupants(vehicle) > 0 then
            lightsOff(vehicle)
            if isServer() then vehicle:transmitModData() end
        end
    end
    hookTick()
end

-- 迎宾亮着时存档或卸载的车，一加载就关灯：等到以后再关，分不清那时的灯是不是玩家自己开的
Events.OnSpawnVehicleEnd.Add(Util.guardKeep("welcomeLoaded", function(vehicle)
    if isClient() or lit[vehicle] or not Registry.isNEV(vehicle) or not State.get(vehicle).welcomeLit then return end
    lightsOff(vehicle)
    if isServer() then vehicle:transmitModData() end
end))

function Welcome.reset() lit = {}; hookTick() end   -- 测试用

return Welcome

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 车内插座：坐在通电的车里，给身上的干电池和拆下来的普通车电瓶充电，电从动力电池里扣。
-- 车型登记写 socket = true。干电池每充一次，能充到的上限按充进去的量降一点，记在这节电池上。
-- 充电是一个定时动作：单机按进度一点点充；联机由服务器在结束或中断时按进度结算，客户端只放动画。
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Battery"
require "NEVLib/PowerStation"
require "TimedActions/ISBaseTimedAction"

local Util, Registry, Battery, PowerStation = NEVLib.Util, NEVLib.Registry, NEVLib.Battery, NEVLib.PowerStation
local Socket = {}
NEVLib.Socket = Socket

Socket.CAP_KEY = "NEVLibChargeCap"
Socket.CAP_LOSS = 0.1                 -- 充满一整节降的上限
Socket.FULL_EPS = 0.01
local STEP = 0.01                     -- 单机时每涨这么多才写一次

-- kwh：真实容量，乘车型的 energyScale；minutes：从空到满的游戏分钟
local CAR_BATTERY = { kwh = 0.6, minutes = 20 }
Socket.ITEMS = {
    ["Base.Battery"] = { kwh = 0.02, minutes = 5, wears = true },
    ["Base.CarBattery1"] = CAR_BATTERY, ["Base.CarBattery2"] = CAR_BATTERY, ["Base.CarBattery3"] = CAR_BATTERY,
}

function Socket.kind(item) return item and Socket.ITEMS[item:getFullType()] or nil end

function Socket.cap(item)
    local kind = Socket.kind(item)
    if not kind or not kind.wears then return 1 end
    return item:getModData()[Socket.CAP_KEY] or 1
end

-- 还能充进多少。干电池边充上限边降，所以充到两者碰上为止，一次充满和分几次充停在同一处
function Socket.room(item)
    local kind = Socket.kind(item)
    local room = math.max(0, Socket.cap(item) - item:getCurrentUsesFloat())
    return kind and kind.wears and room / (1 + Socket.CAP_LOSS) or room
end

-- 这辆车现在能给它充进多少：不过上限，也不把车电扣到停用线以下。物品按格存电、写入时四舍五入，
-- 所以往下取整到整格，写进去的才不会多出来
function Socket.most(vehicle, item, want)
    local perFull = Socket.kind(item).kwh * Registry.get(vehicle).energyScale
    local spare = (Battery.getSoc(vehicle) - NEVLib.Powertrain.CAMPING_EXIT_SOC) * Battery.capacityKWh(vehicle)
    local q = item:getUseDelta()
    return math.max(0, math.floor(math.min(want or 1, Socket.room(item), spare / perFull) / q + 0.01) * q)
end

-- 照车里现在的电，充完停在多少
function Socket.reach(vehicle, item) return item:getCurrentUsesFloat() + Socket.most(vehicle, item) end

-- 不能充的原因；能充是 nil。leaving：结算中断前已经充的那部分，这时人可能刚下车、车可能刚断电
function Socket.blocker(player, vehicle, item, leaving)
    local cfg = vehicle and Registry.get(vehicle)
    local kind = Socket.kind(item)
    if not cfg or not cfg.socket or not kind then return "notSupported" end
    if not PowerStation.carriedBy(player, item) then return "notSupported" end
    if not leaving and player:getVehicle() ~= vehicle then return "notSupported" end
    if not leaving and not Battery.isPowered(vehicle) then return "carOff" end
    if Socket.room(item) < Socket.FULL_EPS then return "full" end
    if (Battery.getSoc(vehicle)) <= NEVLib.Powertrain.CAMPING_EXIT_SOC then return "lowCharge" end
end

-- 充进 amount（占满电的份额），返回真正充进去的；电从车里扣，最多扣到停用的那条线，干电池降上限
function Socket.give(vehicle, item, amount)
    local kind = Socket.kind(item)
    local before = item:getCurrentUsesFloat()
    amount = Socket.most(vehicle, item, amount)
    if amount <= 0 then return 0 end
    item:setUsedDelta(before + amount)
    local got = math.max(0, item:getCurrentUsesFloat() - before)
    Battery.drainKWh(vehicle, got * kind.kwh * Registry.get(vehicle).energyScale)
    if kind.wears and got > 0 then
        item:getModData()[Socket.CAP_KEY] = math.max(0, Socket.cap(item) - got * Socket.CAP_LOSS)
    end
    return got
end

local function mpClient() return isClient() end

NEVSocketChargeAction = ISBaseTimedAction:derive("NEVSocketChargeAction")

function NEVSocketChargeAction:isValid()
    if not self.vehicle or not self.item then return false end
    local why = Socket.blocker(self.character, self.vehicle, self.item)
    return why == nil or (self.begun == true and why == "full")
end

function NEVSocketChargeAction:start() self.begun = true end

-- 按进度补足；进度用开始时的目标算，上限在充的过程中会降，room 会自己截住
function NEVSocketChargeAction:advance(progress, final, leaving)
    local want = self.planned * math.min(1, math.max(0, progress)) - self.done
    if want <= 0 or (want < STEP and not final) then return end
    local why = Socket.blocker(self.character, self.vehicle, self.item, leaving)
    if why and why ~= "full" then return end
    self.done = self.done + Socket.give(self.vehicle, self.item, want)   -- 物品按格存电，取整差的下次补
end

function NEVSocketChargeAction:update()
    if not mpClient() then self:advance(self:getJobDelta(), false) end
end

local function sync(self)
    if not self.item then return end
    if sendItemStats then sendItemStats(self.item) end
    if syncItemModData then syncItemModData(self.character, self.item) end
end

local function settle(self, progress, why)
    if not self.item or not self.vehicle then return end
    self:advance(progress, true, why == "interrupted")
    Util.log("SOCKET", { item = self.item:getFullType(), gave = self.done, level = self.item:getCurrentUsesFloat(),
                         cap = Socket.cap(self.item), why = why })
end

function NEVSocketChargeAction:stop()
    if not mpClient() then settle(self, self:getJobDelta(), "interrupted") end
    ISBaseTimedAction.stop(self)
end

function NEVSocketChargeAction:perform()
    if not mpClient() then settle(self, 1, "done") end
    ISBaseTimedAction.perform(self)
end

function NEVSocketChargeAction:complete()
    if isServer() then
        settle(self, 1, "done")
        sync(self)
    end
    return true
end

function NEVSocketChargeAction:serverStop()
    settle(self, self.netAction and self.netAction:getProgress() or 0, "interrupted")
    sync(self)
end

function NEVSocketChargeAction:getDuration()
    local kind = Socket.kind(self.item)
    if not kind then return 1 end
    return math.max(30, math.floor(self.planned * kind.minutes * PowerStation.TICKS_PER_MINUTE + 0.5))
end

function NEVSocketChargeAction:new(character, vehicle, item)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle, o.item = vehicle, item
    o.planned = Socket.kind(item) and Socket.room(item) or 0
    o.done = 0
    o.stopOnWalk, o.stopOnRun = false, false
    o.maxTime = o:getDuration()
    return o
end

return Socket

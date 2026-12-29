-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 便捷换胎：车有电、停稳、车里没人时，悬架自己把车抬稳，换轮胎不用千斤顶，时间也更短；扳手照样要。
-- 车型登记写 easyTire = true。装拆要什么工具、多长时间，原版的菜单、检查和动作都从 VehiclePart.getTable 读，
-- 所以只在这一处改读到的结果；getTable 每次返回一份拷贝，车辆脚本里的表不动。不满足条件时原样返回。
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Battery"
require "NEVLib/Power"
require "NEVLib/Camping"

local Registry = NEVLib.Registry
local EasyTire = {}
NEVLib.EasyTire = EasyTire

EasyTire.JACK = "Base.Jack"
EasyTire.TIME = 250                   -- 原版 400
EasyTire.MIN_SOC = 0.03

function EasyTire.ready(vehicle)
    local cfg = Registry.get(vehicle)
    if not cfg or not cfg.easyTire then return false end
    local soc, part = NEVLib.Battery.getSoc(vehicle)
    return part ~= nil and soc >= EasyTire.MIN_SOC
        and math.abs(vehicle:getCurrentSpeedKmHour()) <= NEVLib.Camping.MAX_SPEED
        and NEVLib.Power.occupants(vehicle) == 0
end

-- 去掉千斤顶、缩短时间；拷贝可能只有一层，里面的 items 不能直接改，换一张新的
function EasyTire.adjust(tbl)
    if type(tbl) ~= "table" or not tbl.items then return tbl end
    local items, removed = {}, false
    for k, item in pairs(tbl.items) do
        if item.type == EasyTire.JACK then removed = true else items[k] = item end
    end
    if not removed then return tbl end
    tbl.items = items
    if tbl.time then tbl.time = math.min(tonumber(tbl.time) or EasyTire.TIME, EasyTire.TIME) end
    return tbl
end

function EasyTire.hook(metatables)
    metatables = metatables or __classmetatables
    if type(metatables) ~= "table" or not VehiclePart then return false end
    local mp = metatables[VehiclePart.class]
    local index = mp and mp.__index
    if type(index) ~= "table" or not index.getTable then return false end
    if index.NEVEasyTireHooked then return true end
    local getTable = index.getTable
    index.getTable = function(self, id)
        local tbl = getTable(self, id)
        if tbl and (id == "install" or id == "uninstall") and self:getWheelIndex() ~= -1 then
            local vehicle = self:getVehicle()
            if vehicle and EasyTire.ready(vehicle) then return EasyTire.adjust(tbl) end
        end
        return tbl
    end
    index.NEVEasyTireHooked = true
    return true
end

EasyTire.hooked = EasyTire.hook()

return EasyTire

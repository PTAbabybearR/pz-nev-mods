-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 焊在门和机盖上的件：门在就显示，门拆了就不显示。车辆脚本里各是门的一个子部件。
-- 注册表的 hideWhenOpen 也管显示，但只在客户端。联机时客户端按服务器发来的整份模型清单显示，所以服务器在读档和拆装完成时也要改。
NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local Welded = {}
NEV_LiL6_Extra.Welded = Welded

function Welded.show(_, part)
    part:setModelVisible("Default", part:getParent():getInventoryItem() ~= nil)
end

local function follow(vehicle, door)
    Welded.show(vehicle, vehicle:getPartById("NEVWelded" .. door:getId()))
end

function Welded.installComplete(vehicle, door, item)
    Vehicles.InstallComplete.Door(vehicle, door, item)
    follow(vehicle, door)
end

function Welded.uninstallComplete(vehicle, door, item)
    Vehicles.UninstallComplete.Door(vehicle, door, item)
    follow(vehicle, door)
end

return Welded

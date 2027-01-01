-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 带电前护杠：参数、能不能放电、碰没碰到、开关。电谁见 Friends，扣血记账在服务器的 BullbarShock，画面在客户端。
require "NEVLib/Net"
require "NEVLib/State"
require "NEVLib/Battery"

local State, Battery, Net = NEVLib.State, NEVLib.Battery, NEVLib.Net
NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local Bullbar = {}
NEV_LiL6_Extra.Bullbar = Bullbar

Bullbar.SCRIPT = "Base.NEV_LiL6Apoc"
Bullbar.PART = "NEVBullbarFront"
Bullbar.MODULE = "NEV_LiL6_Extra"        -- 服务器广播特效用的模块名
Bullbar.TOGGLE = "extraBullbarShock"     -- 开关的命令名，走核心库的 Net

Bullbar.PARAMS = { damage = 0.5, intervalMs = 1000, kWh = 0.05, hitsPerWear = 10, minCharge = 0.10 }
-- 护杠前沿在车身坐标里的范围，单位是格：碰撞盒的车头在 2.22，护杠最前端 2.427，半宽 0.925。
-- 游戏把人推到离车头约 0.22 格的地方，所以人的中心离这个范围 0.3 以内就算碰到。
Bullbar.ZONE = { back = 2.2, front = 2.427, half = 0.925, reach = 0.3 }

function Bullbar.isCar(vehicle) return vehicle ~= nil and vehicle:getScriptName() == Bullbar.SCRIPT end

-- 开关跟着车存档。没有这个字段就是开着
function Bullbar.isOn(vehicle) return State.get(vehicle).bullbarShockOff ~= true end

-- 现在不能放电的原因："off"、"bar"（没装或坏了）、"power"、"charge"；能放电返回 nil
function Bullbar.blocked(vehicle)
    if not Bullbar.isOn(vehicle) then return "off" end
    local part = vehicle:getPartById(Bullbar.PART)
    if not part or not part:getInventoryItem() or part:getCondition() <= 0 then return "bar" end
    if not Battery.isPowered(vehicle) then return "power" end
    if Battery.getSoc(vehicle) <= Bullbar.PARAMS.minCharge then return "charge" end
    return nil
end

-- 车身坐标里的一点（x 横向，z 朝车头）碰没碰到护杠。moved：上次看过以后车往前走了多少格，
-- 车快的时候一帧能越过一整只僵尸，要把走过的这段也算上
function Bullbar.touches(x, z, moved)
    local zone = Bullbar.ZONE
    local dx = math.max(math.abs(x) - zone.half, 0)
    local dz = math.max(zone.back - (moved or 0) - z, z - zone.front, 0)
    return dx * dx + dz * dz <= zone.reach * zone.reach
end

Net.actions[Bullbar.TOGGLE] = function(vehicle)
    if not Bullbar.isCar(vehicle) then return false end
    local st = State.get(vehicle)
    st.bullbarShockOff = st.bullbarShockOff ~= true
    NEVLib.Util.log("EXTRA", { event = "bullbarShock", vehicle = vehicle:getId(), on = not st.bullbarShockOff })
    return true
end
Net.RULES[Bullbar.TOGGLE] = "inside"

return Bullbar

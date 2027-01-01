-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 把一辆末日改装版配成满配：最高档零件、整套优秀品质装甲、专用电池、满电满油、全部 100 %。
-- 只在放车时调一次。读档不走这里，玩家用坏的零件不会自己修好。
require "NEVLib/Parts"
require "NEVLib/SpareTire"

NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local MaxOut = {}
NEV_LiL6_Extra.MaxOut = MaxOut

MaxOut.SCRIPT = "Base.NEV_LiL6Apoc"
MaxOut.BATTERY = "NEV_LiL6_Extra.TractionBattery"
MaxOut.MECHANIC_SKILL = 10   -- 按满级技师装的算，刹车和悬挂的数值取最好

-- 一个部件能装的东西里，这些写法是最高档；都对不上的部件只有一种，留着原来的
local BEST = { "_Fine$", "^Base%.Modern", "^Base%.BigGasTank" }

function MaxOut.bestType(part)
    local types = part:getItemType()
    if not types then return nil end
    for i = 0, types:size() - 1 do
        local t = types:get(i)
        if t == MaxOut.BATTERY then return t end
        for _, pattern in ipairs(BEST) do
            if string.find(t, pattern) then return t end
        end
    end
    if not part:getInventoryItem() and types:size() > 0 then return types:get(0) end
    return nil
end

local function fit(vehicle, part)
    local want = MaxOut.bestType(part)
    if not want then return end
    local item = instanceItem(want)
    if not item then error("没有这个物品：" .. want) end
    -- 行李架这类零件的容量写在车上，物品没有自己的
    local cap = part:getContainerCapacity()
    if item:getMaxCapacity() <= 0 and cap and cap > 0 then item:setMaxCapacity(cap) end
    item:setCondition(100, false)
    -- 油箱、轮胎装的是油和气，要充满；后备箱、行李架装的是物品，不能写这个数
    if item:getMaxCapacity() > 0 and not part:getItemContainer() then item:setItemCapacity(item:getMaxCapacity()) end
    part:setInventoryItem(item, MaxOut.MECHANIC_SKILL)
    if part:getId() == "GasTank" then NEVLib.Parts.fitGasTank(vehicle, part, "scale") end
    if part:getId() == "NEVSpareTire" then NEVLib.SpareTire.installed(vehicle, part) end
    vehicle:transmitPartItem(part)
end

function MaxOut.apply(vehicle)
    if vehicle:getScriptName() ~= MaxOut.SCRIPT then error("不是末日改装版：" .. tostring(vehicle:getScriptName())) end
    for i = 0, vehicle:getPartCount() - 1 do fit(vehicle, vehicle:getPartByIndex(i)) end
    -- 游戏自带的整车维修：条件 100、充满电、加满油、打满气、发动机 100
    vehicle:repair()
    vehicle:setRust(0)
end

return MaxOut

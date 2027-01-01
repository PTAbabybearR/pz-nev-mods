-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: a part model that disappears while a door is open (the Cybertruck's
-- tonneau cover is not drawn while the tailgate is open - no roll-up animation). Generic: a model pack declares
-- in Register.lua
--     hideWhenOpen = { { door = "TrunkDoor", model = "Tonneau" } }
-- `door`: the part whose door state counts; `model`: a model id of `part` (default: the door part itself).
-- The model shows while the door is closed and the door part (and `part`, when it takes an item) has its item
-- (vanilla hides every model of a removed part, BaseVehicle; we never show one back). The client applies it
-- (client/NEVLib/HideWhenOpen.lua).
-- `showOpen = true`: the model also shows while the door is open - for a part with no item of its own whose
-- models vanilla never shows (VehiclePart.setInventoryItem is what shows them), e.g. the Cybertruck's tonneau cover,
-- a child part of the tailgate that animates with it: shown whenever the tailgate is fitted.
-- `poweredAnim`（可省，毫秒）：模型随上电播动画，值是动画从头到尾的真实时长；「上电」同仪表盘、中控屏（Battery.isPowered）。
-- 要写 `part`，它要有 Open、Close、Opened、Closed 四个动画：上电播 Open，下电播 Close，静止时摆 Opened 或 Closed。
-- 动的骨头挂在门的骨头下面，模型的 boneWeight 每根都写一行，漏写的不会动；门的模型只写门的骨头，两段动画就各走各的。
-- Opened、Closed 写 `rate = 1000.0`（方向同 Open、Close），不写 `animate = false`：联机时服务器的清单会把模型收掉再由我们
-- 放出来，不播的动画那时留在播放器里没人管，之后每次动画播完都会露出旧姿势；一帧播完的不会留下，骨头停在最后一帧。
-- 显示与否照旧按门和零件判，和通没通电无关。
require "NEVLib/Util"

NEVLib = NEVLib or {}
local HideWhenOpen = {}
NEVLib.HideWhenOpen = HideWhenOpen

-- 核心库显示或藏起零件模型都走这里。引擎每换一次零件模型就重建整车模型，新模型上没有血迹和破损；原版装拆零件时会让
-- 引擎在车辆下次更新时补画，核心库常在那之后才换，所以换完要再立一次标记。同一刻换多个零件，引擎只补画一次。
-- 引擎不说这次有没有真的换，所以单机按车记下每个零件上次的结果：物品和结果都没变就不补，第一次见到的补一次。
-- 联机时服务器的清单会改模型而不通知这边，记下的靠不住，每次都补。
-- 游戏的 Lua 表没有弱键，离开世界的车要自己清：记新车时顺便清。
local last = {}                    -- 车 -> { 零件 = { item = 物品, on = { 模型 = 显示没有 }, info = { 模型 = 引擎的对象 } } }
HideWhenOpen.last = last   -- tests

local function record(vehicle, part)
    local car = last[vehicle]
    if not car then
        for v in pairs(last) do if v:isRemovedFromWorld() then last[v] = nil end end
        car = {}
        last[vehicle] = car
    end
    local item, was = part:getInventoryItem(), car[part]
    if not was or was.item ~= item then
        was = { item = item, on = {}, info = {} }
        car[part] = was
    end
    return was
end

local function changed(vehicle, part, id, on)
    local was = record(vehicle, part)
    if was.on[id] == on then return false end
    was.on[id] = on
    return true
end

function HideWhenOpen.setModel(vehicle, part, id, on)
    on = on and true or false
    part:setModelVisible(id, on)
    if isClient() or isServer() or changed(vehicle, part, id, on) then vehicle:updateDamageOverlayLater() end
end

-- 每次扫描都要重摆的模型走这里（服务器不知道它，清单一到就把它收掉）。显示时引擎会给出模型对象，对象换了才是真的
-- 重摆过，才补画。返回是不是重摆过。
function HideWhenOpen.keepModel(vehicle, part, id)
    local info = vehicle:setModelVisible(part, part:getScriptPart():getModelById(id), true)
    local was = record(vehicle, part)
    if was.info[id] == info then return false end
    was.info[id], was.on[id] = info, true
    vehicle:updateDamageOverlayLater()
    return true
end

-- Problems of a declaration (list of strings, empty when fine); nil / false = none declared.
function HideWhenOpen.validate(decl)
    local problems = {}
    if decl == nil or decl == false then return problems end
    if type(decl) ~= "table" or #decl == 0 then
        problems[#problems + 1] = "hideWhenOpen: a list of { door = ..., model = ... }"
        return problems
    end
    for i, e in ipairs(decl) do
        if type(e) ~= "table" or type(e.door) ~= "string" or type(e.model) ~= "string"
            or (e.part ~= nil and type(e.part) ~= "string") or (e.showOpen ~= nil and type(e.showOpen) ~= "boolean")
            or (e.poweredAnim ~= nil and (type(e.poweredAnim) ~= "number" or e.poweredAnim <= 0
                or type(e.part) ~= "string")) then
            problems[#problems + 1] = "hideWhenOpen[" .. i
                .. "]: door and model (strings), part / showOpen / poweredAnim (ms > 0, needs part) optional"
        end
    end
    return problems
end

local function doorOpen(vehicle, id)
    local p = vehicle:getPartById(id)
    local d = p and p:getDoor()
    return d ~= nil and d:isOpen()
end

-- Should this entry's model show now?
function HideWhenOpen.visible(vehicle, e)
    local part, door = vehicle:getPartById(e.part or e.door), vehicle:getPartById(e.door)
    if not part or not door or not door:getInventoryItem() then return false end
    local types = part ~= door and part:getItemType()          -- `part` takes an item of its own and has none
    if types and not types:isEmpty() and not part:getInventoryItem() then return false end
    if e.showOpen then return true end
    return not doorOpen(vehicle, e.door)
end

-- A string that changes whenever what the car should show changes (the client re-applies only then).
function HideWhenOpen.key(vehicle, decl)
    local k = {}
    for i, e in ipairs(decl or {}) do k[i] = HideWhenOpen.visible(vehicle, e) and "1" or "0" end
    return table.concat(k)
end

function HideWhenOpen.apply(vehicle, decl)
    for _, e in ipairs(decl or {}) do
        local part = vehicle:getPartById(e.part or e.door)
        if part then HideWhenOpen.setModel(vehicle, part, e.model, HideWhenOpen.visible(vehicle, e)) end
    end
end

return HideWhenOpen

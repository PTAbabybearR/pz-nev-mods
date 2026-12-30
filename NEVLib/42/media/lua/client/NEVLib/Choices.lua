-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib：每台车可以在几种里选一种的设置。在 Choices.list 里登记一项，L6、L8 的「更多」、其他仪表的「设置」
-- 面板和轮盘菜单「车辆设置」里就都有了，打开的是同一份列表（NEVLib/ChoiceList）。
-- 每项：
--   id       编号
--   title    名称的翻译键
--   icon     图标名：media/ui/NEVLib/screen/i_<icon>.png，48 像素，登记进 CentreScreenArt
--   wheel    轮盘菜单的图标：{ 开着, 关掉 }
--   options  各选项的编号，按显示顺序
--   text     选项名称的翻译键前缀，后面接编号
--   off      哪个编号算关掉（图标变灰）
--   current  function(车) -> 当前的编号
--   action   选中后运行的动作（NEVLib/Net），arg 是放编号的参数名
require "NEVLib/Util"
require "NEVLib/State"
require "NEVLib/EngineSounds"
require "NEVLib/Powertrain"

local State, Sounds, Powertrain = NEVLib.State, NEVLib.EngineSounds, NEVLib.Powertrain

local Choices = {}
NEVLib.Choices = Choices

local sounds = {}
for i, id in ipairs(Sounds.ORDER) do sounds[i] = id end
sounds[#sounds + 1] = Sounds.OFF

Choices.list = {
    { id = "sound", title = "IGUI_NEV_SettingEngineSound", icon = "sound",
      wheel = { "media/ui/vehicles/vehicle_speakersON.png", "media/ui/vehicles/vehicle_speakersOFF.png" },      -- 原版的喇叭
      options = sounds, text = "IGUI_NEV_EngineSound_", off = Sounds.OFF,
      current = function(vehicle) return Sounds.chosen(State.get(vehicle)) end, action = "setEngineSound", arg = "sound" },
    { id = "regen", title = "IGUI_NEV_SettingRegen", icon = "regen",
      wheel = { "media/ui/NEVLib/regen.png", "media/ui/NEVLib/regen.png" },
      options = Powertrain.REGEN_LEVELS, text = "IGUI_NEV_Regen_", off = "off",
      current = function(vehicle) return Powertrain.regenLevel(State.get(vehicle)) end, action = "setRegenLevel", arg = "level" },
}

function Choices.get(id)
    for _, c in ipairs(Choices.list) do
        if c.id == id then return c end
    end
end

function Choices.label(c, id) return NEVLib.Util.text(c.text .. id) end

-- 「更多」和「设置」面板里的行：{ id, icon, title = 翻译键, value = 当前选项的名称, on = 没关掉 }
function Choices.rows(vehicle)
    local out = {}
    for i, c in ipairs(Choices.list) do
        local current = c.current(vehicle)
        out[i] = { id = c.id, icon = c.icon, title = c.title, value = Choices.label(c, current), on = current ~= c.off }
    end
    return out
end

return Choices

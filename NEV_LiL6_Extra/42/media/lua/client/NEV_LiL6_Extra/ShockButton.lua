-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 中控屏底栏最左边的「护杠放电」。屏幕没有给别的包加按钮的接口，所以把底栏的画法包一层，只管这辆车。
require "NEVLib/Util"
require "NEVLib/Menu"
require "NEVLib/SkinDraw"
require "NEVLib/CentreScreen"
require "NEV_LiL6_Extra/Bullbar"

local Screen, SkinDraw, Menu, Util, Bullbar = NEVLib.CentreScreen, NEVLib.SkinDraw, NEVLib.Menu, NEVLib.Util, NEV_LiL6_Extra.Bullbar
local D = SkinDraw.new("NEV_LiL6_Extra", {})
local BUTTONS = 7                -- 屏幕原有的按钮数

local ShockButton = {}
NEV_LiL6_Extra.ShockButton = ShockButton

function ShockButton.button(panel)
    local v = panel.vehicle
    local why = Bullbar.blocked(v)
    local state = why == nil and "on" or (why == "off" or why == "power") and "off" or "warn"
    if why == "power" and Bullbar.isOn(v) then state = "on" end      -- 没上电时整块屏都暗着，这里照开关显示
    local tip = why == "off" and "IGUI_NEV_Extra_ShockOffTip" or why == "bar" and "IGUI_NEV_Extra_ShockBarTip"
        or why == "charge" and "IGUI_NEV_Extra_ShockChargeTip" or "IGUI_NEV_Extra_ShockOnTip"
    return { icon = "shock", color = panel.nevSkin.palette.STATE[state], label = Util.text("IGUI_NEV_Extra_Shock"), tip = tip, state = state,
             action = function() Menu.run(panel.character, Bullbar.TOGGLE, v) end }
end

local drawDock = Screen.drawDock
function Screen.drawDock(self, s)
    if not Bullbar.isCar(self.vehicle) then return drawDock(self, s) end
    local g = self.nevSkin
    local x, w = g.DOCK.x, (g.W - 2 * g.DOCK.x) / (BUTTONS + 1)
    -- 让原来的底栏以为屏幕左边窄了一格，按钮自己会排到剩下的地方
    self.nevSkin = setmetatable({ DOCK = { x = x + w, y = g.DOCK.y, k = g.DOCK.k }, W = g.W + w }, { __index = g })
    local ok, err = pcall(drawDock, self, s)
    self.nevSkin = g
    if not ok then error(err, 0) end
    -- 原来的按钮这次写没写名字，跟着它；写了名字时提示里就不再带名字
    local last = self.nevHits[#self.nevHits]
    local labels = last and last.tip and last.tip() == Util.text("IGUI_NEV_Cockpit_MoreTip")
    D.dock(self, s, { ShockButton.button(self) }, x, w, g.DOCK.y, g.H, labels and g.DOCK.k or 0)
end

return ShockButton

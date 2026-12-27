-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib：原版暖风窗口（ISVehicleACUI）只在引擎运转或钥匙插着时放开开关按钮（ISVehicleACUI:updateButtons，
-- 42.21 :60-73）。我们的车上电就能开暖风，露营也算（docs/design/cabin.md 第 3 节），而露营的车两样都没有，按钮会一直是灰的；
-- 所以先走原版规则，再给已上电的我们的车放开按钮。别的车照原版。温度旋钮原版本来就不拦；
-- 服务器的 toggleHeater 也不查钥匙，改完用 transmitPartModData 发给所有人，联机各端看到的一致。
require "Vehicles/ISUI/ISVehicleACUI"
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Battery"

local Util, Registry, Battery = NEVLib.Util, NEVLib.Registry, NEVLib.Battery

local HeaterUI = {}
NEVLib.HeaterUI = HeaterUI

function HeaterUI.unlocks(vehicle)
    return vehicle ~= nil and Registry.isNEV(vehicle) and Battery.isPowered(vehicle)
end

local unlock = Util.guard("heaterUI", function(window)
    if not (window.ok and HeaterUI.unlocks(window.vehicle)) then return end
    window.ok:setEnable(true)
    window.ok:setTooltip(nil)
end)

if ISVehicleACUI and ISVehicleACUI.updateButtons then
    local origUpdateButtons = ISVehicleACUI.updateButtons
    function ISVehicleACUI:updateButtons(...)
        local a, b, c = origUpdateButtons(self, ...)
        unlock(self)
        return a, b, c
    end
end

return HeaterUI

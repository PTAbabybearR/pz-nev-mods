-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 在指定的一格放一辆车，车头正对指定方向。只管放，不管该不该放、放什么配置。
-- 单机和服务器都从这里放；客户端不调。
NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local PlaceCar = {}
NEV_LiL6_Extra.PlaceCar = PlaceCar

-- 返回车；放不了时返回 nil 和原因
function PlaceCar.at(script, x, y, z, dir)
    local sq = getCell():getGridSquare(x, y, z)
    if not sq then return nil, "notLoaded" end
    if sq:isVehicleIntersecting() then return nil, "occupied" end
    -- addVehicle 在服务器上什么都不做，服务器只能用这个
    local v = addVehicleDebug(script, dir, 0, sq)
    -- 位置不行时它照样返回车，只是没进世界
    if not v or not v:getSquare() then return nil, "refused" end
    -- 它给的车头会随机歪十来度，摆正
    v:setAngles(0, dir:toAngleDegrees() + 180, 0)
    return v
end

return PlaceCar

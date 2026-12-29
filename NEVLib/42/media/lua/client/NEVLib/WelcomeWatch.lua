-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 主动迎宾的客户端部分：借 Nearby 的定时扫描，看本机玩家是不是从远处走近一辆带迎宾的车。
-- 走远过才算走近：刚下车、刚锁好车、刚读档站在车旁都不触发。
require "NEVLib/Nearby"
require "NEVLib/Welcome"

local Nearby, Welcome, Net, Util = NEVLib.Nearby, NEVLib.Welcome, NEVLib.Net, NEVLib.Util
local Watch = {}
NEVLib.WelcomeWatch = Watch

Watch.NEAR, Watch.AWAY = 4, 9

local away = setmetatable({}, { __mode = "k" })

function Watch.scan(list, player)
    local onFoot = not player:isDead() and player:getVehicle() == nil
    for _, v in ipairs(list) do
        local cfg = Nearby.cfg(v)
        if cfg and cfg.welcome then
            -- 扫描已经知道哪些车在 Nearby.NEAR 格以外，那些一定比 AWAY 远，不用再逐台算距离
            local d = Nearby.near(v) and Util.dist(player:getX(), player:getY(), v:getX(), v:getY())
            if not d or d >= Watch.AWAY then
                away[v] = true
            elseif d <= Watch.NEAR and away[v] then
                away[v] = nil
                if onFoot and Welcome.allowed(v, player) then Net.run("welcome", v, nil, player) end
            end
        end
    end
end
Nearby.onScan(Util.guardKeep("welcomeWatch", Watch.scan))

-- 服务器上的玩家位置比客户端晚一点，跑着靠近时可能被判太远：这次不算触发过，下次扫描再试
function Watch.refused(vehicle) away[vehicle] = true end

function Watch.reset()                 -- 测试用
    away = setmetatable({}, { __mode = "k" })
end

return Watch

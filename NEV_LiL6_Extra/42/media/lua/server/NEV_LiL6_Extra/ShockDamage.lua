-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 电一下僵尸：扣血，血量归零就死，击杀算驾驶员的。只管扣血，不管该不该电。
-- 单机和服务器都从这里扣；客户端不扣。联机时僵尸归离它近的客户端管，它每报一次，服务器的血量就被它那边的盖掉，扣了也白扣。
-- 所以服务器只在僵尸身上记一共电掉多少，够了就当场判死；死亡以服务器为准，由它广播。
NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local ShockDamage = {}
NEV_LiL6_Extra.ShockDamage = ShockDamage

local TAKEN = "nevExtraShockTaken"

-- 扣这一下，够死了返回 true
local function enough(zombie, amount)
    if not isServer() then
        zombie:applyDamage(amount)
        return zombie:getHealth() <= 0
    end
    local md = zombie:getModData()
    local taken = (md[TAKEN] or 0) + amount
    local dead = zombie:getHealth() <= taken
    md[TAKEN] = not dead and taken or nil      -- 死了就清掉，不带进尸体
    return dead
end

-- 这一下电死了返回 true
function ShockDamage.hit(zombie, amount, driver)
    if zombie:isDead() then return false end
    if driver then zombie:setAttackedBy(driver) end
    if not enough(zombie, amount) then return false end
    if driver then
        driver:setZombieKills(driver:getZombieKills() + 1)
        -- 驾驶员自己那边要另外通知，不然角色面板上的击杀数不涨
        if isServer() then driver:sendObjectChange(IsoObjectChange.ADD_ZOMBIE_KILL) end
    end
    if isServer() or not driver then
        zombie:die()          -- 变成尸体，服务器随即告诉每个客户端
    else
        zombie:Kill(driver)   -- 单机由游戏自己放倒地动作，再变成尸体
    end
    return true
end

-- 动物：要走 setHealth，服务器才会马上告诉客户端；不会死的动物它自己会挡掉。死了由游戏变成尸体
function ShockDamage.hitAnimal(animal, amount)
    if animal:isDead() then return false end
    animal:setHealth(math.max(0, animal:getHealth() - amount))
    return animal:isDead()
end

return ShockDamage

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 护杠该不该电这个目标。真人玩家和底层是玩家的 NPC 一律不电；僵尸和动物先问下面登记的别家 mod，没人认领就电。
require "NEVLib/Util"

local Util = NEVLib.Util
NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local Friends = {}
NEV_LiL6_Extra.Friends = Friends

-- 每个适配的 mod 一个函数，true 是友方，false 是敌方，nil 是「不是我的」。分不清敌友的回 true：宁可漏电，也不误伤。
-- 某个函数出错就停用它并记一行日志，它的 NPC 从此当普通僵尸或动物。
Friends.zombies, Friends.animals = {}, {}

function Friends.register(kind, name, fn)
    local list = kind == "animal" and Friends.animals or Friends.zombies
    list[#list + 1] = Util.guard("extraFriends:" .. name, fn)
end

-- Bandits 的 NPC 是僵尸。服务器上僵尸身上没有它的数据，要查它自己的表；单机看僵尸身上的
Friends.register("zombie", "Bandits", function(zombie)
    local brain
    if isServer() then
        if not GetBanditClusterData or not BanditUtils then return nil end
        local id = BanditUtils.GetZombieID(zombie)
        brain = GetBanditClusterData(id)[id]
        if brain == nil then return nil end
    else
        if not zombie:getVariableBoolean("Bandit") then return nil end
        brain = zombie:getModData().brain
        if type(brain) ~= "table" then return true end
    end
    if brain.loyal or brain.recruited then return true end
    if brain.program and brain.program.stage == "Surrender" then return true end
    return not (brain.hostile or brain.hostileP)
end)

-- CompanionDogs 的狗是动物，认了主人的才是伙伴，野狗照电
Friends.register("animal", "CompanionDogs", function(animal)
    local data = animal:getModData().CompanionDogs
    if type(data) ~= "table" then return nil end
    return data.companion == true
end)

local function verdict(list, target)
    for _, fn in ipairs(list) do
        local v = fn(target)
        if v ~= nil then return v end
    end
    return false
end

-- 该电的回 "zombie" 或 "animal"，不该电的回 nil。尸体不在此列；被人拖着走的尸体在游戏里是僵尸，单独排除
function Friends.shockable(target)
    if instanceof(target, "IsoZombie") then
        if target:isDead() or target:isReanimatedForGrappleOnly() or verdict(Friends.zombies, target) then return nil end
        return "zombie"
    end
    if instanceof(target, "IsoAnimal") then
        if target:isDead() or verdict(Friends.animals, target) then return nil end
        return "animal"
    end
    return nil
end

return Friends

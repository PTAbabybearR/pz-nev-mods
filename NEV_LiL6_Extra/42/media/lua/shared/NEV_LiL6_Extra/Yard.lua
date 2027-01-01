-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 变电站院子里两样和别处不同的东西：砸一格就整扇消失的坏门、焊枪拆不掉的围栏。
-- 只在这个存档真的放过车以后才生效：没放的存档（院子里有玩家的家）一切照旧。
require "NEVLib/Util"
require "TimedActions/ISDestroyStuffAction"
require "Moveables/ISMoveableSpriteProps"

NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local Yard = {}
NEV_LiL6_Extra.Yard = Yard
local Util = NEVLib.Util

-- 存档里的账本，服务器写，联机时发给客户端一份。state："go" 放，"blocked" 永远不放，nil 还没定
Yard.LEDGER = "NEV_LiL6_Extra_Substation"
-- 院子里的格子；围栏画在格子的西边和北边，所以东、南两侧的围栏落在外面一格
Yard.X1, Yard.Y1, Yard.X2, Yard.Y2 = 7150, 12497, 7225, 12572
Yard.FENCE_X2, Yard.FENCE_Y2 = 7228, 12573
Yard.GATE_X, Yard.GATE_Y1, Yard.GATE_Y2 = 7228, 12561, 12564
Yard.GATE_TILE = "fencing_nev_lil6_extra_01_"
Yard.FENCE_TILE = "fencing_01_"

function Yard.ledger() return ModData.getOrCreate(Yard.LEDGER) end

local function spriteName(obj)
    local sprite = obj and obj.getSprite and obj:getSprite()
    return sprite and sprite:getName() or nil
end

local function starts(name, prefix) return name ~= nil and string.sub(name, 1, #prefix) == prefix end

function Yard.isGate(obj) return starts(spriteName(obj), Yard.GATE_TILE) end

function Yard.isFence(obj)
    if not starts(spriteName(obj), Yard.FENCE_TILE) then return false end
    local sq = obj:getSquare()
    if not sq or sq:getZ() ~= 0 then return false end
    local x, y = sq:getX(), sq:getY()
    return x >= Yard.X1 and x <= Yard.FENCE_X2 and y >= Yard.Y1 and y <= Yard.FENCE_Y2
end

-- 还立着的门扇
function Yard.gatePieces()
    local list = {}
    for y = Yard.GATE_Y1, Yard.GATE_Y2 do
        local sq = getCell():getGridSquare(Yard.GATE_X, y, 0)
        local objs = sq and sq:getObjects()
        for i = 0, objs and objs:size() - 1 or -1 do
            if Yard.isGate(objs:get(i)) then list[#list + 1] = objs:get(i) end
        end
    end
    return list
end

-- 大锤砸掉一格，其余的跟着消失。联机时这一步只在服务器上跑
function Yard.wrapDestroy(cls)
    if type(cls) ~= "table" or cls.nevYardWrapped then return false end
    cls.nevYardWrapped = true
    local orig = cls.complete
    cls.complete = function(self, ...)
        local gate = Yard.isGate(self.item)
        local done = orig(self, ...)
        if gate and done and not isClient() then
            for _, piece in ipairs(Yard.gatePieces()) do piece:getSquare():transmitRemoveItemFromSquare(piece) end
            Util.log("SUBSTATION", { event = "gateSmashed" })
        end
        return done
    end
    return true
end

-- 光标、右键菜单和服务器执行拆除时，都问这一个函数能不能拆
function Yard.wrapScrap(cls)
    if type(cls) ~= "table" or cls.nevYardWrapped then return false end
    cls.nevYardWrapped = true
    local orig = cls.canScrapObjectInternal
    cls.canScrapObjectInternal = function(self, result, object, ...)
        if object and Yard.isFence(object) and Yard.ledger().state == "go" then return false end
        return orig(self, result, object, ...)
    end
    return true
end

Yard.wrapDestroy(ISDestroyStuffAction)
Yard.wrapScrap(ISMoveableSpriteProps)

-- 客户端没有账本，进游戏时要一份；服务器定下来那一刻也会发
if isClient() then
    Events.OnReceiveGlobalModData.Add(Util.guard("substationLedger", function(key, data)
        if key == Yard.LEDGER and data then ModData.add(key, data) end
    end))
    Events.OnInitGlobalModData.Add(Util.guard("substationAsk", function() ModData.request(Yard.LEDGER) end))
end

return Yard

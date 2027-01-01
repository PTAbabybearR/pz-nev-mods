-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 值班小屋里的故事现场：雷的尸体（工牌、油漆笔和红发绳在他身上）、身边的大锤、铁皮柜里的便条和旧地图。
-- 小屋的门布置时设成不锁。只管放，放不放、放没放过由 Substation 记账。
require "NEVLib/Util"

NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local Story = {}
NEV_LiL6_Extra.Story = Story

-- 尸体躺在离门最远的空地上，贴着北墙的大空调，头朝里（西）、脚朝门。再往西是机器。
-- 按这个朝向，身子从落点往西 0.7 格、往东 1.2 格、往北 0.3 格、往南 0.6 格；往南最远的是头边的手，腿只到 0.35 格
Story.BODY = { x = 7168, y = 12567, dx = 0.8, dy = 0.32, angle = 0 }
-- 大锤挨着他的腿，在靠门的一侧，和身子平行。锤子长 1.04 格，落点是正中；angle 是角度，0 是锤头朝东。
-- 再往南或往西会被货架挡住；方向不写死的话游戏会随机转，可能压到他
Story.HAMMER = { x = 7169, y = 12567, dx = 0.75, dy = 0.78, angle = 0 }
Story.DOOR = { x = 7173, y = 12569 }
Story.LOCKER = { x = 7172, y = 12570, tile = "furniture_storage_02_2" }
Story.LOCKER_FRONT = { x = 7172, y = 12569 }
Story.TRIES = 40           -- 游戏随机给尸体定男女，抽到男的为止

-- 某格上某种家具的容器
function Story.boxAt(sq, tile)
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        local sprite, box = obj:getSprite(), obj:getContainer()
        if box and sprite and sprite:getName() == tile then return box end
    end
    return nil
end

-- 放进铁皮柜；柜子没了就放在柜子前的地上，dx、dy 是格子里的位置。先用 lockerLoaded 确认两格都加载了
function Story.toLocker(square, item, dx, dy)
    local spot, front = Story.LOCKER, Story.LOCKER_FRONT
    local box = Story.boxAt(square(spot.x, spot.y), spot.tile)
    if box then
        box:AddItem(item)
        if isServer() then sendAddItemToContainer(box, item) end
        return "locker"
    end
    square(front.x, front.y):AddWorldInventoryItem(item, dx, dy, 0)
    return "floor"
end

function Story.lockerLoaded(square)
    return square(Story.LOCKER.x, Story.LOCKER.y) ~= nil and square(Story.LOCKER_FRONT.x, Story.LOCKER_FRONT.y) ~= nil
end

local function dress(body, fullType, change)
    local item = instanceItem(fullType)
    if change then
        change(item:getVisual())
        item:synchWithVisual()
    end
    body:getContainer():AddItem(item)
    body:getWornItems():setItem(item:getBodyLocation(), item)
end

local function manCorpse(sq)
    for _ = 1, Story.TRIES do
        local body = createRandomDeadBody(sq, 0)
        if not body:isFemale() then return body end
        sq:removeCorpse(body, true)      -- 还没告诉客户端，本地拿掉就行
    end
    error("no male corpse")
end

-- 白人男性，短棕发带点灰（游戏的头发只有一个颜色，做不出单独的灰鬓角），淡蓝衬衫、深灰工装裤、棕靴
local function placeBody(sq)
    local spot = Story.BODY
    local body = manCorpse(sq)
    local look = body:getHumanVisual()
    look:setSkinTextureIndex(0)
    look:setHairModel("Short")
    look:setBeardModel("")
    local hair = ImmutableColor.new(0.36, 0.29, 0.24, 1)
    look:setBeardColor(hair)      -- 要在发色前面：胡子没颜色时，setHairColor 会去复制原来的发色，原来没有就报错
    look:setHairColor(hair)
    body:getWornItems():clear()
    body:getContainer():clear()
    dress(body, "Base.Shirt_Workman", function(v) v:setBaseTexture(2) end)
    dress(body, "Base.Trousers_DefaultTEXTURE_TINT", function(v) v:setTint(ImmutableColor.new(0.27, 0.28, 0.30, 1)) end)
    dress(body, "Base.Shoes_WorkBoots", function(v) v:setBaseTexture(1) end)
    body:getContainer():AddItem("NEV_LiL6_Extra.RayBadge")
    body:getContainer():AddItem("NEV_LiL6_Extra.PaintMarker")
    body:getContainer():AddItem("NEV_LiL6_Extra.RedHairTie")
    body:getContainer():setExplored(true)      -- 不然第一次翻看时游戏会再随机塞东西
    body:setX(spot.x + spot.dx)
    body:setY(spot.y + spot.dy)
    body:setForwardDirectionAngle(spot.angle)
    if isServer() then sendCorpse(body) end
end

-- 以下几步返回 true 或做不了的原因

-- 游戏造门时随机上锁。大锤和钥匙都在屋里，锁着就得先破门，所以布置时打开一次；玩家以后自己锁上的不管
function Story.unlockDoor(square)
    local sq = square(Story.DOOR.x, Story.DOOR.y)
    if not sq then return "notLoaded" end
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local door = objs:get(i)
        if instanceof(door, "IsoDoor") then
            door:setLockedByKey(false)       -- 两种锁一起清掉
            if isServer() then door:sync() end      -- 服务器上改锁不会自动告诉客户端
        end
    end
    return true
end

function Story.hammer(square)
    local spot = Story.HAMMER
    local sq = square(spot.x, spot.y)
    if not sq then return "notLoaded" end
    local item = instanceItem("Base.Sledgehammer")
    item:setWorldZRotation(spot.angle)       -- 放下之前设好，才会跟着一起存档、发给客户端
    sq:AddWorldInventoryItem(item, spot.dx, spot.dy, 0)
    item:getWorldItem():setIgnoreRemoveSandbox(true)     -- 服务器定时清地面物品时留着它
    return true
end

function Story.place(square)
    local floor = square(Story.BODY.x, Story.BODY.y)
    if not floor or not Story.lockerLoaded(square) then return "notLoaded" end
    Story.toLocker(square, instanceItem("NEV_LiL6_Extra.MaggieNote"), 0.2, 0.2)
    Story.toLocker(square, instanceItem("NEV_LiL6_Extra.OldMap"), 0.8, 0.2)
    placeBody(floor)
    return true
end

return Story

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: a heavy part uninstalled from an NEV (the range extender, tagged
-- base:heavyitem like the vanilla generator) is carried in both hands, as
-- vanilla does when a generator is picked up. Vanilla's uninstall action puts
-- every part into the main inventory regardless of the tag
-- (ISUninstallVehiclePart.complete), which would leave 25 kg in a 14 kg backpack.
--
-- Equipping queues vanilla timed actions (ISInventoryPaneContextMenu.
-- equipHeavyItem, a client function); single player only: on a
-- dedicated server the part stays in the inventory as in vanilla.
-- Picking one up from the floor works in both (see pickUpOnServer below).
require "NEVLib/Util"
require "NEVLib/Registry"
require "Vehicles/TimedActions/ISUninstallVehiclePart"
require "TimedActions/ISEquipHeavyItem"

local Util, Registry = NEVLib.Util, NEVLib.Registry
local HeavyParts = {}
NEVLib.HeavyParts = HeavyParts

-- Called after the vanilla uninstall finished. Returns true when the item
-- is now being equipped in both hands.
function HeavyParts.afterUninstall(vehicle, item, chr)
    if not vehicle or not item or not chr or not Registry.isNEV(vehicle) then return false end
    if not item:hasTag(ItemTag.HEAVY_ITEM) then return false end
    if not chr:getInventory():contains(item) then return false end -- dropped on the floor: vanilla
    local menu = ISInventoryPaneContextMenu
    if not menu or not menu.equipHeavyItem then return false end
    menu.equipHeavyItem(chr, item)
    Util.log("PART", { event = "heavyEquipped", item = item:getFullType() })
    return true
end

local afterGuarded = Util.guard("heavyParts", HeavyParts.afterUninstall)

local origComplete = ISUninstallVehiclePart.complete
function ISUninstallVehiclePart:complete()
    local item = self.part and self.part:getInventoryItem()
    local r = origComplete(self)
    if item and self.part:getInventoryItem() == nil then afterGuarded(self.vehicle, item, self.character) end
    return r
end

-- 从地上抱起重物时，原版 ISEquipHeavyItem:complete 只把物品放到身上，不清地上那个物件：背包窗口一刷新
-- （ISInventoryPage 把附近地上物件里的物品重新放进地面容器），零件就从手里回到地上；装到车上以后地上也还留着一份。
-- 所以抱稳以后把地上那个物件清掉。只管核心库认得的动力电池和增程器，原版和别的 mod 的重物不碰；只在单机做。
local function isOurs(item)
    local t = item:getFullType()
    return Registry.batteryItemKWh(t) ~= nil or t == "NEVLib.RangeExtender"
end

function HeavyParts.afterPickUp(item, chr)
    if (isClient and isClient()) or (isServer and isServer()) then return false end
    if not item or not chr or not isOurs(item) then return false end
    local world = item:getWorldItem()
    local sq = world and world:getSquare()
    -- 物品确实在身上、在手里才清；否则地上那份可能就是唯一的一份
    if not sq or not chr:getInventory():contains(item) or chr:getPrimaryHandItem() ~= item then return false end
    -- 写法照原版单机拾取：client/TimedActions/ISGrabItemAction.lua 的 transferItem（For SP only）
    sq:transmitRemoveItemFromSquare(world)
    world:removeFromWorld()
    world:removeFromSquare()
    world:setSquare(nil)
    item:setWorldItem(nil)
    ISInventoryPage.renderDirty = true
    return true
end

-- 联机时从地上抱起，complete 在服务器上做，而且服务器不调 Lua 的 isValid（zombie/core/NetTimedAction.isValid 恒为假、
-- perform 直接调 complete）。服务器还原动作参数时把地上的物品放进一个临时的地面列表，不给物品记容器
-- （zombie/network/fields/ContainerID.collectFloorItems），原版 complete 第 62、63 行取容器得到空值报错，动作作废。
-- 这时按原版拖进背包时从地上拿的写法（shared/TimedActions/ISTransferAction.lua 的 transferItem 里 floor 那一支）
-- 移走地上那个物件，再照原版 complete 放到身上、双手拿着、下发装备。
--
-- 两人同时去抱同一件时，服务器给两个动作的是同一个物品对象；先做完的人把它放进自己背包，后做完的人那时看到的是
-- 「有容器」，若交给原版就会从前一个人背包里拿走。所以在服务器构造动作时就记下它是从地上抱、当时是哪个地上物件，
-- 完成时只认这个记录：那个物件已不在地上、或零件已经进了别的容器，都算别人先拿走了，动作作废。
--
-- 原版够不够得着、安全屋许不许搜刮这两项检查只在客户端（client/ISUI/ISInventoryPage.lua 列地面格子那段），
-- 服务器既不调 isValid 也不查，所以这条路按总纲「服务器核对距离和权限」自己查，不通过就作废，零件留在地上。

-- 玩家站的格子够得着零件所在的格、这一格允许搜刮。写法照原版 ISInventoryPage.lua 列地面格子那段：
-- 同一格放行，否则要 canReachTo（只认相邻格，隔墙不算），再查 SafeHouse.isSafehouseAllowLoot(格子, 玩家)
local function canLootFloorOnServer(chr, sq)
    local here = chr.getCurrentSquare and chr:getCurrentSquare()
    if not here or not sq or here:getZ() ~= sq:getZ() then return false end
    if here ~= sq and not here:canReachTo(sq) then return false end
    if SafeHouse and SafeHouse.isSafehouseAllowLoot and not SafeHouse.isSafehouseAllowLoot(sq, chr) then return false end
    return true
end

-- 构造动作时调用：是从地上抱核心库零件就返回当时的地上物件，否则返回 nil
function HeavyParts.floorWorldOnServer(item)
    if not (isServer and isServer()) then return nil end
    if not item or not isOurs(item) or item:getContainer() then return nil end
    local world = item:getWorldItem()
    if world and world:getSquare() then return world end
    return nil
end

-- 返回 nil 表示不归这里管，交给原版；只管核心库认得的两种零件，原版和别的 mod 的重物照旧。
-- floorWorld 是构造动作时记下的地上物件；没记下（构造时已经有容器，如从后备箱抱）且现在有容器的，走原版。
function HeavyParts.pickUpOnServer(item, chr, floorWorld)
    if not (isServer and isServer()) then return nil end
    if not item or not chr or not isOurs(item) then return nil end
    if not floorWorld then
        if item:getContainer() then return nil end
        floorWorld = item:getWorldItem()
    end
    -- 别人先拿走了：零件已进了别的容器、已不挂在这个地上物件上，或地上已没有这个物件。动作作废，不凭空多出一件
    if item:getContainer() or item:getWorldItem() ~= floorWorld then return false end
    local sq = floorWorld and floorWorld:getSquare()
    if not sq or not sq:getWorldObjects():contains(floorWorld) then return false end
    if not canLootFloorOnServer(chr, sq) then return false end
    forceDropHeavyItems(chr)
    sq:transmitRemoveItemFromSquare(floorWorld)
    sq:removeWorldObject(floorWorld)
    item:setWorldItem(nil)
    local inv = chr:getInventory()
    inv:AddItem(item)
    sendAddItemToContainer(inv, item)
    chr:setPrimaryHandItem(item)
    chr:setSecondaryHandItem(item)
    sendEquip(chr)
    Util.log("PART", { event = "heavyPickedUpServer", item = item:getFullType() })
    return true
end

local pickUpGuarded = Util.guard("heavyPickUp", HeavyParts.afterPickUp)
local serverPickUpGuarded = Util.guard("heavyPickUpServer", HeavyParts.pickUpOnServer)
local floorWorldGuarded = Util.guard("heavyPickUpFloor", HeavyParts.floorWorldOnServer)

local origNew = ISEquipHeavyItem.new
function ISEquipHeavyItem:new(character, item)
    local o = origNew(self, character, item)
    if o then o.nevFloorWorld = floorWorldGuarded(item) end
    return o
end

local origPickUp = ISEquipHeavyItem.complete
function ISEquipHeavyItem:complete()
    local handled = serverPickUpGuarded(self.item, self.character, self.nevFloorWorld)
    if handled ~= nil then return handled end
    local r = origPickUp(self)
    pickUpGuarded(self.item, self.character)
    return r
end

return HeavyParts

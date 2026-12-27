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

local pickUpGuarded = Util.guard("heavyPickUp", HeavyParts.afterPickUp)

local origPickUp = ISEquipHeavyItem.complete
function ISEquipHeavyItem:complete()
    local r = origPickUp(self)
    pickUpGuarded(self.item, self.character)
    return r
end

return HeavyParts

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: infotainment screen. The screen
-- item sits in the vanilla "Radio" part, and the vanilla radio code turns the
-- part into a television that plays VHS tapes. What vanilla does not do:
-- its "take the media out when the radio is uninstalled" code is commented
-- out (Vehicles.UninstallComplete.Radio), and a re-install creates a fresh
-- DeviceData, so a tape left inside would be lost. Before an NEV screen is
-- uninstalled, the tape goes to the mechanic's inventory.
--
-- ISUninstallVehiclePart.complete runs where the action completes (single
-- player: here; multiplayer: the server), so this lives in shared/.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Config"
require "Vehicles/TimedActions/ISUninstallVehiclePart"
require "RadioCom/ISRadioAction"
require "TimedActions/ISDeviceBatteryAction"
require "TimedActions/ISDeviceMediaAction"

local Util, Registry = NEVLib.Util, NEVLib.Registry
local Screen = {}
NEVLib.Screen = Screen

Screen.PART_ID = "Radio"
-- 后排娱乐屏：车辆脚本里有这个零件的车才有。前后两块各有自己的开关、频道和带子，互不影响。
Screen.REAR_PART_ID = "NEVRearScreen"
Screen.PART_IDS = { Screen.PART_ID, Screen.REAR_PART_ID }

local function isScreen(part)
    local id = part:getId()
    return id == Screen.PART_ID or id == Screen.REAR_PART_ID
end

-- 这个座位的人用哪一块屏的零件编号；没有后排屏的车，后排返回 nil
function Screen.partIdFor(vehicle, seat)
    if seat <= 1 then return Screen.PART_ID end
    return vehicle:getPartById(Screen.REAR_PART_ID) and Screen.REAR_PART_ID or nil
end

-- 有后排屏的车：每个座位只能操作自己那块，后排屏还要通电。原版的窗口只看距离，
-- 开着窗口换座位或断电后，按钮照样能按，所以在动作里再查一遍。没有后排屏的车照原版。
function Screen.mayOperate(character, part)
    local vehicle = part:getVehicle()
    if not isScreen(part) or not vehicle or not Registry.isNEV(vehicle) then return true end
    if not vehicle:getPartById(Screen.REAR_PART_ID) then return true end
    if character:getVehicle() ~= vehicle then return false end
    if part:getId() == Screen.REAR_PART_ID and not NEVLib.Battery.isPowered(vehicle) then return false end
    return Screen.partIdFor(vehicle, vehicle:getSeat(character)) == part:getId()
end

local origRadioValid = ISRadioAction.isValid
function ISRadioAction:isValid()
    local dd = self.deviceData
    if self.character and dd and dd:isVehicleDevice() and not Screen.mayOperate(self.character, self.device) then
        return false
    end
    return origRadioValid(self)
end

-- 放带子、取带子：原版只传车所在的格子，两头都取那台车上的第一块屏，后排的带子会放进前排。
-- 有后排屏的车直接传选中的那块；不能操作的屏不给参数，动作就不成立。
local origParameter = ISDeviceBatteryAction.getDeviceDataParameter
function ISDeviceBatteryAction:getDeviceDataParameter(character, device, deviceType)
    if deviceType == "VehiclePart" and character and device and isScreen(device) then
        local vehicle = device:getVehicle()
        if vehicle and Registry.isNEV(vehicle) and vehicle:getPartById(Screen.REAR_PART_ID) then
            return Screen.mayOperate(character, device) and device or nil
        end
    end
    return origParameter(self, character, device, deviceType)
end

local origFromParameter = ISDeviceBatteryAction.getDeviceDataFromParameter
function ISDeviceBatteryAction:getDeviceDataFromParameter(character, parameter)
    if parameter and instanceof(parameter, "VehiclePart") then
        return isScreen(parameter) and Screen.mayOperate(character, parameter) and parameter:getDeviceData() or nil
    end
    return origFromParameter(self, character, parameter)
end

local origMediaValid = ISDeviceMediaAction.isValid
function ISDeviceMediaAction:isValid()
    local dd = self.deviceData
    if not dd then return false end
    if self.character and dd:isVehicleDevice() and not Screen.mayOperate(self.character, dd:getParent()) then return false end
    return origMediaValid(self)
end

-- Power while switched on, powered or not: 1/3 of a vanilla television's
-- generator load (screen area about 1/3: 15.7 in. against a ~27 in. CRT).
Screen.KW = Registry.VANILLA_TV_LOAD * Registry.VANILLA_LOAD_KW / 3

function Screen.drawKW(vehicle)
    local kw = 0
    for _, id in ipairs(Screen.PART_IDS) do
        local part = vehicle and vehicle:getPartById(id)
        local dd = part and part:getInventoryItem() and part:getDeviceData()
        if dd and dd:getIsTurnedOn() then kw = kw + Screen.KW end
    end
    return kw
end

-- Part update. Vanilla Vehicles.Update.Radio copies the item's device values
-- (needed: the radio swap below relies on it) and, with the engine off, takes a
-- fixed share of the battery per minute - meant for a 12 V battery, on a
-- 51 kWh traction battery ~0.15 kW (VehicleUtils.chargeBattery even adds
-- the delta twice). The screen's draw is Screen.KW in the battery update
-- instead, so the vanilla share is put back.
function Screen.update(vehicle, part, elapsedMinutes)
    local update = Vehicles and Vehicles.Update and Vehicles.Update.Radio
    if not update then return end
    local battery = Registry.isNEV(vehicle) and vehicle:getPartById("Battery")
    local item = battery and battery:getInventoryItem()
    local before = item and item:getCurrentUsesFloat()
    update(vehicle, part, elapsedMinutes)
    if before and item:getCurrentUsesFloat() ~= before then
        item:setUsedDelta(before)
        vehicle:transmitPartUsedDelta(battery)
    end
    -- 后排屏没通电不能用：断电后窗口还开着的人又把它打开时，在这里关掉
    if part:getId() == Screen.REAR_PART_ID and Registry.isNEV(vehicle) and not NEVLib.Battery.isPowered(vehicle) then
        NEVLib.Power.screenOff(vehicle, part)
    end
end

-- Takes the tape out of an NEV screen part into `container`. Returns true
-- when a tape was ejected.
function Screen.ejectTape(vehicle, part, container)
    if not vehicle or not part or not container then return false end
    if not isScreen(part) or not Registry.isNEV(vehicle) then return false end
    local dd = part:getDeviceData()
    if not dd or not dd:hasMedia() then return false end
    if dd:isPlayingMedia() then dd:StopPlayMedia() end
    dd:removeMediaItem(container)
    Util.log("SCREEN", { event = "tapeEjected", why = "uninstall" })
    return true
end

local ejectGuarded = Util.guard("screenEject", function(action)
    if Screen.ejectTape(action.vehicle, action.part, action.character and action.character:getInventory()) then
        if HaloTextHelper and action.character then
            HaloTextHelper.addText(action.character, Util.text("IGUI_NEV_ScreenTapeOut"))
        end
    end
end)

local origComplete = ISUninstallVehiclePart.complete
function ISUninstallVehiclePart:complete()
    ejectGuarded(self)
    return origComplete(self)
end

---------------------------------------------------------------------------
-- The screen is always the TV. An old save of a server that had the former sandbox switch "InfotainmentTV" off holds
-- a radio-only item (NEVLib.InfotainmentScreenRadio, "car radio": FM channels, no media) in the part; it is swapped
-- back to the TV screen. The item is what counts: vanilla Vehicles.Update.Radio copies the installed item's device
-- values onto the part on EVERY update ("kludge so pre-existing radios are updated"), so
-- changing the part's DeviceData alone would be undone at once. Applied whenever the vehicle
-- enters the world (part lua "init") and after an install.
---------------------------------------------------------------------------

Screen.TV_ITEM = "NEVLib.InfotainmentScreen"
Screen.RADIO_ITEM = "NEVLib.InfotainmentScreenRadio"

-- Copy the device values vanilla copies (Vehicles.InstallComplete.Radio) so
-- the window is right before the next part update does it anyway.
local function copyDevice(dd, src)
    dd:setIsTelevision(src:getIsTelevision())
    dd:setMinChannelRange(src:getMinChannelRange())
    dd:setMaxChannelRange(src:getMaxChannelRange())
    dd:setMediaType(src:getMediaType())
    dd:generatePresets()
    dd:setRandomChannel()
end

-- Returns true when the installed item was swapped.
function Screen.apply(vehicle, part)
    if not part or not isScreen(part) or not Registry.isNEV(vehicle) then return false end
    -- part init runs on multiplayer clients too: the server swaps and sends
    -- the part (a client swapping on its own desynced it)
    if isClient and isClient() then return false end
    local item = part:getInventoryItem()
    if not item then return false end
    local have = item:getFullType()
    if have ~= Screen.RADIO_ITEM then return false end -- the TV already, or something else installed
    local want = Screen.TV_ITEM
    local dd = part:getDeviceData()
    local new = instanceItem(want)
    if not new then return false end
    new:setCondition(item:getCondition())
    part:setInventoryItem(new)
    if dd and new:getDeviceData() then copyDevice(dd, new:getDeviceData()) end
    vehicle:transmitPartItem(part)
    Util.log("SCREEN", { event = "swap", item = want })
    return true
end

-- part lua "init" of the screen part (every load / spawn): also lists the car with the loaded NEVs the part-update
-- kick walks (Parts.track; looked up at call time - Parts requires this file)
function Screen.init(vehicle, part)
    Screen.apply(vehicle, part)
    if NEVLib.Parts then NEVLib.Parts.track(vehicle) end
end

-- install "complete" of the screen part: vanilla first, then a car radio becomes the TV
function Screen.installComplete(vehicle, part)
    local vanilla = Vehicles and Vehicles.InstallComplete and Vehicles.InstallComplete.Radio
    if vanilla then vanilla(vehicle, part) end
    Screen.apply(vehicle, part)
end

return Screen

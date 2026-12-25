-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- Mechanics overlay for NEV_Cybertruck: images in media/ui/vehicles/mechanic overlay/nev_cybertruck_*.png.
-- GENERATED from the model; do not edit by hand.
require "Vehicles/ISUI/ISCarMechanicsOverlay"

local PREFIX = "nev_cybertruck_"
local car = { imgPrefix = PREFIX, x = 10, y = 0, PartList = {} }
ISCarMechanicsOverlay.CarList["Base.NEV_Cybertruck"] = car

-- The image of every part goes into this car's own PartList (vanilla draws
-- props.PartList[id] instead of the global entry, ISVehicleMechanics:928).
-- The global PartList only gets our hit rect: vanilla draws a part only when
-- a global entry exists and reads hit rects from it, so ids vanilla lacks get
-- an entry that draws nothing for other cars (a global TrunkDoor entry would draw trunk.png a second time on the
-- vanilla SUV).
local function add(part, img, x, y, x2, y2)
    car.PartList[part] = { img = img }
    local entry = ISCarMechanicsOverlay.PartList[part]
    if entry == nil then
        entry = { multipleImg = true, img = {}, vehicles = {} }
        ISCarMechanicsOverlay.PartList[part] = entry
    end
    entry.vehicles = entry.vehicles or {}
    entry.vehicles[PREFIX] = { x = x, y = y, x2 = x2, y2 = y2 }
end

-- A part of this car that vanilla's global PartList has an entry for is drawn for every car
-- (ISVehicleMechanics:919-944), with the global image unless the car's own PartList has an entry;
-- the parts this car does not draw get one that draws nothing. Only parts whose
-- global entry has no hit rect of its own (no click spot either); the list shows their condition.
local function hide(part)
    car.PartList[part] = { multipleImg = true, img = {} }
end

add("Battery", "battery", 30, 19, 69, 53)
add("BrakeFrontLeft", "brake_front_left", 22, 152, 54, 181)
add("BrakeFrontRight", "brake_front_right", 233, 152, 265, 181)
add("BrakeRearLeft", "brake_rear_left", 22, 387, 54, 416)
add("BrakeRearRight", "brake_rear_right", 233, 387, 265, 416)
add("DoorFrontLeft", "door_front_left", 68, 209, 78, 282)
add("DoorFrontRight", "door_front_right", 204, 209, 214, 282)
add("DoorRearLeft", "door_rear_left", 68, 281, 78, 347)
add("DoorRearRight", "door_rear_right", 204, 281, 214, 347)
add("Engine", "engine", 96, 21, 137, 52)
add("EngineDoor", "hood", 80, 118, 203, 128)
add("HeadlightLeft", "headlight_left", 68, 117, 78, 128)
add("HeadlightRight", "headlight_right", 204, 117, 214, 128)
add("NEVArmorWindowFrontLeft", "armor_window_front_left", 62, 224, 72, 282)
add("NEVArmorWindowFrontRight", "armor_window_front_right", 210, 224, 220, 282)
add("NEVArmorWindowRearLeft", "armor_window_rear_left", 62, 291, 72, 346)
add("NEVArmorWindowRearRight", "armor_window_rear_right", 210, 291, 220, 346)
add("NEVArmorWindshield", "armor_windshield", 78, 146, 204, 270)
add("NEVArmorWindshieldRear", "armor_windshield_rear", 88, 265, 194, 349)
add("NEVBullbarFront", "bullbar_front", 90, 108, 193, 117)
add("NEVBullbarRear", "bullbar_rear", 90, 483, 193, 492)
add("NEVFrunk", "frunk", 87, 128, 195, 146)
add("NEVRoofRack", "roofrack", 94, 270, 189, 366)
add("NEVTireGuardFrontLeft", "tire_guard_front_left", 13, 228, 60, 234)
add("NEVTireGuardFrontRight", "tire_guard_front_right", 224, 228, 271, 234)
add("NEVTireGuardRearLeft", "tire_guard_rear_left", 13, 463, 60, 469)
add("NEVTireGuardRearRight", "tire_guard_rear_right", 224, 463, 271, 469)
add("SuspensionFrontLeft", "suspension_front_left", 29, 110, 44, 139)
add("SuspensionFrontRight", "suspension_front_right", 240, 110, 255, 139)
add("SuspensionRearLeft", "suspension_rear_left", 29, 345, 44, 374)
add("SuspensionRearRight", "suspension_rear_right", 240, 345, 255, 374)
add("TireFrontLeft", "wheel_front_left", 21, 193, 52, 224)
add("TireFrontRight", "wheel_front_right", 232, 193, 263, 224)
add("TireRearLeft", "wheel_rear_left", 21, 428, 52, 459)
add("TireRearRight", "wheel_rear_right", 232, 428, 263, 459)
add("TrunkDoor", "trunk", 81, 467, 202, 478)
add("WindowFrontLeft", "window_front_left", 76, 224, 86, 282)
add("WindowFrontRight", "window_front_right", 196, 224, 206, 282)
add("WindowRearLeft", "window_rear_left", 76, 291, 86, 346)
add("WindowRearRight", "window_rear_right", 196, 291, 206, 346)
add("Windshield", "window_windshield", 88, 155, 195, 263)
add("WindshieldRear", "window_rear_windshield", 97, 274, 186, 342)
hide("TruckBed")

-- these parts are drawn only while installed. Vanilla draws a part that has an install table
-- and no item in the zero-condition colour, blinking (ISVehicleMechanics:923-939); for them the car's
-- PartList entry is swapped, each frame before the overlay is drawn, for one that draws nothing while
-- the part has no item. The hit rect stays in the global entry (isMouseOverPart reads it, :977-999),
-- so the empty spot still clicks for installing (every part keeps a click spot).
require "Vehicles/ISUI/ISVehicleMechanics"
local INSTALLED_ONLY = {
    NEVTireGuardFrontLeft = car.PartList["NEVTireGuardFrontLeft"],
    NEVTireGuardFrontRight = car.PartList["NEVTireGuardFrontRight"],
    NEVTireGuardRearLeft = car.PartList["NEVTireGuardRearLeft"],
    NEVTireGuardRearRight = car.PartList["NEVTireGuardRearRight"],
}
local NOTHING = { multipleImg = true, img = {} }
local renderCarOverlay = ISVehicleMechanics.renderCarOverlay
function ISVehicleMechanics:renderCarOverlay(...)
    local v = self.vehicle
    local s = v and v:getScript()
    local name = v and v:getScriptName()
    if s and s:getCarMechanicsOverlay() then name = s:getCarMechanicsOverlay() end
    if name and ISCarMechanicsOverlay.CarList[name] == car then
        for id, draw in pairs(INSTALLED_ONLY) do
            local part = v:getPartById(id)
            car.PartList[id] = (part and part:getInventoryItem()) and draw or NOTHING
        end
    end
    return renderCarOverlay(self, ...)
end

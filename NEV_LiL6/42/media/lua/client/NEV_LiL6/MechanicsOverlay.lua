-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- Mechanics overlay for NEV_LiL6: images in media/ui/vehicles/mechanic overlay/nev_lil6_*.png.
-- Images and rects belong to the car model (53 parts): change them together.
require "Vehicles/ISUI/ISCarMechanicsOverlay"

local PREFIX = "nev_lil6_"
local car = { imgPrefix = PREFIX, x = 10, y = 0, PartList = {} }
ISCarMechanicsOverlay.CarList["Base.NEV_LiL6"] = car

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
add("BrakeFrontLeft", "brake_front_left", 22, 171, 54, 200)
add("BrakeFrontRight", "brake_front_right", 233, 171, 265, 200)
add("BrakeRearLeft", "brake_rear_left", 22, 387, 54, 416)
add("BrakeRearRight", "brake_rear_right", 233, 387, 265, 416)
add("DoorFrontLeft", "door_front_left", 64, 227, 74, 312)
add("DoorFrontRight", "door_front_right", 208, 227, 218, 312)
add("DoorRearLeft", "door_rear_left", 64, 310, 74, 393)
add("DoorRearRight", "door_rear_right", 208, 310, 218, 393)
add("Engine", "engine", 96, 21, 137, 52)
add("EngineDoor", "hood", 89, 122, 194, 198)
add("GasTank", "gastank", 30, 548, 75, 579)
add("HeadlightLeft", "headlight_left", 76, 134, 88, 142)
add("HeadlightRight", "headlight_right", 195, 134, 207, 142)
add("NEVArmorWindowFrontLeft", "armor_window_front_left", 58, 248, 68, 315)
add("NEVArmorWindowFrontRight", "armor_window_front_right", 214, 248, 224, 315)
add("NEVArmorWindowRearLeft", "armor_window_rear_left", 58, 315, 68, 390)
add("NEVArmorWindowRearRight", "armor_window_rear_right", 214, 315, 224, 390)
add("NEVArmorWindshield", "armor_windshield", 76, 198, 206, 287)
add("NEVArmorWindshieldRear", "armor_windshield_rear", 84, 433, 198, 469)
add("NEVBullbarFront", "bullbar_front", 87, 107, 196, 117)
add("NEVBullbarRear", "bullbar_rear", 87, 483, 196, 493)
add("NEVFridge", "fridge", 217, 19, 250, 54)
add("NEVRangeExtender", "range_extender", 155, 19, 198, 53)
add("NEVRoofRack", "roofrack", 99, 286, 184, 432)
add("SuspensionFrontLeft", "suspension_front_left", 29, 129, 44, 158)
add("SuspensionFrontRight", "suspension_front_right", 240, 129, 255, 158)
add("SuspensionRearLeft", "suspension_rear_left", 29, 345, 44, 374)
add("SuspensionRearRight", "suspension_rear_right", 240, 345, 255, 374)
add("TireFrontLeft", "wheel_front_left", 21, 212, 52, 243)
add("TireFrontRight", "wheel_front_right", 232, 212, 263, 243)
add("TireRearLeft", "wheel_rear_left", 21, 428, 52, 459)
add("TireRearRight", "wheel_rear_right", 232, 428, 263, 459)
add("TrunkDoor", "trunk", 89, 469, 194, 484)
add("WindowFrontLeft", "window_front_left", 72, 248, 82, 315)
add("WindowFrontRight", "window_front_right", 200, 248, 210, 315)
add("WindowRearLeft", "window_rear_left", 72, 315, 82, 390)
add("WindowRearRight", "window_rear_right", 200, 315, 210, 390)
add("Windshield", "window_windshield", 87, 208, 196, 279)
add("WindshieldRear", "window_rear_windshield", 94, 448, 189, 462)
add("NEVTireGuardFrontLeft", "tire_guard_front_left", 20, 258, 53, 291)
add("NEVTireGuardRearLeft", "tire_guard_rear_left", 20, 474, 53, 507)
add("NEVTireGuardFrontRight", "tire_guard_front_right", 230, 258, 263, 291)
add("NEVTireGuardRearRight", "tire_guard_rear_right", 230, 474, 263, 507)
add("SeatFrontLeft", "seat_fl", 24, 67, 51, 99)
add("SeatFrontRight", "seat_fr", 76, 67, 103, 99)
add("SeatRearLeft", "seat_rl", 128, 67, 155, 99)
add("NEVSeatRearMiddle", "seat_rm", 180, 67, 207, 99)
add("SeatRearRight", "seat_rr", 232, 67, 259, 99)
add("NEVSpareTire", "spare_tire", 86, 547, 119, 580)
add("NEVChargeGun", "gun", 136, 550, 165, 580)
add("Heater", "heater", 189, 550, 212, 577)
add("Radio", "display", 234, 553, 265, 574)
hide("TruckBed")

-- 全部选装件（车窗护网、前后挡装甲、前后防撞杠、车顶行李架、轮胎护板）没装时不画、不闪
-- （核心库 NEVLib/Mechanics 按这份名单处理）；空位照样能点、能装。
-- 底图 nev_lil6_base.png 上不能再画名单里零件的图标，否则没装时底图上的白线框还在。
car.installedOnly = {
    "NEVArmorWindowFrontLeft", "NEVArmorWindowFrontRight", "NEVArmorWindowRearLeft", "NEVArmorWindowRearRight",
    "NEVArmorWindshield", "NEVArmorWindshieldRear",
    "NEVBullbarFront", "NEVBullbarRear",
    "NEVRoofRack",
    "NEVTireGuardFrontLeft", "NEVTireGuardFrontRight", "NEVTireGuardRearLeft", "NEVTireGuardRearRight",
}

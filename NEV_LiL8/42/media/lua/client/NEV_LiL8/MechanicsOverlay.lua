-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 理想 L8 的维修示意图，图在 media/ui/vehicles/mechanic overlay/nev_lil8_*.png。车身轮廓按模型俯视画，图和点击区要一起改
-- （53 个零件）。写法和 NEV_LiL6/MechanicsOverlay.lua 相同，为什么这样写见那边。
require "Vehicles/ISUI/ISCarMechanicsOverlay"

local PREFIX = "nev_lil8_"
local car = { imgPrefix = PREFIX, x = 10, y = 0, PartList = {} }
ISCarMechanicsOverlay.CarList["Base.NEV_LiL8"] = car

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

local function hide(part)
    car.PartList[part] = { multipleImg = true, img = {} }
end

add("Battery", "battery", 30, 19, 69, 53)
add("BrakeFrontLeft", "brake_front_left", 22, 171, 54, 200)
add("BrakeFrontRight", "brake_front_right", 233, 171, 265, 200)
add("BrakeRearLeft", "brake_rear_left", 22, 387, 54, 416)
add("BrakeRearRight", "brake_rear_right", 233, 387, 265, 416)
add("DoorFrontLeft", "door_front_left", 66, 228, 74, 310)
add("DoorFrontRight", "door_front_right", 208, 228, 216, 310)
add("DoorRearLeft", "door_rear_left", 66, 311, 74, 393)
add("DoorRearRight", "door_rear_right", 208, 311, 216, 393)
add("Engine", "engine", 96, 21, 137, 52)
add("EngineDoor", "hood", 88, 120, 194, 202)
add("GasTank", "gastank", 218, 548, 263, 579)
add("HeadlightLeft", "headlight_left", 79, 124, 88, 138)
add("HeadlightRight", "headlight_right", 194, 124, 203, 138)
add("NEVArmorWindowFrontLeft", "armor_window_front_left", 58, 245, 64, 308)
add("NEVArmorWindowFrontRight", "armor_window_front_right", 218, 245, 226, 308)
add("NEVArmorWindowRearLeft", "armor_window_rear_left", 58, 317, 64, 369)
add("NEVArmorWindowRearRight", "armor_window_rear_right", 218, 317, 226, 369)
add("NEVArmorWindshield", "armor_windshield", 81, 203, 201, 272)
add("NEVArmorWindshieldRear", "armor_windshield_rear", 83, 441, 199, 484)
add("NEVBullbarFront", "bullbar_front", 87, 106, 195, 112)
add("NEVBullbarRear", "bullbar_rear", 87, 488, 195, 497)
add("NEVFridge", "fridge", 217, 19, 250, 54)
add("NEVRangeExtender", "range_extender", 155, 19, 198, 53)
add("NEVRoofRack", "roofrack", 100, 273, 183, 421)
add("SuspensionFrontLeft", "suspension_front_left", 29, 129, 44, 158)
add("SuspensionFrontRight", "suspension_front_right", 240, 129, 255, 158)
add("SuspensionRearLeft", "suspension_rear_left", 29, 345, 44, 374)
add("SuspensionRearRight", "suspension_rear_right", 240, 345, 255, 374)
add("TireFrontLeft", "wheel_front_left", 21, 212, 52, 243)
add("TireFrontRight", "wheel_front_right", 232, 212, 263, 243)
add("TireRearLeft", "wheel_rear_left", 21, 428, 52, 459)
add("TireRearRight", "wheel_rear_right", 232, 428, 263, 459)
add("TrunkDoor", "trunk", 93, 422, 189, 440)
add("WindowFrontLeft", "window_front_left", 76, 245, 84, 308)
add("WindowFrontRight", "window_front_right", 198, 245, 206, 308)
add("WindowRearLeft", "window_rear_left", 76, 317, 84, 369)
add("WindowRearRight", "window_rear_right", 198, 317, 206, 369)
add("Windshield", "window_windshield", 92, 213, 190, 262)
add("WindshieldRear", "window_rear_windshield", 94, 451, 188, 474)
add("NEVTireGuardFrontLeft", "tire_guard_front_left", 20, 258, 53, 291)
add("NEVTireGuardRearLeft", "tire_guard_rear_left", 20, 474, 53, 507)
add("NEVTireGuardFrontRight", "tire_guard_front_right", 230, 258, 263, 291)
add("NEVTireGuardRearRight", "tire_guard_rear_right", 230, 474, 263, 507)
add("SeatFrontLeft", "seat_fl", 24, 67, 51, 99)
add("SeatFrontRight", "seat_fr", 76, 67, 103, 99)
add("SeatRearLeft", "seat_rl", 128, 67, 155, 99)
add("NEVSeatRearMiddle", "seat_rm", 180, 67, 207, 99)
add("SeatRearRight", "seat_rr", 232, 67, 259, 99)
add("NEVSpareTire", "spare_tire", 75, 547, 108, 580)
add("NEVChargeGun", "gun", 29, 550, 58, 580)
add("Heater", "heater", 127, 550, 150, 577)
add("Radio", "display", 170, 553, 201, 574)
hide("TruckBed")

-- 选装件没装时不画、不闪（核心库 NEVLib/Mechanics 按这份名单处理）；空位照样能点、能装
car.installedOnly = {
    "NEVArmorWindowFrontLeft", "NEVArmorWindowFrontRight", "NEVArmorWindowRearLeft", "NEVArmorWindowRearRight",
    "NEVArmorWindshield", "NEVArmorWindshieldRear",
    "NEVBullbarFront", "NEVBullbarRear",
    "NEVRoofRack",
    "NEVTireGuardFrontLeft", "NEVTireGuardFrontRight", "NEVTireGuardRearLeft", "NEVTireGuardRearRight",
}

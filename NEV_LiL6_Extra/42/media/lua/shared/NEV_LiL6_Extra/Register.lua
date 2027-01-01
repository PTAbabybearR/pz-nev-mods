-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 由 tools/gen_lil6_extra.py 从 L6 生成，不要手改。
require "NEVLib/Registry"
require "NEVLib/Armor"
require "NEVLib/Util"
require "NEVLib/Spawns"
require "NEVLib/CabinView"

NEVLib.Registry.registerBatteryItem("NEV_LiL6_Extra.TractionBattery", 100)

NEVLib.Registry.register("Base.NEV_LiL6Apoc", {
    powertrain = "EREV",
    massKg = 2520,
    driveMaxKmh = 102.6,
    idleKW = 0.6,
    driveA = 0.08,
    driveB = 0.0009,
    heaterKW = 1.0,
    regenEfficiency = 0.6,
    rexKW = 8.6,
    gasTankL = { Small = 3, Normal = 4, Big = 5 },
    rexFuelPriorityFactor = 1.5,
    fridge = true,
    camping = true,
    campingKW = 1.5,
    airFilter = true,
    cabinSealParts = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight",
                       "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight",
                       "Windshield", "WindshieldRear", "TrunkDoor" },
    chargePortSide = "RearRight",
    seatUIScaleX = { [2] = 1.20, [3] = 1.20 },
    initialSocMin = 0.2,
    initialSocMax = 0.8,
    armor = {
        { part = "NEVArmorWindowFrontLeft", protects = { "WindowFrontLeft" }, window = "WindowFrontLeft" },
        { part = "NEVArmorWindowFrontRight", protects = { "WindowFrontRight" }, window = "WindowFrontRight" },
        { part = "NEVArmorWindowRearLeft", protects = { "WindowRearLeft" }, window = "WindowRearLeft" },
        { part = "NEVArmorWindowRearRight", protects = { "WindowRearRight" }, window = "WindowRearRight" },
        { part = "NEVArmorWindshield", protects = { "Windshield" }, window = "Windshield" },
        { part = "NEVArmorWindshieldRear", protects = { "WindshieldRear" }, window = "WindshieldRear" },
        { part = "NEVBullbarFront", protects = { "EngineDoor", "Engine", "HeadlightLeft", "HeadlightRight" } },
        { part = "NEVBullbarRear", protects = { "TrunkDoor", "HeadlightRearLeft", "HeadlightRearRight", "GasTank" } },
        { part = "NEVTireGuardFrontLeft", protects = { "TireFrontLeft" } },
        { part = "NEVTireGuardFrontRight", protects = { "TireFrontRight" } },
        { part = "NEVTireGuardRearLeft", protects = { "TireRearLeft" } },
        { part = "NEVTireGuardRearRight", protects = { "TireRearRight" } },
    },
    armorSpawn = {
        NEVArmorWindowFrontLeft = 1,
        NEVArmorWindowFrontRight = 1,
        NEVArmorWindowRearLeft = 1,
        NEVArmorWindowRearRight = 1,
        NEVArmorWindshield = 1,
        NEVArmorWindshieldRear = 1,
        NEVBullbarFront = 1,
        NEVBullbarRear = 1,
        NEVTireGuardFrontLeft = 1,
        NEVTireGuardFrontRight = 1,
        NEVTireGuardRearLeft = 1,
        NEVTireGuardRearRight = 1,
        NEVRoofRack = 1,
    },
    spawn = false,
    vehicleLoot = "SUV",
    spareTire = { part = "NEVSpareTire", side = "Rear", damageParts = { "TrunkDoor", "TruckBed" } },
    cabinView = { screen = "Lit", fixed = { { part = "PassengerCompartment", model = "Welded" }, { part = "PassengerCompartment", model = "Glass" } } },
    dashSkin = "NEV_LiL6_Extra",
    manualLoot = { item = "NEVLib.Manual_SUV", part = "GloveBox" },
    hideWhenOpen = {
        { door = "DoorFrontLeft", part = "NEVWeldedDoorFrontLeft", model = "Default", showOpen = true },
        { door = "DoorFrontRight", part = "NEVWeldedDoorFrontRight", model = "Default", showOpen = true },
        { door = "DoorRearLeft", part = "NEVWeldedDoorRearLeft", model = "Default", showOpen = true },
        { door = "DoorRearRight", part = "NEVWeldedDoorRearRight", model = "Default", showOpen = true },
        { door = "EngineDoor", part = "NEVWeldedEngineDoor", model = "Default", showOpen = true },
    },
})

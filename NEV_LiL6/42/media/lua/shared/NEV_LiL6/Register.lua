-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- Li Auto L6 (EREV): model configuration for NEV Lib.
-- Energy numbers are the reference draws; NEVLib.Registry.ENERGY_SCALE scales the
-- time-based ones at load.
require "NEVLib/Registry"
require "NEVLib/Armor"   -- before register: the armour declaration is validated there
require "NEVLib/Util"
require "NEVLib/ModelVariants" -- before register: the variants are validated there
require "NEVLib/Spawns" -- before register: the spawn declaration is validated there
require "NEVLib/CabinView" -- before register: the cabin view is validated there

-- The first L6 battery (51 kWh): old saves keep it in the car and it keeps working; never spawned or made
-- (new cars take the library's EREV batteries, 37.5 / 50 / 62.5 kWh).
NEVLib.Registry.registerBatteryItem("NEV_LiL6.TractionBattery", 51)

NEVLib.Registry.register("Base.NEV_LiL6", {
    powertrain = "EREV",            -- the library's EREV batteries; the draw is solved on the middle one (50 kWh)
    massKg = 2520,
    -- top speed while driving on the throttle: the quantile ruler, real 200 km/h -> the
    -- engine's own limit (game 122.4); the script maxSpeed 130 is the steering reference only
    driveMaxKmh = 102.6,
    -- drive power P(v) = idle + a*v + b*v^2, the real car: about 8.6 kW at
    -- 60 km/h. In game x the library's energy scale (solved so the middle EREV battery runs the real car's range x
    -- the car's factor, CLTC 300 km x 3.2 = 960 km)
    idleKW = 0.6,
    driveA = 0.08,
    driveB = 0.0009,
    heaterKW = 1.0,
    regenEfficiency = 0.6,          -- 滑行回收（energy.md 第 4 节）
    -- range extender: about the 60 km/h draw (scaled the same), so hybrid
    -- mode on the road roughly holds the charge; the normal 4 L tank (122 kWh) = about 2.5 batteries
    rexKW = 8.6,
    -- fuel: the library's one price, 1 L = E = 30.6 kWh (a pack may not set rexFuelKWhPerL); the tank is a
    -- vanilla type-2 tank held at 3 / 4 / 5 L: the real car's is 50 L; 3.08 / 3.85 / 4.62 by the ruler, whole litres
    -- (the engine's MaxCapacity is an int). Older saves: the fuel keeps its share of the tank
    -- (NEVLib.Parts.fitGasTank "scale")
    gasTankL = { Small = 3, Normal = 4, Big = 5 },
    rexFuelPriorityFactor = 1.5,
    fridge = true,
    -- fridgeKW: the library's (1/6 of a vanilla fridge)
    camping = true,
    campingKW = 1.5,          -- real; in game x scale: about 0.9 % per hour before heater / AC effort
    airFilter = true,
    -- SUV: the tailgate opens into the cabin
    cabinSealParts = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight",
                       "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight",
                       "Windshield", "WindshieldRear", "TrunkDoor" },
    chargePortSide = "RearRight", -- area ChargePort in nev_lil6.txt
    -- seat-switch window only (client/NEVLib/SeatUI.lua): rear left / right icons
    -- spread sideways so the middle seat's icon does not cover them. Real
    -- offsets are the script's x 1.82 (rear x +-0.32, server self test);
    -- the window draws about 96 px per unit and icons are 41 px wide, so the
    -- rear ones need >= 0.45 from the middle: x 1.45 -> +-0.464
    seatUIScaleX = { [2] = 1.20, [3] = 1.20 },
    initialSocMin = 0.2,
    initialSocMax = 0.8,
    -- armour add-ons: the SUV class items (NEVLib.SUV_*, normal / Fine), one layer
    -- front and rear. What a hit costs is the library's rule (NEVLib.Armor.cost: 0-10 by its strength;
    -- a Fine piece / 1.2). `window`: that window is locked shut while the armour is on and is put back when a hit
    -- smashes it
    armor = {
        { part = "NEVArmorWindowFrontLeft", protects = { "WindowFrontLeft" }, window = "WindowFrontLeft" },
        { part = "NEVArmorWindowFrontRight", protects = { "WindowFrontRight" }, window = "WindowFrontRight" },
        { part = "NEVArmorWindowRearLeft", protects = { "WindowRearLeft" }, window = "WindowRearLeft" },
        { part = "NEVArmorWindowRearRight", protects = { "WindowRearRight" }, window = "WindowRearRight" },
        { part = "NEVArmorWindshield", protects = { "Windshield" }, window = "Windshield" },
        { part = "NEVArmorWindshieldRear", protects = { "WindshieldRear" }, window = "WindshieldRear" },
        { part = "NEVBullbarFront", protects = { "EngineDoor", "Engine", "HeadlightLeft", "HeadlightRight" } },
        { part = "NEVBullbarRear", protects = { "TrunkDoor", "HeadlightRearLeft", "HeadlightRearRight", "GasTank" } },
        -- tire guards: the tire's condition is put back, the guard pays
        { part = "NEVTireGuardFrontLeft", protects = { "TireFrontLeft" } },
        { part = "NEVTireGuardFrontRight", protects = { "TireFrontRight" } },
        { part = "NEVTireGuardRearLeft", protects = { "TireRearLeft" } },
        { part = "NEVTireGuardRearRight", protects = { "TireRearRight" } },
    },
    -- spawned with the car, normal grade only: roof rack 25 %, each bull bar 5 %, armour and tire
    -- guards never
    armorSpawn = { NEVRoofRack = 0.25, NEVBullbarFront = 0.05, NEVBullbarRear = 0.05 },
    -- spawning (NEVLib/Spawns): the 150-300k CNY class - 3 % of the parking stalls and traffic jams, weight 3 in
    -- the middle-class pool, 1 in the rich one; an everyday SUV, not in the poor areas, trailer parks or sports lots
    spawn = { parkingstall = 0.03, medium = 3, good = 1 },
    -- vehicle loot (filled by NEVLib/Distributions): vanilla's SUV class - the script follows vanilla's SUV template
    -- (nev_lil6.txt), mechanicType 2. Its Normal table is NormalHeavy (trunk TrunkHeavy rolls NormalTire2, a tyre
    -- this car takes); some new cars get one of the class's 11 themed (Specific) tables instead. Fridge, rear middle
    -- seat and roof
    -- rack: the library's (empty / copied), not set here
    vehicleLoot = "SUV",
    -- looks picked once per car when it spawns and kept in the save (NEVLib/ModelVariants); a car saved before this
    -- existed shows `legacy`. Entry names are save keys: never rename. One interior for the dash, doors and seats;
    -- one wheel for all four (the wheel stays with the car, whatever tire is fitted)
    modelVariants = {
        { name = "cabin", parts = { "GloveBox", "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight",
                                    "SeatFrontLeft", "SeatFrontRight", "SeatRearLeft", "SeatRearRight", "NEVSeatRearMiddle" },
          models = { White = 1, Brown = 1, Orange = 1 }, legacy = "White" },
        { name = "wheel", parts = { "TireFrontLeft", "TireFrontRight", "TireRearLeft", "TireRearRight" },
          models = { Silver20 = 70, Black20 = 10, Silver21 = 10, Black21 = 10 }, legacy = "Silver20" },
    },
    -- the spare under the trunk floor
    spareTire = { part = "NEVSpareTire", side = "Rear", damageParts = { "TrunkDoor", "TruckBed" } },
    -- see-through glass: the lit screen, and the roof and quarter panes that cannot be taken out (NEVLib/CabinView)
    cabinView = { screen = "Lit", fixed = { { part = "PassengerCompartment", model = "Glass" } } },
    burnt = "Base.NEV_LiL6Burnt",  -- the wreck in vanilla's burnt car table (NEVLib/Spawns)
    dashSkin = "NEV_LiL6",    -- its own screen and head-up display (client/NEV_LiL6/Screen.lua)
    manualLoot = { item = "NEVLib.Manual_SUV", part = "GloveBox" },
})

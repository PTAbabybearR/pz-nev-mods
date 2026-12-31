-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 理想 L8（增程）在核心库的登记。功率写真车的数，核心库按 energyScale 换成游戏里的。
-- 下面几个模块要在登记之前加载，登记时才会检查对应的声明。
require "NEVLib/Registry"
require "NEVLib/Armor"
require "NEVLib/Util"
require "NEVLib/ModelVariants"
require "NEVLib/Spawns"
require "NEVLib/CabinView"

NEVLib.Registry.register("Base.NEV_LiL8", {
    powertrain = "EREV",
    massKg = 2805,
    driveMaxKmh = 102.6,
    -- 按真车纯电 430 km 的 3.2 倍、中号电池、时速 60 解出
    energyScale = 0.2523,
    idleKW = 0.6,
    driveA = 0.08,
    driveB = 0.0009,
    heaterKW = 1.0,
    regenEfficiency = 0.6,          -- 滑行回收（energy.md 第 4 节）
    rexKW = 8.6,
    rexFuelPriorityFactor = 1.5,
    gasTankL = { Small = 4, Normal = 5, Big = 6 },
    fridge = true,
    camping = true,
    campingKW = 1.5,
    -- 露营睡觉按原版最好的床算；只装了旧核心库时不写这个键，免得被当成未知键报错，床仍按一般的算
    campingBed = NEVLib.Registry.DEFAULTS.campingBed and "goodBed" or nil,
    airFilter = true,
    -- 尾门和车厢相通，净化时也要关好
    cabinSealParts = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight",
                       "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight",
                       "Windshield", "WindshieldRear", "TrunkDoor" },
    dashSkin = "NEV_LiL8",
    smoothRide = { wheelRadius = 0.1879 },
    -- 真车是前后四把，后排中间座没有
    zeroGravity = { seats = { 0, 1, 2, 3 } },
    easyTire = true,
    socket = true,
    welcome = true,
    chargePortSide = "RearLeft",
    -- 换座窗口里把后排两侧的图标往外拉，不被中间座盖住
    seatUIScaleX = { [2] = 1.15, [3] = 1.15 },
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
    -- 出厂只带普通款；装甲板和轮胎护板不随车
    armorSpawn = { NEVRoofRack = 0.25, NEVBullbarFront = 0.05, NEVBullbarRear = 0.05 },
    -- 售价 42.98 万，30–50 万档（docs/design/spawns-loot.md 第 1 节）；没写的区不刷
    spawn = { parkingstall = 0.014, medium = 3, good = 1 },
    burnt = "Base.NEV_LiL8Burnt",   -- 进原版烧毁车表，占比跟停车位
    vehicleLoot = "SUV",
    -- 每辆车刷出来时各抽一次，记进存档；name 是存档里的键，发布后不能改
    modelVariants = {
        { name = "cabin", parts = { "GloveBox", "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight",
                                    "SeatFrontLeft", "SeatFrontRight", "SeatRearLeft", "SeatRearRight", "NEVSeatRearMiddle",
                                    "NEVRearScreen" },
          models = { GreenWhite = 1, BrownWhite = 1, GreyPurple = 1, BrownCoffee = 1 }, legacy = "GreenWhite" },
        { name = "wheel", parts = { "TireFrontLeft", "TireFrontRight", "TireRearLeft", "TireRearRight" },
          models = { Rim21 = 80, Rim22 = 20 }, legacy = "Rim21" },
    },
    spareTire = { part = "NEVSpareTire", side = "Rear", damageParts = { "TrunkDoor", "TruckBed" } },
    -- 两段天窗和两块三角窗拆不下来，要由核心库一直显示
    cabinView = { screen = "Lit", rearScreen = "Lit", rearOpen = "Open", fixed = {
        { part = "PassengerCompartment", model = "SunroofF" },
        { part = "PassengerCompartment", model = "SunroofR" },
        { part = "PassengerCompartment", model = "QuarterL" },
        { part = "PassengerCompartment", model = "QuarterR" },
    } },
    manualLoot = { item = "NEVLib.Manual_SUV", part = "GloveBox" },
})

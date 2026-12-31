-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: vehicle model registry. Model packs register their
-- configuration in shared/; every module asks the registry whether a vehicle
-- is one of ours and which features it has, never the vehicle name.
require "NEVLib/Util"

local Util = NEVLib.Util
local Registry = {}
NEVLib.Registry = Registry

local models = {}

-- Balance anchors (balance against vanilla, not
-- real life). Vanilla has no electricity: appliances add "load" to a
-- generator, which burns load x GeneratorFuelConsumption (default 0.1) litres
-- per hour (IsoGenerator.update; constants IsoGenerator:105-111). One load
-- unit in kW = 0.1 L/h x the library exchange rate below.
-- One price for the whole mod,
-- 1 L of fuel = E kWh, every fuel <-> electricity path at 100 %: a generator charging a car or a power station
-- (by the kWh, Charging.fuelPerKWh), a car powering the area (vehicle-to-load, V2L.lua), the range extender
-- (DEFAULTS.rexFuelKWhPerL). E = 3.06 (a litre of petrol through an engine + generator) x k = 10 (a full Cybertruck
-- takes about 4 L, so one generator still runs the house after it). Grid power is free.
Registry.FUEL_K = 10
Registry.FUEL_KWH_PER_L = 3.06 * Registry.FUEL_K   -- 30.6
Registry.VANILLA_LOAD_KW = 0.1 * Registry.FUEL_KWH_PER_L
Registry.VANILLA_FRIDGE_LOAD = 0.08     -- IsoGenerator.SingleFridgeOrFreezerPowerConsumption
Registry.VANILLA_TV_LOAD = 0.03         -- IsoGenerator.TelevisionPowerConsumption

-- Defaults for anything a model pack does not specify.
Registry.DEFAULTS = {
    powertrain = false,          -- required: "BEV" | "EREV" (PHEV with the first plug-in hybrid)
    -- set by the library, not the pack: the reference capacity = the powertrain's middle battery
    -- (Registry.refBatteryKWh); the car's draw is solved on it. The battery fitted has its own (batteryItemKWh).
    batteryKWh = false,
    -- 必填，真车的 kW：每台车的能耗不同，库里放一个值就等于把某一台车的数套给别的车
    idleKW = false,              -- powered, standing still
    driveA = false,              -- kW per km/h
    driveB = false,              -- kW per (km/h)^2
    heaterKW = false,            -- heater / AC while active (powered)
    massKg = false,              -- required
    -- the top speed while driving forward on the throttle: the script maxSpeed is the steering
    -- reference (130, every NEV), this is set as the runtime top speed while the throttle is down (Parts.applyLimp),
    -- so the speed the car reaches stays the ruler's (game top = this + about 20). false = the script maxSpeed throughout
    driveMaxKmh = false,
    regenEfficiency = 0.6,
    rexKW = 0,                   -- range extender output (EREV)
    rexFuelKWhPerL = Registry.FUEL_KWH_PER_L, -- electricity per litre of fuel: E (100 %); a pack does not set it
    rexFuelPriorityFactor = 1.5, -- output multiplier in fuel-priority mode
    fridge = false,
    -- a car fridge = 1/6 of a vanilla single fridge; not
    -- scaled by the energy scale: it is anchored to vanilla already
    fridgeKW = Registry.VANILLA_FRIDGE_LOAD * Registry.VANILLA_LOAD_KW / 6,
    camping = true,
    campingKW = 1.5,
    -- 露营模式下睡觉按哪种原版床算（Registry.CAMPING_BEDS 之一，NEVLib/Camping）
    campingBed = "averageBed",
    airFilter = true,
    -- parts that must be installed, unbroken and closed for the air filter:
    -- a saloon's; hatchbacks / SUVs add their TrunkDoor
    cabinSealParts = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight",
                       "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight",
                       "Windshield", "WindshieldRear" },
    chargePortArea = "ChargePort", -- vehicle script area; chargers must be within Charging.PORT_RANGE (4) of it
    chargePortSide = nil,          -- text key suffix for the hint, e.g. "RearRight"
    initialSocMin = 0.2,
    initialSocMax = 0.8,
    -- armour add-ons: the ordered declaration NEVLib/Armor works from, and
    -- { [part id] = chance 0..1 } of an add-on coming with a spawned car
    armor = false,
    armorSpawn = false,
    -- where the car spawns (NEVLib/Spawns), by its price class: { parkingstall = share (the traffic jams take it
    -- too), medium = weight, good = weight, and trailerpark / bad / sport / junkyard = share only where it belongs };
    -- a zone not declared spawns none of it, false = the car never spawns
    spawn = false,
    -- part models hidden while a door is open (NEVLib/HideWhenOpen): { { door = id, model = id, part = id? } }
    hideWhenOpen = false,
    -- a car one can look into: its skins carry the glass marks (NEVLib/CabinView)
    cabinView = false,
    -- the car's burnt wreck: a vehicle script with "Burnt" in its name, put in vanilla's burnt car table (NEVLib/Spawns)
    burnt = false,
    -- one of several models per car on some parts, picked when the car is spawned (NEVLib/ModelVariants):
    -- { { name = id, parts = { part id, ... }, models = { [model id] = weight }, legacy = model id } }
    modelVariants = false,
    -- one independent tire part, { part = id, side = "Front" | "Rear" | "Left" | "Right" }.
    spareTire = false,
    -- the vanilla vehicle loot class whose tables the car's containers are filled from when it is first spawned
    -- (NEVLib/Distributions): a key of vanilla's VehicleDistributions[1] ("SUV", "PickUpTruck",
    -- ...). A string here; whether vanilla has the class is known only once the loot tables are loaded (checked there)
    vehicleLoot = "CarNormal",
    -- Optional manual for a newly spawned car: { item = full type, part = container part id }.
    manualLoot = false,
    -- skins (paint part of the texture name) in the rare tier (NEVLib/Paint): together
    -- Paint.RARE_SHARE of the spawns; false = vanilla's even pick
    rarePaints = false,
    -- the driver's screen this car uses: a name registered with NEVLib.DashSkin (client); false = the library's
    -- own dashboard (NEVLib/Dashboard)
    dashSkin = false,
    -- 坦途模式（NEVLib/SmoothRide）：{ wheelRadius = 车辆脚本里车轮的 radius }，Lua 读不到脚本里的这个数
    smoothRide = false,
    -- 零重力座椅（NEVLib/ZeroGravity）：{ seats = { 座位号, ... } }
    zeroGravity = false,
    -- 便捷换胎：有电、停稳、车里没人时换轮胎不用千斤顶（NEVLib/EasyTire）
    easyTire = false,
    -- 车内插座：给干电池和普通车电瓶充电（NEVLib/Socket）
    socket = false,
    -- 主动迎宾：带钥匙走近时亮灯并解锁（NEVLib/Welcome）
    welcome = false,
}

-- Energy scale: model packs keep
-- real-car figures; the library multiplies every power figure by one scale.
-- An NEV's EV range at 60 km/h = its real car's EV km x the car's own factor
-- (the L6: CLTC 300 km x 3.2 = 960 km); an EREV's EV share of the combined
-- range = its real car's. This default is the L6's; the value is solved from these targets. A model pack may set
-- `energyScale` (e.g. a BEV solved for its own range). Not scaled: batteryKWh (the reference capacity),
-- rexFuelKWhPerL (E, the library's one fuel <-> electricity price), massKg, and the
-- vanilla-anchored accessories (fridgeKW; the screen, Screen.KW).
Registry.ENERGY_SCALE = 0.3617
Registry.SCALED_KEYS = { "idleKW", "driveA", "driveB", "heaterKW", "rexKW", "campingKW" }

local function shortName(name)
    if not name then return nil end
    local dot = string.find(name, ".", 1, true)
    if dot then return string.sub(name, dot + 1) end
    return name
end

-- Traction batteries: three powertrains x low / mid / high, the
-- capacity on the item, NEVLib.TractionBattery<kind>_<grade>. BEV mid = the real BEVs' median CLTC (about 600 km)
-- x the L6's draw (about 0.17 kWh / CLTC km); EREV x 0.5, PHEV x 0.2; low / high -+25 %. Every NEV of a powertrain
-- takes its three; its draw is solved on the middle one, so a car with the middle battery runs its ruler range
-- and low / high run 25 % shorter / further.
Registry.BATTERY_KINDS = { BEV = { 75, 100, 125 }, EREV = { 37.5, 50, 62.5 }, PHEV = { 15, 20, 25 } }
Registry.BATTERY_GRADES = { "Low", "Mid", "High" }
local batteryKWhOf = {}       -- full type -> kWh: the nine library items and the ones packs keep (old saves)
for kind, kwh in pairs(Registry.BATTERY_KINDS) do
    for i, g in ipairs(Registry.BATTERY_GRADES) do batteryKWhOf["NEVLib.TractionBattery" .. kind .. "_" .. g] = kwh[i] end
end

-- The three library battery items of a powertrain, low to high (nil for an unknown powertrain).
function Registry.batteryItems(kind)
    if not Registry.BATTERY_KINDS[kind] then return nil end
    local out = {}
    for _, g in ipairs(Registry.BATTERY_GRADES) do out[#out + 1] = "NEVLib.TractionBattery" .. kind .. "_" .. g end
    return out
end

-- kWh of a battery item by full type (nil: not a traction battery we know).
function Registry.batteryItemKWh(fullType)
    return fullType and batteryKWhOf[fullType] or nil
end

-- A pack's own battery item that stays usable (the first L6 battery, 51 kWh): never spawned or made, but a
-- car that has it keeps working.
function Registry.registerBatteryItem(fullType, kwh)
    batteryKWhOf[fullType] = kwh
end

-- The reference capacity of a powertrain: its middle battery.
function Registry.refBatteryKWh(kind)
    local k = Registry.BATTERY_KINDS[kind]
    return k and k[2] or nil
end

-- Nominal kWh of the battery fitted to an NEV (its item's; an unknown item - debug, another mod - counts as the
-- reference). 0 without a battery.
function Registry.installedBatteryKWh(vehicle)
    local cfg = Registry.get(vehicle)
    local part = vehicle and vehicle:getPartById("Battery")
    local item = part and part:getInventoryItem()
    if not cfg or not item then return 0 end
    return Registry.batteryItemKWh(item:getFullType()) or cfg.batteryKWh
end

-- What a model pack must say itself (no silent library
-- default that is really one car's value), and every key it may use.
Registry.REQUIRED = { "powertrain", "massKg", "idleKW", "driveA", "driveB", "heaterKW" }
-- 和真车有关、但有合理通用值的键：没写就用默认值，并记一条 WARN 点名，让新车型包知道自己套用了什么。
-- 锚定原版的库常量不列在这里。
Registry.ADVISED = { "campingKW", "regenEfficiency", "cabinSealParts", "initialSocMin", "initialSocMax", "chargePortSide" }
Registry.POWERTRAINS = { BEV = true, EREV = true }
-- 原版的三档床（ISWorldObjectContextMenu.getBedQuality），差的就是原版车座，露营不会更差
Registry.CAMPING_BEDS = { averageBed = true, goodBed = true }
Registry.PORT_SIDES = { FrontLeft = true, FrontRight = true, RearLeft = true, RearRight = true }
local spareTireSides = { Front = true, Rear = true, Left = true, Right = true }

local function validSpareTire(spare)
    if type(spare) ~= "table" or type(spare.part) ~= "string" or spare.part == ""
            or type(spare.side) ~= "string" or not spareTireSides[spare.side]
            or type(spare.damageParts) ~= "table" then return false end
    local count = #spare.damageParts
    for i, id in pairs(spare.damageParts) do
        if type(i) ~= "number" or i < 1 or i > count or i ~= math.floor(i)
                or type(id) ~= "string" or id == "" or id == spare.part then return false end
    end
    for i = 1, count do
        if not spare.damageParts[i] then return false end
    end
    return count > 0
end

Registry.EXTRA_KEYS = { energyScale = true, seatUIScaleX = true, chargePortSide = true, gasTankL = true } -- defaults that are nil
-- gasTankL: an EREV's tank is a vanilla tank; the litres it holds on this car, by the
-- size in the item's name (Base.<Small|Normal|Big>GasTank<n>). The library rewrites the fitted item's maxCapacity
-- (Parts.fitGasTank); the engine keeps it whole, so whole litres only
Registry.GAS_TANK_SIZES = { "Small", "Normal", "Big" }

-- Problems of a gasTankL declaration (list of strings, empty when fine).
function Registry.validateGasTankL(full)
    local t, problems = full.gasTankL, {}
    if t == nil then return problems end
    if full.powertrain ~= "EREV" then problems[#problems + 1] = "gasTankL on a " .. tostring(full.powertrain) end
    if type(t) ~= "table" then problems[#problems + 1] = "gasTankL " .. tostring(t) return problems end
    local known = {}
    for _, size in ipairs(Registry.GAS_TANK_SIZES) do
        known[size] = true
        local l = t[size]
        if type(l) ~= "number" or l < 1 or l ~= math.floor(l) then
            problems[#problems + 1] = "gasTankL." .. size .. " " .. tostring(l) .. " (whole litres >= 1)"
        end
    end
    for k in pairs(t) do
        if not known[k] then problems[#problems + 1] = "gasTankL unknown size " .. tostring(k) end
    end
    return problems
end

-- Problems of a registered model (list of strings, empty when fine).
function Registry.validate(full)
    local problems = {}
    for _, k in ipairs(full.missingRequired or {}) do problems[#problems + 1] = "missing " .. k end
    for _, k in ipairs(full.unknownKeys or {}) do problems[#problems + 1] = "unknown key " .. k end
    for _, k in ipairs(Registry.SCALED_KEYS) do
        local v = full.real and full.real[k]
        if v ~= nil and v ~= false and (type(v) ~= "number" or v < 0) then
            problems[#problems + 1] = k .. " " .. tostring(v) .. " (kW >= 0)"
        end
    end
    if not Registry.POWERTRAINS[full.powertrain] then problems[#problems + 1] = "powertrain " .. tostring(full.powertrain) end
    if type(full.batteryKWh) ~= "number" or full.batteryKWh <= 0 then problems[#problems + 1] = "batteryKWh" end
    if full.packBatteryKWh ~= nil then
        problems[#problems + 1] = "batteryKWh is the battery item's since revision 17 (the pack set " .. tostring(full.packBatteryKWh) .. ")"
    end
    -- One price - the range extender turns a litre into E kWh like every other path; no pack's own rate
    if full.packRexFuelKWhPerL ~= nil then
        problems[#problems + 1] = "rexFuelKWhPerL is the library's FUEL_KWH_PER_L (the pack set "
            .. tostring(full.packRexFuelKWhPerL) .. ")"
    end
    if full.driveMaxKmh ~= false and (type(full.driveMaxKmh) ~= "number" or full.driveMaxKmh <= 0) then
        problems[#problems + 1] = "driveMaxKmh " .. tostring(full.driveMaxKmh)
    end
    if full.chargePortSide ~= nil and not Registry.PORT_SIDES[full.chargePortSide] then
        problems[#problems + 1] = "chargePortSide " .. tostring(full.chargePortSide)
    end
    if not Registry.CAMPING_BEDS[full.campingBed] then
        problems[#problems + 1] = "campingBed " .. tostring(full.campingBed) .. " (averageBed / goodBed)"
    end
    if full.powertrain == "EREV" and not (full.real and full.real.rexKW and full.real.rexKW > 0) then
        problems[#problems + 1] = "EREV without rexKW"
    end
    for _, s in ipairs(Registry.validateGasTankL(full)) do problems[#problems + 1] = s end
    if type(full.vehicleLoot) ~= "string" or full.vehicleLoot == "" then
        problems[#problems + 1] = "vehicleLoot " .. tostring(full.vehicleLoot) .. " (a vanilla vehicle loot class name)"
    end
    local manual = full.manualLoot
    if manual ~= false and (type(manual) ~= "table" or type(manual.item) ~= "string" or manual.item == ""
        or (manual.part ~= nil and (type(manual.part) ~= "string" or manual.part == ""))) then
        problems[#problems + 1] = "manualLoot (item full type and optional container part id)"
    end
    if full.burnt ~= false and (type(full.burnt) ~= "string" or not string.find(full.burnt, "Burnt", 1, true)) then
        problems[#problems + 1] = "burnt " .. tostring(full.burnt) .. " (a vehicle script name with Burnt in it)"
    end
    if NEVLib.Spawns then
        for _, s in ipairs(NEVLib.Spawns.validate(full.spawn)) do problems[#problems + 1] = s end
    end
    if full.hideWhenOpen and NEVLib.HideWhenOpen then
        for _, s in ipairs(NEVLib.HideWhenOpen.validate(full.hideWhenOpen)) do problems[#problems + 1] = s end
    end
    if full.rarePaints and NEVLib.Paint then
        for _, s in ipairs(NEVLib.Paint.validate(full.rarePaints)) do problems[#problems + 1] = s end
    end
    if full.cabinView then
        if not NEVLib.CabinView then
            problems[#problems + 1] = "cabinView: require \"NEVLib/CabinView\" before register"
        else
            for _, s in ipairs(NEVLib.CabinView.validate(full.cabinView)) do problems[#problems + 1] = s end
        end
    end
    if full.modelVariants then
        -- not loaded yet = the declaration would go unchecked: the car's Register.lua requires it first
        if not NEVLib.ModelVariants then
            problems[#problems + 1] = "modelVariants: require \"NEVLib/ModelVariants\" before register"
        else
            for _, s in ipairs(NEVLib.ModelVariants.validate(full.modelVariants, full)) do problems[#problems + 1] = s end
        end
    end
    if full.smoothRide ~= false and (type(full.smoothRide) ~= "table"
            or type(full.smoothRide.wheelRadius) ~= "number" or full.smoothRide.wheelRadius <= 0) then
        problems[#problems + 1] = "smoothRide (wheelRadius > 0)"
    end
    if full.zeroGravity ~= false then
        local seats = type(full.zeroGravity) == "table" and full.zeroGravity.seats
        local good = type(seats) == "table" and #seats > 0
        for _, s in ipairs(good and seats or {}) do good = good and type(s) == "number" and s >= 0 end
        if not good then problems[#problems + 1] = "zeroGravity (seats)" end
    end
    for _, k in ipairs({ "easyTire", "socket", "welcome" }) do
        if type(full[k]) ~= "boolean" then problems[#problems + 1] = k .. " (true / false)" end
    end
    if full.armor and NEVLib.Armor then
        for _, s in ipairs(NEVLib.Armor.validate(full.armor)) do problems[#problems + 1] = s end
    end
    return problems
end

function Registry.register(scriptName, cfg)
    local full = {}
    for k, v in pairs(Registry.DEFAULTS) do full[k] = v end
    full.missingRequired, full.unknownKeys = {}, {}
    for _, k in ipairs(Registry.REQUIRED) do
        -- 写成 false 和没写一样：false 是 DEFAULTS 里「必填」的占位，放过去就会被当成 0 悄悄算下去
        if not cfg or cfg[k] == nil or cfg[k] == false then full.missingRequired[#full.missingRequired + 1] = k end
    end
    full.defaultedKeys = {}
    for _, k in ipairs(Registry.ADVISED) do
        if not cfg or cfg[k] == nil then full.defaultedKeys[#full.defaultedKeys + 1] = k end
    end
    for k, v in pairs(cfg or {}) do
        if Registry.DEFAULTS[k] == nil and not Registry.EXTRA_KEYS[k] then
            full.unknownKeys[#full.unknownKeys + 1] = k
        end
        full[k] = v
    end
    Util.sort(full.unknownKeys, function(a, b) return a < b end)
    full.packBatteryKWh = cfg and cfg.batteryKWh
    full.batteryKWh = Registry.refBatteryKWh(full.powertrain) or false
    full.packRexFuelKWhPerL = cfg and cfg.rexFuelKWhPerL
    full.rexFuelKWhPerL = Registry.FUEL_KWH_PER_L
    full.energyScale = full.energyScale or Registry.ENERGY_SCALE
    full.real = {}
    for _, k in ipairs(Registry.SCALED_KEYS) do
        full.real[k] = full[k]
        -- 缺失或写错由 validate 报出；这里按 0 记，免得注册和每帧计算报错
        full[k] = type(full[k]) == "number" and full[k] * full.energyScale or 0
    end
    full.scriptName = scriptName
    local spare = full.spareTire
    if spare ~= false and not validSpareTire(spare) then
        Util.log("WARN", { where = "Registry.register", model = scriptName,
            problem = "spareTire requires part, side (Front/Rear/Left/Right) and damageParts (body part ids)" })
        full.spareTire = false
    end
    if #full.defaultedKeys > 0 then
        Util.log("WARN", { where = "Registry.register", model = scriptName,
            defaulted = table.concat(full.defaultedKeys, ",") })
    end
    local problems = Registry.validate(full)
    if #problems > 0 then
        Util.log("ERROR", { where = "Registry.register", model = scriptName, problems = table.concat(problems, "; ") })
    end
    models[shortName(scriptName)] = full
    return full
end

function Registry.getByName(scriptName)
    return models[shortName(scriptName)]
end

-- Config of an NEV vehicle, or nil for every other vehicle.
function Registry.get(vehicle)
    if not vehicle then return nil end
    return models[shortName(vehicle:getScriptName())]
end

function Registry.isNEV(vehicle)
    return Registry.get(vehicle) ~= nil
end

function Registry.all()
    return models
end

-- Tests only.
function Registry.clear()
    models = {}
end

return Registry

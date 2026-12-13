-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: where the portable power station and the home charger are found.
-- v1.0.3 (DESIGN 6.1 / 6.4, I-240, user 10-13): the power station is "the petrol can's
-- stand-in, easy to find" (S2): every vanilla list with the empty petrol can gets the
-- station at CAN_RATIO of the can's total weight in that list (v1.0.3: 1/2; v1.0.4 I-256, user 10-14:
-- 1/3 - "感觉可以再往下调一点") (vanilla 42.21:
-- ProceduralDistributions, VehicleDistributions, Distributions.lua Bag_BreakdownBag),
-- plus the electronics / camping / generator lists it had since v1.0. The charger is
-- rare (C1): mechanic electric shelves and appliance stores only; it can still be crafted.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/PowerStation"
require "Items/ProceduralDistributions"
require "Items/Distributions"
require "Vehicles/VehicleDistributions"
require "Items/Distribution_ClosetJunk"
require "Vehicles/VehicleDistribution_TrunkJunk"

local Util, Registry, PowerStation = NEVLib.Util, NEVLib.Registry, NEVLib.PowerStation
local Distributions = {}
NEVLib.Distributions = Distributions

-- The station's weight in a list = the vanilla empty petrol can's total weight there x this. The tables below
-- hold the CAN's weights (as in vanilla) through can(); the L2 check loot-station-follows-can uses the same ratio.
Distributions.CAN_RATIO = 1 / 3
local function can(w) return w * Distributions.CAN_RATIO end

-- container loot: ProceduralDistributions.list[name]
Distributions.ADD = {
    ["NEVLib.PortablePowerStation"] = {
        ElectronicStoreAppliances = 1, ElectronicStoreMisc = 1, CampingStoreGear = 1,
        CrateElectronics = 1, CrateCamping = 1, CrateGenerator = 2, GarageTools = 0.5,
        -- follows the empty petrol can (can weights: 20+20+10+10, 10, 4, 10, 20+10, 20+10, 20+10)
        CarSupplyGasCans = can(60), CrateMechanics = can(10), DrugLabSupplies = can(4), GarageMechanics = can(10),
        GasStorageMechanics = can(30), GasStoreEmergency = can(30), StoreShelfMechanics = can(30),
    },
    ["NEVLib.HomeCharger2"] = {
        MechanicShelfElectric = 0.5, ElectronicStoreAppliances = 0.2,
    },
}
-- vehicle loot: VehicleDistributions[name] (can weights: 50+20+20, 10, 10, 10)
Distributions.ADD_VEHICLE = {
    ["NEVLib.PortablePowerStation"] = {
        FossoilTruckBed = can(90), FossoilSeatFront = can(10), ArmyHeavyTruckBed = can(10), MechanicTruckBed = can(10),
    },
}
-- bags: SuburbsDistributions[name] (can weights 20 and 0.005; the trash bag one is in
-- Distribution_BinJunk.lua, found by the L2 check V103-LR-3)
Distributions.ADD_BAG = {
    ["NEVLib.PortablePowerStation"] = { Bag_BreakdownBag = can(20), Bag_TrashBag = can(0.005) },
}
-- clutter: ClutterTables[name] (can weights: closet 0.01, Distribution_ClosetJunk.lua; vehicle
-- trunk 10, VehicleDistribution_TrunkJunk.lua - both found by the L2 check V103-LR-3). The trash
-- bag's list is the bins' clutter list (ClutterTables.BinItems), so bins are covered above.
Distributions.ADD_CLUTTER = {
    ["NEVLib.PortablePowerStation"] = { ClosetJunk = can(0.01), TrunkJunk = can(10) },
}

-- Returns the number of entries added; lists missing in this game version are logged.
function Distributions.apply(lists, add)
    local n = 0
    for item, where in pairs(add or Distributions.ADD) do
        local names = {}
        for name in pairs(where) do names[#names + 1] = name end
        Util.sort(names, function(a, b) return a < b end)
        for _, name in ipairs(names) do
            local list = lists and lists[name]
            if list and list.items then
                table.insert(list.items, item)
                table.insert(list.items, where[name])
                n = n + 1
            else
                Util.log("DISTRIBUTION", { event = "missingList", list = name, item = item })
            end
        end
    end
    return n
end

Distributions.added = Distributions.apply(ProceduralDistributions and ProceduralDistributions.list)
    + Distributions.apply(VehicleDistributions, Distributions.ADD_VEHICLE)
    + Distributions.apply(SuburbsDistributions, Distributions.ADD_BAG)
    + Distributions.apply(ClutterTables, Distributions.ADD_CLUTTER)

-- Class modification manuals (#555, DESIGN 9.1): automotive locations get a fixed weight.
-- Elsewhere use the level 1 mechanics book or a quarter of the highest mechanics magazine weight.
-- Reduce that weight by a further factor of four if the estimated chance per container reaches 10%.
Distributions.MANUAL_RATIO = 1 / 4
Distributions.MANUALS = { "NEVLib.Manual_SUV", "NEVLib.Manual_Pickup" }   -- Pickup: DESIGN 9.1 revision 21, #272
local AUTOMOTIVE_MANUAL_WEIGHT = 5
local AUTOMOTIVE_MANUAL_LISTS = {
    MechanicShelfBooks = true, CarSupplyLiterature = true, BookstoreAutomotive = true,
    ToolStoreBooks = true, GasStorageMechanics = true, CarDealerDesk = true, NolansDesk = true,
}
local BOOKS = { BookMechanic1 = true, ["Base.BookMechanic1"] = true }
local MAGAZINES = { MechanicMag1 = true, MechanicMag2 = true, MechanicMag3 = true,
                    ["Base.MechanicMag1"] = true, ["Base.MechanicMag2"] = true, ["Base.MechanicMag3"] = true }

-- Adds each missing manual to the applicable procedural lists and returns the number of entries added.
function Distributions.followMechanics(lists)
    local names = {}
    for name in pairs(lists or {}) do names[#names + 1] = name end
    Util.sort(names, function(a, b) return a < b end)
    local n = 0
    for _, name in ipairs(names) do
        local list = lists[name]
        local items = type(list) == "table" and list.items
        if type(items) == "table" then
            local book, mag, have = nil, 0, {}
            for i = 1, #items - 1, 2 do
                local item, weight = items[i], tonumber(items[i + 1])
                if BOOKS[item] and weight then book = math.max(book or 0, weight) end
                if MAGAZINES[item] and weight then mag = math.max(mag, weight) end
                have[item] = true
            end
            local weight = book or mag * Distributions.MANUAL_RATIO
            if AUTOMOTIVE_MANUAL_LISTS[name] then
                weight = AUTOMOTIVE_MANUAL_WEIGHT
            -- Keep a nominal 10% from falling below the threshold due to rounding.
            elseif weight > 0 and (1 - (1 - weight / 100) ^ list.rolls) * 100 + 1e-9 >= 10 then
                weight = weight / 4
            end
            if weight > 0 then
                for _, m in ipairs(Distributions.MANUALS) do
                    if not have[m] then
                        table.insert(items, m)
                        table.insert(items, weight)
                        n = n + 1
                    end
                end
            end
        end
    end
    return n
end

Distributions.manualsAdded = Distributions.followMechanics(ProceduralDistributions and ProceduralDistributions.list)

-- After the game fills a container with loot: power stations get their random
-- 0 - 50 % charge (DESIGN 6.4). Returns how many were set.
-- The third argument is not always an ItemContainer: for a zombie's bag the
-- game passes the bag's loot definition (ItemPickerJava: "Zombie Bag",
-- ItemPickerContainer) - first game test, the handler threw and was disabled.
function Distributions.onFillContainer(roomName, containerType, container)
    if not instanceof(container, "ItemContainer") then return 0 end
    local items = container:getItems()
    local n = 0
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if PowerStation.isStation(it) and PowerStation.onFound(it) then n = n + 1 end
    end
    return n
end
Events.OnFillContainer.Add(Util.guard("fillContainer", Distributions.onFillContainer))

-- Vehicle loot (#439, M045, DESIGN 10.1b; core charter 2.4): vanilla fills a car's containers when the car is first
-- spawned (BaseVehicle.createPhysics -> randomizeContainers) from VehicleDistributions[1][<script short name>] and
-- does nothing for a car without an entry - ours had none, so they spawned empty. Every registered NEV gets the
-- entry of its vanilla class (Register.lua `vehicleLoot`, default CarNormal): its Normal and each Specific room
-- copied (shallow: the vanilla rooms and lists are shared by every vanilla car and other mods, never changed), plus
-- our own container parts vanilla does not know. Built in OnPostDistributionMerge: after every pack's Register.lua,
-- before ItemPickerJava.Parse reads the tables (IsoWorld.init, 42.22).
-- Every container list needs `rolls` and `items` (ItemPickerJava.ExtractContainersFromLua reads both). A new empty
-- list each time: one shared instance would take whatever another mod later adds to "every list" in every room.
function Distributions.lootEmpty() return { rolls = 0, items = {} } end
-- our container parts, in the order they are added to a room (a room that already has the key keeps its own)
Distributions.LOOT_PARTS = { "NEVFrunk", "NEVSeatRearMiddle", "NEVFridge", "NEVRoofRack" }

-- The list for one of our parts in a vanilla room: the front trunk gets the trunk clutter only (no spare tyre - the
-- trunk has that), the rear middle seat the room's rear seat, the fridge and roof rack nothing (no vanilla match;
-- the empty list only keeps the engine's "NO CONT DISTRIB FOR PART" debug line away).
function Distributions.lootPartList(id, room)
    if id == "NEVFrunk" then
        local junk = ClutterTables and ClutterTables.TrunkJunk
        return junk and { rolls = 1, items = {}, junk = junk } or Distributions.lootEmpty()
    elseif id == "NEVSeatRearMiddle" then
        return room.SeatRearLeft or room.SeatRearRight or Distributions.lootEmpty()
    end
    return Distributions.lootEmpty()
end

local function copyRoom(room)
    local out = {}
    for k, v in pairs(room) do out[k] = v end
    for _, id in ipairs(Distributions.LOOT_PARTS) do
        if out[id] == nil then out[id] = Distributions.lootPartList(id, room) end
    end
    return out
end

-- Our entry made from a vanilla class entry ({ Normal = room, Specific = { room, ... } }).
function Distributions.lootEntry(class)
    local out = { Normal = copyRoom(class.Normal) }
    if type(class.Specific) == "table" then
        out.Specific = {}
        for i, room in ipairs(class.Specific) do out.Specific[i] = copyRoom(room) end
    end
    return out
end

-- Writes an entry for every model into `tables` (vanilla's VehicleDistributions[1]); returns the number written and
-- the problems (a class vanilla does not have: that car gets no entry and spawns empty, as before - logged). An
-- entry already there (another mod, or a pack writing its own) is left alone.
function Distributions.buildVehicleLoot(tables, models)
    local built, problems = 0, {}
    if type(tables) ~= "table" then
        problems[1] = "VehicleDistributions[1] missing"
        Util.log("ERROR", { where = "Distributions.buildVehicleLoot", problem = problems[1] })
        return built, problems
    end
    local names = {}
    for name in pairs(models or {}) do names[#names + 1] = name end
    Util.sort(names, function(a, b) return a < b end)
    for _, name in ipairs(names) do
        local class = models[name].vehicleLoot
        local entry = tables[class]
        if tables[name] ~= nil then
            Util.log("DISTRIBUTION", { event = "vehicleLootKept", model = name })
        elseif type(entry) ~= "table" or type(entry.Normal) ~= "table" then
            problems[#problems + 1] = name .. ": no vanilla vehicle loot class " .. tostring(class)
            Util.log("ERROR", { where = "Distributions.buildVehicleLoot", model = name, vehicleLoot = tostring(class) })
        else
            tables[name] = Distributions.lootEntry(entry)
            built = built + 1
        end
    end
    return built, problems
end

function Distributions.onDistributionMerge()
    Distributions.lootBuilt, Distributions.lootProblems =
        Distributions.buildVehicleLoot(VehicleDistributions and VehicleDistributions[1], Registry.all())
end
Events.OnPostDistributionMerge.Add(Util.guard("vehicleLoot", Distributions.onDistributionMerge))

-- BaseVehicle sets isCreated before filling loot. Remember new vehicles from SpawnStart through SpawnEnd.
local newManualSpawns = setmetatable({}, { __mode = "k" })
function Distributions.vehicleManualRoll()
    return ZombRand(100)
end

local function rollManual(vehicle)
    local data = vehicle:getModData()
    if data.NEVManualRolled then return false end
    data.NEVManualRolled = true
    return Distributions.vehicleManualRoll() < 34
end

function Distributions.onVehicleContainerFilled(vehicle, container)
    local spawn = newManualSpawns[vehicle]
    if spawn and not spawn.firstContainer then
        spawn.firstContainer = container
        spawn.won = rollManual(vehicle)
    end
end

local function onFillVehicleManual(_, _, container)
    if not instanceof(container, "ItemContainer") then return end
    local part = container:getVehiclePart()
    local vehicle = part and part:getVehicle()
    if vehicle then Distributions.onVehicleContainerFilled(vehicle, container) end
end
Events.OnFillContainer.Add(Util.guardKeep("Distributions.onFillVehicleManual", onFillVehicleManual))

function Distributions.onSpawnEnd(vehicle)
    local spawn = newManualSpawns[vehicle]
    if not spawn then return end
    newManualSpawns[vehicle] = nil
    if not spawn.firstContainer then spawn.won = rollManual(vehicle) end
    if not spawn.won then return end

    -- Vanilla clears containers as it goes. Add the manual only after all containers have been filled.
    local container = spawn.firstContainer
    if spawn.loot.part then
        local part = vehicle:getPartById(spawn.loot.part)
        container = part and part:getItemContainer()
    elseif not container then
        -- Vanilla sometimes skips ordinary loot (e.g. junkyards); use the first container in part order.
        for i = 0, vehicle:getPartCount() - 1 do
            container = vehicle:getPartByIndex(i):getItemContainer()
            if container then break end
        end
    end
    if container then container:AddItem(spawn.loot.item) end
end
Events.OnSpawnVehicleEnd.Add(Util.guardKeep("Distributions.onSpawnEnd", Distributions.onSpawnEnd))

-- Old saves (#439, DESIGN 10.1b): every createPhysics (each load, a chunk coming back) runs randomizeContainers,
-- which empties and refills every container not yet searched (`explored`) and marks it searched. With no entry it
-- returned first, so a car of ours saved before this version can still have unsearched containers - with the entry,
-- reading it back would empty them (on a server the flag is not set when a player opens the container), the
-- player's things gone. A car read from a save (OnSpawnVehicleStart with isCreated() true, as Armor #392) has all its
-- containers marked searched first: old cars get nothing and lose nothing; the flag is saved, so later loads are the
-- same. A new car (isCreated() false) is left to vanilla. Only where the containers are filled (single player, the
-- server): a multiplayer client asks the server for a container's items only while it is unsearched
-- (ISInventoryPage.checkExplored), so marking its copy would hide them. Returns the number of containers marked.
-- #553 (F4: this ran over every part, about 70, on every load of every car - 75-94 us/s entering a lot of 30): once a
-- pass has found every container searched, the car's part count is kept in its modData (saved with it) and later
-- loads with the same count return before the parts. A save-game part added by a later version (DESIGN 10.1b, the
-- L6 roof rack) changes the count, so that load walks the parts again and marks it as before. Nothing else makes a
-- searched container unsearched on a car of ours (vanilla's softReset refills it in the same call, DESIGN 10.1b).
Distributions.MARKED_KEY = "NEVLibLootMarked"   -- vehicle modData: the part count of the last full pass
function Distributions.onSpawnStart(vehicle)
    if isClient and isClient() then return 0 end
    local cfg = Registry.get(vehicle)
    if not cfg then return 0 end
    if not vehicle:isCreated() then
        if cfg.manualLoot then newManualSpawns[vehicle] = { loot = cfg.manualLoot } end
        return 0
    end
    newManualSpawns[vehicle] = nil
    local md = vehicle:getModData()
    local count = vehicle:getPartCount()
    if md[Distributions.MARKED_KEY] == count then return 0 end
    local n = 0
    for i = 0, vehicle:getPartCount() - 1 do
        local part = vehicle:getPartByIndex(i)
        local c = part and part:getItemContainer()
        if c and not c:isExplored() then
            c:setExplored(true)
            n = n + 1
        end
    end
    md[Distributions.MARKED_KEY] = count
    return n
end
Events.OnSpawnVehicleStart.Add(Util.guardKeep("Distributions.onSpawnStart", Distributions.onSpawnStart))

return Distributions

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: portable power station: the
-- vanilla "hose + petrol can" for electric cars. A drainable item holding a
-- petrol can's worth of energy; charged on a powered square (generator power costs fuel per kWh), emptied into a
-- car's traction battery at its charging port. The timed actions (shared/NEVLib/PowerStationActions.lua) move energy in
-- steps through PowerStation.chargeStep / toCarStep.
require "NEVLib/Util"
require "NEVLib/Config"
require "NEVLib/Registry"
require "NEVLib/Battery"
require "NEVLib/Charging"

local Util, Config, Registry, Battery, Charging = NEVLib.Util, NEVLib.Config, NEVLib.Registry, NEVLib.Battery, NEVLib.Charging
local PowerStation = {}
NEVLib.PowerStation = PowerStation

PowerStation.ITEM = "NEVLib.PortablePowerStation"
-- Balance ("it does what the vanilla
-- petrol can does: charging time = filling time, weight = full weight"): the
-- vanilla PetrolCan holds 10 L (11.6 full: B42 fluids weigh 1 per litre),
-- ISTakeFuel fills it at 50 action units per litre and ISAddGasolineToVehicle
-- pours it at 25 per litre. Its energy follows
-- what a can does for a car, not its litres - a 10 L can refills a 50 L tank by
-- 1/5, so a station refills the middle BEV battery (100 kWh) by 1/5: 20 kWh.
-- Weight and times stay the can's; the power follows (chargeKW). A generator
-- charging it pays by the kWh like a car (Charging.fuelPerKWh: 20 kWh = 0.65 L);
-- a car receives it 1 : 1. Written as a literal: BEV mid / 5.
-- Timed action units per game minute: vanilla pump refuelling takes 50 units
-- per litre (ISRefuelFromGasPump) and measured 0.277 game minutes per litre,
-- so about 180 units per game minute.
PowerStation.TICKS_PER_MINUTE = 50 / 0.277
PowerStation.FUEL_L = 10              -- the petrol can it stands for: its times (not its energy)
PowerStation.CAPACITY_KWH = 20
PowerStation.CHARGE_MINUTES = PowerStation.FUEL_L * 50 / PowerStation.TICKS_PER_MINUTE     -- 2.77: empty -> full
PowerStation.DISCHARGE_MINUTES = PowerStation.FUEL_L * 25 / PowerStation.TICKS_PER_MINUTE  -- 1.39: full -> into a car

-- The two times above divided by the sandbox power station speed (default 1).
function PowerStation.chargeMinutes()
    return PowerStation.CHARGE_MINUTES / Config.get("PowerStationSpeed")
end

function PowerStation.dischargeMinutes()
    return PowerStation.DISCHARGE_MINUTES / Config.get("PowerStationSpeed")
end
PowerStation.SPAWN_MAX = 0.5          -- found with 0 - 50 % charge
PowerStation.FULL_EPS = 0.001         -- kWh: "full" tolerance (stored in 1 / 100000 steps)
PowerStation.STEP = 0.00001           -- drainable storage step (UseDelta of the station and the traction battery)

function PowerStation.isStation(item)
    return item ~= nil and item:getFullType() == PowerStation.ITEM
end

-- Carried by `player`: in the main inventory or in a bag he carries
-- (ItemContainer.contains does not look into bags, so a station in a backpack would have no menu). Vanilla walks up
-- the same way
-- (ISInventoryTransferAction: getOutermostContainer).
function PowerStation.carriedBy(player, item)
    local inv = player and player:getInventory()
    if not inv or not item then return false end
    if inv:contains(item) then return true end
    local c = item:getContainer()
    return c ~= nil and c:getOutermostContainer() == inv
end

-- The station an action works on. A placed one is taken from the
-- object on the ground: a multiplayer server rebuilds the action from what the
-- client sent (NetTimedAction.parse), and an item argument travels as
-- "container + id" - for a ground item the client's loot-pane floor list,
-- which only holds the 3 x 3 squares around the player, so a station further
-- away arrived as nil. The object travels by square + index, like vanilla's
-- ground actions. nil when the object holds no station (picked up meanwhile).
function PowerStation.actionItem(item, worldObj)
    if worldObj == nil then return item end
    if not instanceof(worldObj, "IsoWorldInventoryObject") then return nil end
    local placed = worldObj:getItem()
    if PowerStation.isStation(placed) then return placed end
    return nil
end

function PowerStation.kwh(item)
    return item:getCurrentUsesFloat() * PowerStation.CAPACITY_KWH
end

function PowerStation.setKwh(item, kwh)
    item:setUsedDelta(Util.clamp(kwh / PowerStation.CAPACITY_KWH, 0, 1))
end

-- Adds `delta` kWh to what the item holds now, in whole storage steps.
-- Reading the current value every time keeps two players working on one
-- station from overwriting each other (writing "start +- moved" would). What does not make a whole step is kept on
-- the item and added next time: a car battery's steps are not whole station steps, and
-- rounding every transfer the same way lost 0.13 kWh per full station.
-- Returns the kWh really added (negative when taken).
function PowerStation.addWhole(item, delta)
    local q = PowerStation.CAPACITY_KWH * PowerStation.STEP
    local md = item:getModData()
    local want = delta + (md.nevStepCarry or 0)
    local cur = PowerStation.kwh(item)
    local new = Util.clamp(cur + math.floor(want / q + 0.5) * q, 0, PowerStation.CAPACITY_KWH)
    PowerStation.setKwh(item, new)
    md.nevStepCarry = Util.clamp(want - (new - cur), -q, q)
    return new - cur
end

-- Found in loot with a random charge, once per item. Called from the
-- OnFillContainer event (server/NEVLib/Distributions.lua): an item script
-- OnCreate runs inside ScriptItem.InstanceItem, and
-- InventoryItemFactory.createItemInternal sets drainables to full (useDelta
-- 1.0) right after it; vanilla loot then randomizes 40 % of them
-- (ItemPickerJava.rollItem) and keeps shop stock full.
function PowerStation.onFound(item)
    if not item then return false end
    local md = item:getModData()
    if md.nevFound then return false end
    md.nevFound = true
    item:setUsedDelta(ZombRandFloat(0, PowerStation.SPAWN_MAX))
    return true
end

---------------------------------------------------------------------------
-- Charging the station (like the vanilla car battery charger: it must be placed on the ground, and the grid
-- only counts indoors; a generator powers it inside or outside)
---------------------------------------------------------------------------

-- Vanilla IsoCarBatteryCharger.update:161: haveElectricity() (generator) or
-- grid power in a room. A car's vehicle-to-load does not count - the generator branch
-- needs something Charging.payerFor finds (a vanilla generator, or another mod's power), and it skips the
-- vehicle-to-load ones.
-- Where its power comes from: "grid" (in a room), "other" (another mod's), "generator", or nil (not powered).
-- periodic: asked at every settlement of a running charge (Charging.payerFor).
function PowerStation.powerSource(sq, periodic)
    if sq == nil then return nil end
    if sq:hasGridPower() and sq:getRoom() ~= nil then return "grid" end
    if not sq:haveElectricity() then return nil end
    local payer = Charging.payerFor(sq, periodic)
    if payer == Charging.OTHER_POWER then return "other" end
    return payer ~= nil and "generator" or nil
end

function PowerStation.squarePowered(sq)
    return PowerStation.powerSource(sq) ~= nil
end

-- The generator paying for it, or nil (grid power in a room, another mod's power: free). Outdoors
-- before the shutoff the grid does not count, so a generator nearby pays. periodic: see Charging.payerFor.
function PowerStation.generatorFor(sq, periodic)
    if not sq or (sq:hasGridPower() and sq:getRoom() ~= nil) then return nil end
    if not sq:haveElectricity() then return nil end
    return Charging.findGenerator(sq, periodic)
end

-- Why it cannot be charged on `sq` (nil = it can); `sq` is where it is placed.
function PowerStation.cannotCharge(item, sq)
    if not PowerStation.isStation(item) then return "notSupported" end
    if PowerStation.kwh(item) >= PowerStation.CAPACITY_KWH - PowerStation.FULL_EPS then return "full" end
    if not PowerStation.squarePowered(sq) then return Charging.unpaidPowerReason(sq) or "stationNoPower" end
    local gen = PowerStation.generatorFor(sq)
    if gen then
        local left = Charging.kwhLeft(gen)
        if left and left <= 0 then return "stationNoPower" end
    end
    return nil
end

-- Minutes to fill it from its current charge.
function PowerStation.minutesToFull(item)
    local missing = PowerStation.CAPACITY_KWH - PowerStation.kwh(item)
    return math.max(0, missing / PowerStation.CAPACITY_KWH * PowerStation.chargeMinutes())
end

-- Put up to `kwh` in, limited by room and a generator's fuel (it pays by the
-- kWh). Whole storage steps only (addWhole): adding slivers
-- to the rounded stored value would drift. Returns the kWh
-- actually charged.
function PowerStation.chargeStep(item, sq, kwh)
    if kwh <= 0 or PowerStation.cannotCharge(item, sq) then return 0 end
    local cur = PowerStation.kwh(item)
    local room = PowerStation.CAPACITY_KWH - cur
    local add = math.min(kwh, room)
    local gen = PowerStation.generatorFor(sq)
    if gen then
        local most = Charging.kwhLeft(gen)
        if most then add = math.min(add, most) end
    end
    if add <= 0 then return 0 end
    add = PowerStation.addWhole(item, add)
    if gen and add > 0 then Charging.burnFuelKWh(gen, add) end
    return add
end

---------------------------------------------------------------------------
-- Giving its energy to a car
---------------------------------------------------------------------------

-- Why it cannot charge `vehicle` (nil = it can).
function PowerStation.cannotGive(item, vehicle)
    if not PowerStation.isStation(item) or not Registry.isNEV(vehicle) then return "notSupported" end
    if PowerStation.kwh(item) <= PowerStation.FULL_EPS then return "stationEmpty" end
    local soc, part = Battery.getSoc(vehicle)
    if not part then return "noBattery" end
    -- Not into a car powering the area (this path does not pass Charging.cannotStart). Any other car is fine: the
    -- station pays the same price per kWh as the car, so it bypasses nothing
    local v2l = NEVLib.State.get(vehicle).v2l
    if v2l and v2l.on then return "v2lOn" end
    if soc >= 0.999 then return "full" end
    return nil
end

-- Station kWh this transfer will take: what it has and the car can hold.
function PowerStation.transferable(item, vehicle)
    local soc, part = Battery.getSoc(vehicle)
    if not part then return 0 end
    local room = (1 - soc) * Battery.capacityKWh(vehicle)
    return math.max(0, math.min(PowerStation.kwh(item), room))
end

function PowerStation.minutesToGive(kwh)
    return kwh / PowerStation.CAPACITY_KWH * PowerStation.dischargeMinutes()
end

-- Move up to `kwh` (station kWh) into the car's battery. The battery's
-- pending minutes are settled first. The battery also holds
-- its charge in 1 / 100000 steps and other loads change it meanwhile, so only
-- whole battery steps are moved, and the station gives whole steps of its own
-- (addWhole); what does not fit stays with the caller for the next call.
-- Returns the station kWh taken.
function PowerStation.toCarStep(item, vehicle, kwh)
    if kwh <= 0 or PowerStation.cannotGive(item, vehicle) then return 0 end
    Battery.settle(vehicle, "powerStation")
    local cap = Battery.capacityKWh(vehicle)
    local q = cap * PowerStation.STEP
    local move = math.min(kwh, PowerStation.transferable(item, vehicle))
    move = math.floor(move / q + 1e-6) * q
    if move <= 0 then return 0 end
    local soc = Battery.getSoc(vehicle)
    Battery.setSoc(vehicle, soc + move / cap)
    return -PowerStation.addWhole(item, -move)
end

local function stationOn(sq)
    local objects = sq:getWorldObjects()
    for i = 0, objects:size() - 1 do
        local obj = objects:get(i)
        if PowerStation.isStation(obj:getItem()) then return obj end
    end
    return nil
end

-- Orthogonal neighbours first, then diagonal ones (same as Charging.sourceAt).
local NEIGHBOURS = { { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }

-- A power station placed on one of `squares` (IsoWorldInventoryObject), else
-- on a square next to one, or nil. A placed 3D item is often drawn across the
-- edge of its tile, so the right-click lands on the neighbour (as with the home charger).
function PowerStation.worldAt(squares)
    for _, sq in ipairs(squares) do
        local hit = stationOn(sq)
        if hit then return hit end
    end
    local cell = getCell()
    for _, sq in ipairs(squares) do
        for _, d in ipairs(NEIGHBOURS) do
            local n = cell:getGridSquare(sq:getX() + d[1], sq:getY() + d[2], sq:getZ())
            local hit = n and stationOn(n)
            if hit then return hit end
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Generator info window: a station charging on a
-- generator is listed like a charging car. The window only knows map
-- objects, so the charge actions register here while they run.
---------------------------------------------------------------------------

PowerStation.STALE_MS = 3000 -- an action not seen for this long is gone (cancelled without stop)
PowerStation.charging = {}

function PowerStation.chargeSeen(key, sq)
    PowerStation.charging[key] = { square = sq, seen = getTimestampMs() }
end

function PowerStation.chargeEnded(key)
    PowerStation.charging[key] = nil
end

-- Charging power while an action runs: the full capacity in chargeMinutes().
function PowerStation.chargeKW()
    return PowerStation.CAPACITY_KWH / (PowerStation.chargeMinutes() / 60)
end

-- Stations charging on `generator` and their fuel use in L/h. The info window asks every frame: read as a running
-- charge reads (periodic), so a station paused on a refusal is not scanned again each frame.
function PowerStation.generatorLoad(generator)
    local now, n = getTimestampMs(), 0
    for key, c in pairs(PowerStation.charging) do
        if now - c.seen > PowerStation.STALE_MS then
            PowerStation.charging[key] = nil
        elseif generator and PowerStation.generatorFor(c.square, true) == generator then
            n = n + 1
        end
    end
    return n, n * PowerStation.chargeKW() * Charging.fuelPerKWh()
end

---------------------------------------------------------------------------
-- One station, one car, like a charger. The car a station is giving to keeps a mark in its state: the station's item
-- id (the same InventoryItem whether carried or placed, so a station picked up and put down again is still the same
-- one) and the world hour it runs out by. The car's modData reaches every client (vehicle:transmitModData), so the
-- menu greys out a busy station the way a busy charger is (Charging.sourceBusy reads st.charge). A mark left behind
-- (a quit, a crash mid-transfer) runs out on its own: BUSY_MARGIN_H after the transfer's planned end.
---------------------------------------------------------------------------
PowerStation.BUSY_MARGIN_H = 0.25

local function worldHours()
    local gt = getGameTime and getGameTime()
    return gt and gt:getWorldAgeHours() or nil
end

function PowerStation.itemId(item)
    return item ~= nil and item.getID ~= nil and item:getID() or nil
end

-- The car records the station giving to it (where the energy moves: single player, the multiplayer server).
function PowerStation.markGiving(vehicle, item, minutes)
    local id = PowerStation.itemId(item)
    if not id or not vehicle then return end
    local now = worldHours()
    NEVLib.State.get(vehicle).stationGive = { id = id, untilH = now and (now + (minutes or 0) / 60 + PowerStation.BUSY_MARGIN_H) }
    if isServer and isServer() then vehicle:transmitModData() end
end

function PowerStation.clearGiving(vehicle, item)
    if not vehicle then return end
    local st = NEVLib.State.get(vehicle)
    local g = st.stationGive
    if g and (item == nil or g.id == PowerStation.itemId(item)) then
        st.stationGive = nil
        if isServer and isServer() then vehicle:transmitModData() end
    end
end

-- True when another NEV around `sq` (the placed station's square, or where its carrier stands) is being given to
-- by this very station. First come first served, like a charger: only a start asks, a running transfer goes on.
-- That car's port is within STATION_PORT_RANGE of the station and its centre within START_RANGE of its port.
function PowerStation.busyFor(item, vehicle, sq)
    local id = PowerStation.itemId(item)
    if not id or not sq then return false end
    local now = worldHours()
    local cell = getCell()
    local r = Charging.STATION_PORT_RANGE + Charging.START_RANGE
    for dy = -r, r do
        for dx = -r, r do
            local s = cell:getGridSquare(sq:getX() + dx, sq:getY() + dy, sq:getZ())
            local v = s and s:getVehicleContainer()
            if v and v ~= vehicle and Registry.isNEV(v) then
                local g = NEVLib.State.get(v).stationGive
                if g and g.id == id and (not now or not g.untilH or now <= g.untilH) then return true end
            end
        end
    end
    return false
end

function PowerStation.log(fields)
    Util.log("POWERSTATION", fields)
end

return PowerStation

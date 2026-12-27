-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: portable power station timed actions.
--  * NEVPowerStationChargeAction: charge it where it is placed on the ground
--    (like the vanilla car battery charger), standing next
--    to it - the station's square must be powered (PowerStation.squarePowered).
--  * NEVPowerStationToCarAction: empty it into a car at the charging port
--    (Menu walks the character there first, like plugging in a charger). The
--    station is in the inventory or placed on the ground (worldObj).
-- Energy moves while the action runs (by job progress), so an interrupted
-- action keeps what was already moved. Items store their charge in
-- 1 / 100000 steps rounded to the nearest (DrainableComboItem.
-- setCurrentUsesFloat); adding a sliver every frame to the rounded value would lose the same fraction of a step every
-- time - 0.04 kWh over a full charge, and "full" would never be reached. So energy moves in chunks of STEP_KWH as
-- whole storage steps added to the current value (two players on one station do not overwrite each other), and the
-- remainder is carried over to the next chunk.
--
-- Multiplayer: both are B42 network timed actions (they have
-- complete()), so the server runs them: it rebuilds them through new() and
-- moves the energy in complete() (all) / serverStop() (interrupted: by the
-- network progress), then sends the station's new charge to the clients.
-- While it runs the server also settles it every LIVE_MS by network progress
-- ("live", below), so the client's numbers move with the progress bar
-- instead of jumping at the end.
-- A multiplayer client only animates. Single player: energy
-- moves in update() / stop() / perform(), and complete() (called right
-- after perform()) does nothing there.
require "NEVLib/Util"
require "NEVLib/PowerStation"
require "NEVLib/Charging"
require "NEVLib/Net"
require "TimedActions/ISBaseTimedAction"

local Util, PowerStation = NEVLib.Util, NEVLib.PowerStation

local STEP_KWH = 0.02
local CARRY_KWH = 0.002   -- a remainder this small is a rounding carry, not "it fell short"

local function mpClient() return isClient ~= nil and isClient() end
local function mpServer() return isServer ~= nil and isServer() end

-- server: the station item's charge changed -> tell the clients
local function syncItem(item)
    if sendItemStats then pcall(sendItemStats, item) end
end

-- Multiplayer server, live settling: B42 runs no update() for a network
-- action on the server (NetTimedAction.update is empty), only serverStart /
-- complete / serverStop. serverStart() lists the action; OnTick (the server's
-- IngameState.update triggers it while players are on) settles every listed
-- action by its network progress each LIVE_MS - the same chunked advance
-- single player runs every frame - and sends the station's charge when it
-- moved. The car's battery syncs itself (Battery.setSoc ->
-- transmitPartUsedDelta). complete() / serverStop() take it off the list and
-- settle the rest.
local LIVE_MS = 500
local live = {}
local nextLive = 0

local function anyLive()
    for _ in pairs(live) do return true end   -- Kahlua has no next()
    return false
end

local function liveTick()
    if not anyLive() or not mpServer() then return end
    local now = getTimestampMs()
    if now < nextLive then return end
    nextLive = now + LIVE_MS
    for a in pairs(live) do
        local p = a.netAction and a.netAction:getProgress()
        if a.stopped or not p then
            live[a] = nil
        else
            local before = a.done
            local ok, err = pcall(a.advance, a, math.min(math.max(p, 0), 1), false)
            if not ok then
                live[a] = nil
                Util.log("ERROR", { where = "powerStationLive", msg = tostring(err) })
            elseif a.done ~= before then
                syncItem(a.item)
            end
        end
    end
end
if mpServer() then   -- Only the dedicated server has live actions
    Events.OnTick.Add(Util.guardKeep("powerStationLive", liveTick))
end

-- for the unit tests
-- One station, one car: another listed give-to-car action (it has a vehicle; charging the station itself has
-- none) is giving this very station - the server's own record, beside the cars' marks PowerStation.busyFor reads.
local function liveBusy(action)
    local id = PowerStation.itemId(action.item)
    if not id then return false end
    for a in pairs(live) do
        if a ~= action and a.vehicle ~= nil and not a.stopped and PowerStation.itemId(a.item) == id then return true end
    end
    return false
end

-- One station, one car: this station is already giving another car (the server's list, or a car's mark).
-- The place: a placed station's square, else the carrier's.
local function stationBusy(action)
    local sq = action.worldObj and action.worldObj:getSquare() or action.character:getCurrentSquare()
    return liveBusy(action) or PowerStation.busyFor(action.item, action.vehicle, sq)
end

NEVLib.PowerStationLive = { LIVE_MS = LIVE_MS, tick = liveTick, busy = liveBusy,
    listed = function(a) return live[a] == true end,
    reset = function() live = {}; nextLive = 0 end }

local function ticksFor(minutes)
    return math.max(30, math.floor(minutes * PowerStation.TICKS_PER_MINUTE + 0.5))
end

-- Shared progress bookkeeping: what the progress asks for so far goes into
-- `pending`; `move(kwh)` is called with whole chunks (or the rest at the end)
-- and returns what was really moved; a tiny remainder is carried to the next
-- chunk. Returns false when it fell short (full, no power, empty...).
local function advance(self, progress, final, move)
    local target = self.planned * math.min(1, progress)
    self.pending = self.pending + math.max(0, target - self.asked)
    self.asked = math.max(self.asked, target)
    if self.pending < STEP_KWH and not (final and self.pending > 1e-9) then return true end
    local want = self.pending
    local got, skip = move(want)
    if skip then   -- paused (power away for a moment): what the progress asked meanwhile is not charged, not a failure
        self.pending = 0
        return true
    end
    self.done = self.done + got
    self.pending = want - got
    if self.pending <= CARRY_KWH then
        if final then self.pending = 0 end
        return true
    end
    self.pending = 0
    return false
end

---------------------------------------------------------------------------
-- Charge the station
---------------------------------------------------------------------------
NEVPowerStationChargeAction = ISBaseTimedAction:derive("NEVPowerStationChargeAction")

function NEVPowerStationChargeAction:isValid()
    if self.item == nil then return false end   -- No station on the object the server found
    local sq = self.worldObj:getSquare()
    if sq == nil or self.worldObj:getItem() ~= self.item then return false end
    -- the server checks the distance too (same limit as the give-to-car action)
    return Util.dist(self.character:getX(), self.character:getY(), sq:getX(), sq:getY()) <= NEVLib.Net.NEAR_TILES
end

function NEVPowerStationChargeAction:waitToStart()
    self.character:faceThisObject(self.worldObj)
    return self.character:shouldBeTurning()
end

function NEVPowerStationChargeAction:start()
    self:setActionAnim("Loot")
    -- the station sits on the floor: crouch like vanilla picking an item off
    -- the ground (ISGrabItemAction.lua:52); without it the loot animation is
    -- played standing
    self:setAnimVariable("LootPosition", "Low")
    PowerStation.chargeSeen(self, self.square)   -- generator info window
end

-- Another mod's power away for a moment (Charging.otherPowerGrace, the same rule as a car's charge): the action goes on
-- but charges nothing until it is back; it stops when the power stays away. Power last from the grid or a vanilla
-- generator: stops at once, as before. Single player (update / stop / perform) and the server (live / complete /
-- serverStop) all settle through here. Once stopped it moves nothing more: a multiplayer server cannot end the action
-- itself, so complete() / serverStop() still come and would otherwise charge the rest when the power is back.
function NEVPowerStationChargeAction:advance(progress, final)
    if self.stopped then return end
    local ok = advance(self, progress, final, function(kwh)
        local src = PowerStation.powerSource(self.square, true)
        if NEVLib.Charging.otherPowerGrace(self.lost, self, src, self.src) then return 0, true end
        if src then self.src = src end
        return PowerStation.chargeStep(self.item, self.square, kwh)
    end)
    if not ok then
        self.stopped = PowerStation.cannotCharge(self.item, self.square) or "noPower"
        if not mpServer() then self:forceStop() end
    end
end

function NEVPowerStationChargeAction:update()
    PowerStation.chargeSeen(self, self.square)
    if not mpClient() then self:advance(self:getJobDelta(), false) end
end

function NEVPowerStationChargeAction:stop()
    if not mpClient() then
        pcall(self.advance, self, self:getJobDelta(), true)   -- keep what the progress paid for
        PowerStation.log({ event = "charge", done = self.done, stopped = self.stopped or "interrupted" })
    end
    PowerStation.chargeEnded(self)
    ISBaseTimedAction.stop(self)
end

function NEVPowerStationChargeAction:perform()
    if not mpClient() then
        local ok, err = pcall(self.advance, self, 1, true)
        if not ok then Util.log("ERROR", { where = "powerStationCharge", msg = tostring(err) }) end
        PowerStation.log({ event = "charge", done = self.done, kwh = PowerStation.kwh(self.item) })
    end
    PowerStation.chargeEnded(self)
    ISBaseTimedAction.perform(self)
end

function NEVPowerStationChargeAction:serverStart()
    live[self] = true
end

-- multiplayer server: the rest of the charge / an interrupted one by its progress
function NEVPowerStationChargeAction:complete()
    if mpServer() then
        live[self] = nil
        local ok, err = pcall(self.advance, self, 1, true)
        if not ok then Util.log("ERROR", { where = "powerStationCharge", msg = tostring(err) }) end
        syncItem(self.item)
        PowerStation.log({ event = "charge", done = self.done, kwh = PowerStation.kwh(self.item), via = "server" })
    end
    return true
end

function NEVPowerStationChargeAction:serverStop()
    live[self] = nil
    pcall(self.advance, self, self.netAction and self.netAction:getProgress() or 0, true)
    syncItem(self.item)
    PowerStation.log({ event = "charge", done = self.done, stopped = self.stopped or "interrupted", via = "server" })
end

function NEVPowerStationChargeAction:getDuration()
    return ticksFor(self.item and PowerStation.minutesToFull(self.item) or 0)
end

-- worldObj: the station placed on the ground (IsoWorldInventoryObject); the
-- station is taken from it (the item argument can arrive as nil on a
-- multiplayer server, PowerStation.actionItem). No station there -> invalid.
function NEVPowerStationChargeAction:new(character, item, worldObj)
    local o = ISBaseTimedAction.new(self, character)
    o.item = worldObj and PowerStation.actionItem(item, worldObj)
    o.worldObj = worldObj
    o.square = o.item and worldObj:getSquare()
    o.startKwh = o.item and PowerStation.kwh(o.item) or 0   -- not "start": that would hide the start() method (Java rawgets it)
    o.planned = o.item and PowerStation.CAPACITY_KWH - o.startKwh or 0
    o.asked, o.pending, o.done = 0, 0, 0
    o.src = o.square and PowerStation.powerSource(o.square)   -- where its power last came from (the pause rule)
    o.lost = {}
    o.maxTime = o:getDuration()
    return o
end

---------------------------------------------------------------------------
-- Give its energy to a car
---------------------------------------------------------------------------
NEVPowerStationToCarAction = ISBaseTimedAction:derive("NEVPowerStationToCarAction")

-- The station is still where it was picked from: in the inventory, or (placed)
-- the same world object still on a square.
function NEVPowerStationToCarAction:stationThere()
    if self.worldObj then
        return self.worldObj:getSquare() ~= nil and self.worldObj:getItem() == self.item
    end
    return PowerStation.carriedBy(self.character, self.item)
end

-- Also on the server: the character must be near the car, and
-- a placed station must reach its charging port, whatever the client sent.
function NEVPowerStationToCarAction:isValid()
    if self.vehicle == nil or self.item == nil or not self:stationThere() then return false end
    if self.area and not self.vehicle:isInArea(self.area, self.character) then return false end
    if Util.dist(self.character:getX(), self.character:getY(), self.vehicle:getX(), self.vehicle:getY()) > NEVLib.Net.NEAR_TILES then
        return false
    end
    if self.worldObj and not NEVLib.Charging.portReaches(self.vehicle, self.worldObj:getSquare(), "station") then return false end
    -- One station, one car: before it starts, in single player (the client's menu greyed it out already; on a
    -- multiplayer server isValid never runs for a network action - serverStart decides there). A transfer that
    -- started is never cut.
    if not self.begun and not mpClient() and stationBusy(self) then
        self.stopped = "sourceBusy"
        return false
    end
    return true
end

function NEVPowerStationToCarAction:waitToStart()
    self.character:faceThisObject(self.vehicle)
    return self.character:shouldBeTurning()
end

function NEVPowerStationToCarAction:start()
    self:setActionAnim("VehicleWorkOnMid")
    if not mpClient() then
        self.begun = true
        PowerStation.markGiving(self.vehicle, self.item, PowerStation.minutesToGive(self.planned))
    end
end

function NEVPowerStationToCarAction:advance(progress, final)
    local ok = advance(self, progress, final, function(kwh)
        return PowerStation.toCarStep(self.item, self.vehicle, kwh)
    end)
    if not ok then
        self.stopped = PowerStation.cannotGive(self.item, self.vehicle) or "full"
        if not mpServer() then self:forceStop() end
    end
end

function NEVPowerStationToCarAction:update()
    self.character:faceThisObject(self.vehicle)
    if not mpClient() then self:advance(self:getJobDelta(), false) end
end

function NEVPowerStationToCarAction:stop()
    if not mpClient() then
        PowerStation.clearGiving(self.vehicle, self.item)
        pcall(self.advance, self, self:getJobDelta(), true)
        PowerStation.log({ event = "toCar", done = self.done, stopped = self.stopped or "interrupted" })
    end
    ISBaseTimedAction.stop(self)
end

function NEVPowerStationToCarAction:perform()
    local gave = self.planned
    if not mpClient() then
        PowerStation.clearGiving(self.vehicle, self.item)
        local ok, err = pcall(self.advance, self, 1, true)
        if not ok then Util.log("ERROR", { where = "powerStationToCar", msg = tostring(err) }) end
        PowerStation.log({ event = "toCar", done = self.done, left = PowerStation.kwh(self.item) })
        gave = self.done
    end
    if gave > 0 and HaloTextHelper then
        HaloTextHelper.addText(self.character, Util.text("IGUI_NEV_PowerStationGave", string.format("%.1f", gave)))
    end
    ISBaseTimedAction.perform(self)
end

-- One station, one car on the multiplayer server: B42 never calls isValid for a
-- network action there (NetTimedAction.isValid is false and unused; NetTimedActionPacket.processServer starts it at
-- once), so the check is here. Busy: not listed, no mark, nothing moves; forceComplete ends it now and complete()
-- answers false -> the server rejects it -> the client force-stops (LuaTimedActionNew.update, ActionManager.isRejected).
function NEVPowerStationToCarAction:serverStart()
    if stationBusy(self) then
        self.stopped = "sourceBusy"
        PowerStation.log({ event = "toCar", done = 0, stopped = "sourceBusy", via = "server",
            car = self.vehicle and self.vehicle:getId() })
        if self.netAction then self.netAction:forceComplete() end
        return
    end
    self.begun = true
    live[self] = true
    PowerStation.markGiving(self.vehicle, self.item, PowerStation.minutesToGive(self.planned))
end

-- multiplayer server: the rest of the transfer / an interrupted one by its progress
function NEVPowerStationToCarAction:complete()
    if self.stopped == "sourceBusy" and not self.begun then return false end   -- refused in serverStart
    if mpServer() then
        live[self] = nil
        PowerStation.clearGiving(self.vehicle, self.item)
        local ok, err = pcall(self.advance, self, 1, true)
        if not ok then Util.log("ERROR", { where = "powerStationToCar", msg = tostring(err) }) end
        syncItem(self.item)
        PowerStation.log({ event = "toCar", done = self.done, left = PowerStation.kwh(self.item), via = "server" })
    end
    return true
end

function NEVPowerStationToCarAction:serverStop()
    if self.stopped == "sourceBusy" and not self.begun then return end
    live[self] = nil
    PowerStation.clearGiving(self.vehicle, self.item)
    pcall(self.advance, self, self.netAction and self.netAction:getProgress() or 0, true)
    syncItem(self.item)
    PowerStation.log({ event = "toCar", done = self.done, stopped = self.stopped or "interrupted", via = "server" })
end

function NEVPowerStationToCarAction:getDuration()
    return ticksFor(PowerStation.minutesToGive(self.planned))
end

-- worldObj: the placed station (IsoWorldInventoryObject), nil when carried;
-- a placed station is taken from it (PowerStation.actionItem).
function NEVPowerStationToCarAction:new(character, vehicle, area, item, worldObj)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle = vehicle
    o.area = area
    o.item = PowerStation.actionItem(item, worldObj)
    o.worldObj = worldObj
    o.startKwh = o.item and PowerStation.kwh(o.item) or 0   -- not "start": that would hide the start() method (Java rawgets it)
    o.planned = o.item and vehicle and PowerStation.transferable(o.item, vehicle) or 0
    o.asked, o.pending, o.done = 0, 0, 0
    o.maxTime = o:getDuration()
    return o
end

return NEVPowerStationChargeAction

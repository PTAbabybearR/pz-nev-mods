-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: client event wiring - seat changes drive power on / off, the air filter runs per player update, and loaded
-- NEVs that have something running (fridge, charging, camping, range extender) are kept
-- updating (see Parts.updateMotor / Parts.kickTracked).
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Power"
require "NEVLib/Parts"
require "NEVLib/AirFilter"
require "NEVLib/Net"
require "NEVLib/Schedule"
require "NEVLib/V2L"

local Util, Registry, Power, Parts, AirFilter, Net =
    NEVLib.Util, NEVLib.Registry, NEVLib.Power, NEVLib.Parts, NEVLib.AirFilter, NEVLib.Net
local Events_ = {}
NEVLib.ClientEvents = Events_

local lastVehicle = {} -- character -> vehicle it was last seated in (OnExitVehicle fires after unseating)

-- Multiplayer client: the server owns the power state, so seat
-- changes, the 1 s check and the gas pedal are reported to it; single player
-- and the host decide right here.
local function mpClient() return isClient and isClient() end
local function report(vehicle, chr, why, running)
    Net.run("evaluatePower", vehicle, { why = why, running = running }, chr)
end

local function onEnter(chr)
    local vehicle = chr:getVehicle()
    if not vehicle or not Registry.isNEV(vehicle) then return end
    lastVehicle[chr] = vehicle
    if mpClient() then return report(vehicle, chr, "enter") end
    Power.onSeated(vehicle, chr, "enter")
end

local function onSwitchSeat(chr)
    local vehicle = chr:getVehicle()
    if vehicle and Registry.isNEV(vehicle) then
        lastVehicle[chr] = vehicle
        if mpClient() then return report(vehicle, chr, "switchSeat") end
        Power.onSeated(vehicle, chr, "switchSeat")
    end
end

local function onExit(chr)
    local vehicle = lastVehicle[chr]
    lastVehicle[chr] = nil
    if vehicle then
        if mpClient() then return report(vehicle, chr, "exit") end
        local target, blocker = Power.evaluate(vehicle, "exit")
        Power.seatLog("exit", vehicle, chr, { target = target, blocker = blocker or "none" })
    end
end

-- Every frame while the local player sits in a NEV: that vehicle is watched for vanilla's
-- gas-pedal start (Power.onFrame). The game seats the character about 2.5 s
-- before OnEnterVehicle fires (the event waits for the enter animation), so the first frame in a new vehicle counts
-- as sitting down (why=seated). Once a second it is re-decided, so hotwiring, picking
-- up the key or a recharged battery power the car without re-seating.
-- On foot (or in another car) nothing runs per frame: a look every SEAT_MS hooks the per-frame watch once the local
-- player sits in a NEV, and the watch unhooks itself when they leave it. The client fires OnTick about 244 times a
-- second; on foot two Java calls every tick cost more than all of this module's work in a car. SEAT_MS is far
-- inside the 2.5 s before the player can drive.
Events_.SEAT_MS = 50
local nextCheck = 0
local frameMem = {}
local seatPlayer, seatIn = nil, nil   -- what AirFilter.seat was last told
-- hooks the filter (AirFilter.seat), told only when the player or its seated state changed (telling it every
-- frame would double the cost of the tick)
local function noteSeat(player, vehicle)
    local inVehicle = vehicle ~= nil and not player:isDead()
    if player ~= seatPlayer or inVehicle ~= seatIn then
        seatPlayer, seatIn = player, inVehicle
        AirFilter.seat(player, inVehicle)
    end
end

local tickHooked = false
local hookTick

local function onTick()
    local player = getPlayer()
    local vehicle = player and player:getVehicle()
    noteSeat(player, vehicle)
    if not vehicle or not Registry.isNEV(vehicle) then
        frameMem = {}
        hookTick(false)
        return
    end
    local seatedNow = frameMem.vehicle ~= vehicle
    lastVehicle[player] = vehicle
    Parts.applyLimp(vehicle)   -- empty-battery speed limit, physics runs here
    Parts.applyRegen(vehicle, player)
    local now = getTimestampMs()
    if mpClient() then
        -- pedal: vanilla's start request reached the server; ask it to power on
        if seatedNow then frameMem.vehicle = vehicle end
        if vehicle:isEngineStarted() and not vehicle:isEngineRunning() and now >= (frameMem.nextPedal or 0) then
            frameMem.nextPedal = now + 500
            report(vehicle, player, "pedal")
        end
        if seatedNow then
            report(vehicle, player, "seated")
            nextCheck = now + 1000
        elseif now >= nextCheck then
            nextCheck = now + 1000
            -- What this client sees; the server re-sends the engine state when it differs (Net.resyncEngine)
            report(vehicle, player, "tick", vehicle:isEngineRunning())
        end
        return
    end
    Power.onFrame(vehicle, frameMem)
    if seatedNow then
        Power.onSeated(vehicle, player, "seated")
        nextCheck = now + 1000
        return
    end
    if now < nextCheck then return end
    nextCheck = now + 1000
    Power.evaluate(vehicle, "tick")
end
-- core: keeps running after an error, logged at most once a minute
local tickFn = Util.guardKeep("powerTick", onTick)
hookTick = function(on)
    if on == tickHooked then return end
    tickHooked = on
    -- removing the running OnTick from inside it is safe (as in DashRoute and EngineSound)
    if on then Events.OnTick.Add(tickFn) else Events.OnTick.Remove(tickFn) end
end

-- Every SEAT_MS while the per-frame watch is off: the seated state, and the watch hooked once in a NEV. Its first
-- frame runs right here (the frame of sitting down); if the game also runs the callback just added in this same tick,
-- that second run finds the seat already noted and does nothing more.
local function lookSeat()
    if tickHooked then return end
    local player = getPlayer()
    local vehicle = player and player:getVehicle()
    noteSeat(player, vehicle)
    if vehicle and Registry.isNEV(vehicle) then
        hookTick(true)
        tickFn()
    end
end

-- Every game minute in single player: the part-update kick over the loaded NEVs (Parts.kickTracked; the server does
-- it on a server, server/NEVLib/Server.lua). A multiplayer client runs no part updates, so it does nothing.
Events_.kick = function() if not mpClient() then Parts.kickTracked() end end

local function everyMinute() Events_.kick() end

local guard = Util.guard
Events.OnEnterVehicle.Add(guard("onEnter", onEnter))
Events.OnSwitchVehicleSeat.Add(guard("onSwitchSeat", onSwitchSeat))
Events.OnExitVehicle.Add(guard("onExit", onExit))
NEVLib.Schedule.every("powerSeatLook", Events_.SEAT_MS, lookSeat)
Events.EveryOneMinute.Add(guard("kick", everyMinute))
-- airFilter: shared/NEVLib/AirFilter.lua; hooked while a local player sits in a vehicle (the
-- tick above, and this look for the other split-screen players)
NEVLib.Schedule.every("airFilterSeats", AirFilter.LOOK_MS, AirFilter.lookSeats)
-- a local player's building cleared before vanilla's toxicity damage of the same frame, from
-- OnPlayerUpdate - hooked only while a local player is indoors and it can matter (a building of ours, the hour's
-- window, asleep; none on foot outdoors). The look every V2L.LOOK_MS hooks and unhooks; every game minute
-- arms the hour's window (single player and a multiplayer client; a dedicated server loads no client/).
NEVLib.Schedule.every("v2lIndoors", NEVLib.V2L.LOOK_MS, NEVLib.V2L.lookIndoors)
Events.EveryOneMinute.Add(NEVLib.Util.guardKeep("v2lMinute", NEVLib.V2L.everyMinute))

return Events_

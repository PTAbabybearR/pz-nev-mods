-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: the simulated engine sound heard inside an NEV. Everybody in the car hears it; it follows the speed and the
-- pedal. Which sound a car makes is a vehicle setting; the sounds and how their loops are mixed are in
-- shared/NEVLib/EngineSounds.lua, this file decides when to play and drives the emitters. Client only and local only:
-- every client plays it for the car its own players sit in, nothing is networked, no world sound (zombies hear the
-- noise the powertrain makes, not this).
--
-- The emitter is taken from the world and owned: a free emitter stays in IsoWorld.currentEmitters,
-- which the world ticks every 30 ms and, once empty, clears and hands to the next caller (IsoWorld:3090-3101); a
-- stale reference would then move someone else's sound. Like the vanilla generator (IsoGenerator:719-720, :441-442):
-- takeOwnershipOfEmitter right away, tick it ourselves, returnOwnershipOfEmitter when done.
-- Not the car's own emitter: BaseVehicle.updateSounds overwrites the parameters every frame.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Schedule"
require "NEVLib/State"
require "NEVLib/EngineSounds"

local Util, Registry, Schedule, State, Sounds =
    NEVLib.Util, NEVLib.Registry, NEVLib.Schedule, NEVLib.State, NEVLib.EngineSounds
local EngineSound = {}
NEVLib.EngineSound = EngineSound

EngineSound.PREFIX = "NEVEngine_"                -- our sounds in nev_engine_sounds.txt: PREFIX .. the loop's name
EngineSound.CHECK_MS = 250                       -- start / restart check while nothing has to be fed every frame
EngineSound.STEP_MS = 15                         -- the mix is tuned at 60 steps a second; a fast client ticks 244 times
EngineSound.STANDING_KMH = 1
EngineSound.CRUISE_THROTTLE = 0.5

-- vehicle -> { id = the sound, es = { owned emitters }, hs = { handles }, at = time of the last step,
--              mix = the mix of the loops, hot = the emitter of the start-up sound }
local playing = {}
local count = 0      -- entries in playing
local COLD = "cold"
local known = {}     -- cars local players sit in: vehicle -> COLD while unpowered, else the sound last started in it

-- The load, 0 or 1 as the sounds were tuned. Cruise control on: 1, the same for driver and
-- passengers. Only the driver's client knows the switch; it writes the throttle as exactly 0.5 every frame then
-- (CarController.update), so a passenger's client takes a throttle that stays at 0.5 for cruise.
-- A local driver: the pedal (isGas || isGasR of
-- this client's keys). A passenger's client has no keys of the driver, but the throttle comes with the vehicle
-- physics packet (VehiclePhysicsPacket:180, VehicleManager:268): a ramp, +-multiplier/30 a frame, 1 -> 0 in about
-- 0.62 s (CarController:241-255), so not "above 0" but its trend: up = 1,
-- down or 0 = 0, unchanged = the last Load (an interpolation buffer that ran dry holds a middle value,
-- VehicleInterpolation:239). s = this car's entry in playing: the last throttle read (s.thr) and Load (s.load); no
-- last read (just started, just moved from the driver's seat, cruise just off) = "above 0" once. The driver's and
-- the cruise branch neither read nor keep it.
function EngineSound.load(vehicle, driverHere, s)
    if vehicle:isRegulator() then s.thr = nil; return 1 end
    if driverHere then s.thr = nil; return vehicle:isGasPedalPressed() and 1 or 0 end
    local thr, last = vehicle:getThrottle(), s.thr
    local load
    if thr <= 0 then load = 0
    elseif last == nil then load = 1
    elseif thr > last then load = 1
    elseif thr < last then load = 0
    elseif thr == EngineSound.CRUISE_THROTTLE then load = 1
    else load = s.load end
    s.thr, s.load = thr, load
    return load
end

-- The vehicle setting (on the car, every car remembers its own, the same for everybody in it).
-- Read only: State.get would write the table on this client.
function EngineSound.chosen(vehicle) return Sounds.chosen(vehicle:getModData()[State.KEY]) end

-- Our loops are plain 2D sounds, which the engine does not silence for a deaf character
local function deaf(player) return CharacterTrait ~= nil and player:hasTrait(CharacterTrait.DEAF) == true end

-- Should this local player's car sound? Seated in a registered NEV that is powered for driving, a sound chosen, and
-- the player awake, alive and hearing; not while towed (the car is not driving itself) or out of the world.
function EngineSound.wanted(player, vehicle)
    return Registry.get(vehicle) ~= nil and vehicle:isEngineRunning() and not player:isDead() and not player:isAsleep()
        and vehicle:getVehicleTowedBy() == nil and vehicle:getSquare() ~= nil
        and EngineSound.chosen(vehicle) ~= Sounds.OFF and not deaf(player)
end

-- vehicle -> true when a local player drives it, false when only passengers; one sound a car for split screen
local function wantedCars()
    local cars = nil
    for n = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(n)
        local v = p and p:getVehicle()
        if v and EngineSound.wanted(p, v) then
            cars = cars or {}
            cars[v] = cars[v] or v:getDriver() == p
        end
    end
    return cars
end

local function call(e, fn, ...)
    local ok, r = pcall(fn, e, ...)
    if ok then return true, r end
    return false
end

-- the tick while something plays (EngineSound.tick below). Even while paused: OnTick stops then, and a loop of ours
-- would go on at its last volume (the pause in SoundManager holds events, not plain files).
local tickFn = Util.guardKeep("engineSoundTick", function() EngineSound.tick() end)

local function giveBack(e)
    local world = getWorld()
    call(world, world.returnOwnershipOfEmitter, e)
end

-- Stop and give the emitters back. A failed stopSoundLocal could leave the loop running: try stopAll once and log.
local function stop(vehicle)
    local s = playing[vehicle]
    if not s then return end
    playing[vehicle] = nil
    count = count - 1
    for i, e in ipairs(s.es) do
        for _, h in ipairs(s.hs[i]) do
            if not call(e, e.stopSoundLocal, h) then
                Util.log("ENGINESOUND", { event = "stopFailed", stopAll = (call(e, e.stopAll)) })
                break
            end
        end
        giveBack(e)
    end
    -- removing the running tick from inside it is safe: Event.trigger steps back when its closure is gone
    if count == 0 then Events.OnTickEvenPaused.Remove(tickFn) end
end

-- One owned emitter playing `names` (all from the same moment). Returns its place in s.es, nil when a sound failed.
local function open(vehicle, s, names)
    local world = getWorld()
    local ok, e = call(world, world.getFreeEmitter, vehicle:getX(), vehicle:getY(), vehicle:getZ())
    if not ok or not e then return nil end
    call(world, world.takeOwnershipOfEmitter, e)
    local n = #s.es + 1
    s.es[n], s.hs[n] = e, {}
    for i, name in ipairs(names) do
        local played, h = call(e, e.playSoundImpl, name, vehicle:getSquare())
        if not played or not h or h == 0 then return nil end
        s.hs[n][i] = h
    end
    return n
end

-- Our loops: an emitter for each pitch (setPitch changes every sound of an emitter), all started in this one call -
-- the four rev ranges of a fuel engine cancel each other out unless they run in step.
local function openLoops(vehicle, s, theme, withStart)
    local names, slot = {}, {}
    for i = 1, #theme.emitters do names[i] = {} end
    for i, l in ipairs(theme.layers) do
        local g = names[l[2]]
        g[#g + 1] = EngineSound.PREFIX .. l[1]
        slot[i] = { l[2], #g }
    end
    for i = 1, #names do
        if not open(vehicle, s, names[i]) then return false end
    end
    s.slot = slot
    if withStart then
        s.hot = open(vehicle, s, { EngineSound.PREFIX .. theme.start })
        if not s.hot then return false end
    end
    s.mix = Sounds.newMix(theme, withStart, math.abs(vehicle:getCurrentSpeedKmHour()))
    return true
end

-- The start-up sound: only standing still, and only as the car wakes up - for its driver (getting in is what powers
-- it) and for passengers who were already waiting inside. Also when the driver picks another sound: a preview. Not
-- when the same sound comes back after a pause or a nap.
local function start(vehicle, driverHere)
    local theme = Sounds.byId[EngineSound.chosen(vehicle)]
    local s = { id = theme.id, es = {}, hs = {} }
    if count == 0 then Events.OnTickEvenPaused.Add(tickFn) end
    playing[vehicle] = s
    count = count + 1
    local standing = math.abs(vehicle:getCurrentSpeedKmHour()) < EngineSound.STANDING_KMH
    local last = known[vehicle]
    local ok = openLoops(vehicle, s, theme, standing and last ~= theme.id and (driverHere or last == COLD))
    known[vehicle] = theme.id
    if not ok then stop(vehicle) end
end

-- A plain file ignores the volume options, so the vehicle engine slider (0..10) is applied here. Position 0, 0 is the
-- engine's own mark for "not in the world": the same in both ears wherever the camera is.
-- setPitch writes a log line for a handle it finds and sets the pitch of the whole emitter either way, so it gets a
-- handle that is none.
local NO_HANDLE = -1
local function feedLoops(s, dt, kmh, load)
    local mix, es, hs = s.mix, s.es, s.hs
    Sounds.step(mix, dt, kmh, load)
    local slider = getCore():getOptionVehicleEngineVolume() / 10
    for i, at in ipairs(s.slot) do es[at[1]]:setVolume(hs[at[1]][at[2]], mix.vol[i] * slider) end
    for i = 1, #mix.pitch do es[i]:setPitch(NO_HANDLE, mix.pitch[i]) end
    if s.hot then es[s.hot]:setVolume(hs[s.hot][1], mix.t.startVol * slider) end
    for i = 1, #es do
        es[i]:setPos(0, 0, 0)
        es[i]:tick()
    end
end

-- One step, when it is due. False: something threw, stop this sound (the next check tries again); the reason is logged
-- once, a lasting fault would write it four times a second.
local failed = false
local function try(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and not failed then
        failed = true
        Util.log("ENGINESOUND", { event = "feedFailed", error = tostring(err) })
    end
    return ok
end

local function feed(vehicle, s, driverHere)
    local now = getTimestampMs()
    local dt = s.at and now - s.at or EngineSound.STEP_MS
    if dt >= 0 and dt < EngineSound.STEP_MS then return true end
    s.at = now
    local kmh = math.abs(vehicle:getCurrentSpeedKmHour())
    local load = EngineSound.load(vehicle, driverHere, s)
    -- after a hitch, or the clock set back, go on from here instead of catching up
    if dt < 0 then dt = EngineSound.STEP_MS end
    return try(feedLoops, s, math.min(dt, 100) / 1000, kmh, load)
end

-- Every frame while something plays: stop what is no longer wanted the same frame, feed the rest. Paused: silence,
-- the next check after the pause starts it again.
-- (stops are collected first: playing is not changed while pairs walks it, Kahlua's table gives no guarantee)
function EngineSound.tick()
    local cars, gone = not isGamePaused() and wantedCars() or nil, nil
    for v, s in pairs(playing) do
        local driverHere = cars and cars[v]
        if driverHere == nil or not feed(v, s, driverHere) then
            gone = gone or {}; gone[#gone + 1] = v
        end
    end
    if gone then for _, v in ipairs(gone) do stop(v) end end
end

-- The start-up sound has played out: its emitter, always the last one, goes back
local function dropStart(s)
    local n = s.hot
    if not n or select(2, call(s.es[n], s.es[n].isPlaying, s.hs[n][1])) then return end
    giveBack(s.es[n])
    s.es[n], s.hs[n] = nil, nil
    s.hot = nil
end

local function updateKnown()
    local now = {}
    for n = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(n)
        local v = p and p:getVehicle()
        if v and Registry.get(v) then
            if v:isEngineRunning() then now[v] = known[v] else now[v] = COLD end
        end
    end
    known = now
end

-- Every CHECK_MS: start what is wanted; another sound chosen, or a sound that ended by itself (owned, the emitter is
-- not reclaimed, and feeding a dead handle would go on for ever), is started again.
function EngineSound.check()
    local cars, gone = wantedCars(), nil
    for v, s in pairs(playing) do
        if not (cars and cars[v] ~= nil) or EngineSound.chosen(v) ~= s.id
            or not select(2, call(s.es[1], s.es[1].isPlaying, s.hs[1][1])) then
            gone = gone or {}; gone[#gone + 1] = v
        else
            dropStart(s)
        end
    end
    if gone then for _, v in ipairs(gone) do stop(v) end end
    if cars then
        for v, driverHere in pairs(cars) do
            if not playing[v] then start(v, driverHere) end
        end
    end
    updateKnown()
end
Schedule.every("engineSound", EngineSound.CHECK_MS, EngineSound.check)

-- tests
EngineSound.tickFn = tickFn
function EngineSound.playing() return playing end
function EngineSound.reset()
    known, failed = {}, false
    local all = {}
    for v in pairs(playing) do all[#all + 1] = v end
    for _, v in ipairs(all) do stop(v) end
end

return EngineSound

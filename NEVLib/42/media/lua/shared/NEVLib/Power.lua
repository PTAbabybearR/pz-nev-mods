-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: power on / off instead of ignition, plus camping
-- mode's "cabin powered, engine off" state.
--
-- Three states:
--   drive   : engine Running (engineDoRunning, no start-up)
--   camping : engine off (no 8-tile engine noise), cabin systems powered
--   off     : engine off, every device off except the fridge (unless the
--             vehicle setting exitAllOff is on) and the headlights (when the
--             vehicle setting keepLights is on); the device state is
--             remembered and restored on the next power-on
-- No manual power on / off (getting in powers on, the last one out powers off); manualOn is the menu's power-on.
-- Power.evaluate() picks the target state from the situation and performs
-- the transition. It is called on seat changes, menu actions, camping
-- changes, an empty battery and periodically for the driven vehicle.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Battery"
require "NEVLib/Powertrain"
require "NEVLib/Screen"

local Util, Registry, State, Battery = NEVLib.Util, NEVLib.Registry, NEVLib.State, NEVLib.Battery
local Power = {}
NEVLib.Power = Power

---------------------------------------------------------------------------
-- Pure decision
---------------------------------------------------------------------------

-- s = { current = "drive"|"camping"|"off", occupants, driverCanPower,
--       camping, soc, motorOk, batteryPresent, rexAvailable, v2l }
-- rexAvailable: a range extender with fuel can supply the car, so an empty
-- battery does not stop it: battery or fuel, either one non-empty, and the car drives.
-- v2l: the car powers its area (V2L): a real blocker, not
-- like camping - requestDrive does not end it, the driver is refused.
-- returns target state and, when the driver cannot power on, the reason.
function Power.decide(s)
    -- camping needs the battery it runs on (removed while camping)
    if s.camping and s.batteryPresent then return "camping" end
    local blocker = nil
    if s.v2l then
        blocker = "v2l"
    elseif not s.batteryPresent then
        blocker = "noBattery"
    elseif not s.motorOk then
        blocker = "motorBroken"
    elseif s.soc <= 0 and not s.rexAvailable then
        blocker = "noCharge"
    end
    if s.current == "drive" then
        if blocker then return "off", blocker end
        if s.occupants == 0 then return "off", nil end
        return "drive", nil
    end
    if not s.driverCanPower then return "off", nil end
    if blocker then return "off", blocker end
    return "drive", nil
end

---------------------------------------------------------------------------
-- Reading the vehicle
---------------------------------------------------------------------------

function Power.occupants(vehicle)
    local n = 0
    for seat = 0, vehicle:getMaxPassengers() - 1 do
        if vehicle:getCharacter(seat) then n = n + 1 end
    end
    return n
end

-- Driver seated with the key on them (keyless entry), key in the ignition,
-- hotwired, or the vanilla "easy use" sandbox option.
function Power.driverCanPower(vehicle)
    local driver = vehicle:getDriver()
    if not driver then return false end
    if vehicle:isHotwired() or vehicle:isKeysInIgnition() then return true end
    if SandboxVars and SandboxVars.VehicleEasyUse then return true end
    return driver:getInventory():haveThisKeyId(vehicle:getKeyId()) ~= nil
end

function Power.current(vehicle)
    if vehicle:isEngineRunning() then return "drive" end
    if State.get(vehicle).camping then return "camping" end
    return "off"
end

function Power.situation(vehicle)
    local st = State.get(vehicle)
    local soc, bpart = Battery.getSoc(vehicle)
    local motor = vehicle:getPartById("Engine")
    return {
        current = Power.current(vehicle),
        occupants = Power.occupants(vehicle),
        driverCanPower = Power.driverCanPower(vehicle),
        camping = st.camping == true,
        soc = soc,
        motorOk = motor ~= nil and motor:getCondition() > 0,
        batteryPresent = bpart ~= nil,
        rexAvailable = Power.rexAvailable(vehicle),
        v2l = st.v2l ~= nil and st.v2l.on == true,
    }
end

-- EREV with a working range extender and fuel in the tank.
function Power.rexAvailable(vehicle)
    local cfg = Registry.get(vehicle)
    if not cfg or cfg.powertrain ~= "EREV" then return false end
    local rp = vehicle:getPartById("NEVRangeExtender")
    if not rp or not rp:getInventoryItem() or rp:getCondition() <= 0 then return false end
    local gas = vehicle:getPartById("GasTank")
    return gas ~= nil and gas:getInventoryItem() ~= nil and gas:getContainerContentAmount() > 0
end

---------------------------------------------------------------------------
-- Devices remembered across power-off
---------------------------------------------------------------------------

-- 车里的每一块屏：fn(零件, 设备数据)
local function eachScreen(vehicle, fn)
    for _, id in ipairs(NEVLib.Screen.PART_IDS) do
        local part = vehicle:getPartById(id)
        local rd = part and part:getDeviceData()
        if rd then fn(part, rd) end
    end
end

local function heaterData(vehicle)
    local heater = vehicle:getPartById("Heater")
    return heater and heater:getModData()
end

-- in multiplayer this runs on the server, and what it changes there has to reach the clients. The
-- heater is the Heater part's modData: sent with transmitPartModData (a no-op off a server). The radio / screen is
-- the Radio part's DeviceData, whose setters send nothing from a server (DeviceData.transmitDeviceDataState is
-- client-only): the server tells every client (NEVLib "radio"; a client without the car ignores it, and one that
-- loads it later gets the part's saved state) and Power.applyRadio sets it there without sending it back.
-- The headlights (setHeadlightsOn flags the vehicle update) and the fridge (Fridge.setOn) carry their own sync.
local function sendHeater(vehicle)
    vehicle:transmitPartModData(vehicle:getPartById("Heater"))
end

local function sendRadio(vehicle, part, rd)
    if not (isServer and isServer()) or not sendServerCommand then return end
    sendServerCommand("NEVLib", "radio", { vehicle = vehicle:getId(), part = part:getId(), on = rd:getIsTurnedOn() == true,
                                           channel = rd:getChannel(), volume = rd:getDeviceVolume() })
end

-- Client side of the "radio" message (client/NEVLib/ServerCommands.lua): the raw setters change this client's copy
-- only, like vanilla's own RadioDeviceDataState handler does (DeviceData.receiveDeviceDataStatePacket).
function Power.applyRadio(args)
    if type(args) ~= "table" or type(args.vehicle) ~= "number" or not getVehicleById then return end
    local vehicle = getVehicleById(args.vehicle)
    local id = args.part or NEVLib.Screen.PART_ID
    if id ~= NEVLib.Screen.PART_ID and id ~= NEVLib.Screen.REAR_PART_ID then return end
    local part = vehicle and vehicle:getPartById(id)
    local rd = part and part:getDeviceData()
    if not rd then return end
    if type(args.channel) == "number" then rd:setChannelRaw(args.channel) end
    if type(args.volume) == "number" then rd:setDeviceVolumeRaw(args.volume) end
    rd:setTurnedOnRaw(args.on == true)
end

-- 存档里的键：前排屏的不能改，老存档里就是它
local SNAP_KEYS = { [NEVLib.Screen.PART_ID] = "radio", [NEVLib.Screen.REAR_PART_ID] = "rearScreen" }

function Power.snapshot(vehicle)
    local snap = { headlights = vehicle:getHeadlightsOn() }
    eachScreen(vehicle, function(part, rd)
        local k = SNAP_KEYS[part:getId()]
        snap[k] = rd:getIsTurnedOn()
        snap[k .. "Channel"] = rd:getChannel()
        snap[k .. "Volume"] = rd:getDeviceVolume()
    end)
    local hd = heaterData(vehicle)
    if hd then
        snap.heater = hd.active == true
        snap.heaterTemp = hd.temperature
    end
    return snap
end

-- Headlights left on at power-off: the vehicle setting keepLights, when nobody is left
-- inside (the setting is "after leaving": a power-off with someone still seated - motor broken, key taken - turns
-- them off), unless "leaving turns off every device" is on too (it wins) or the charge is already below the line they
-- go off at. Below LIGHTS_OFF_SOC they go off while powered off (Parts.updateBattery), the line camping leaves at.
Power.LIGHTS_OFF_SOC = NEVLib.Powertrain.CAMPING_EXIT_SOC
function Power.keepsLights(st, soc, occupants)
    return st.keepLights == true and occupants == 0 and st.exitAllOff ~= true and soc >= Power.LIGHTS_OFF_SOC
end

-- Vanilla's headlight drain with the engine off: Vehicles.Update.Headlight takes 0.000025 of
-- the battery per minute for each lit headlight part, and VehicleUtils.chargeBattery adds that delta twice. A part
-- is lit with an item in it (and its light) while the battery has charge (Update.Headlight: not with
-- getBatteryCharge() <= 0, so a battery taken out leaves nothing lit). Battery share `minutes`
-- of them take.
Power.HEADLIGHT_DRAIN = 0.00005
Power.HEADLIGHT_PARTS = { "HeadlightLeft", "HeadlightRight", "HeadlightRearLeft", "HeadlightRearRight" }
function Power.lightsDrainSoc(vehicle, minutes)
    if not vehicle:getHeadlightsOn() or vehicle:getBatteryCharge() <= 0 then return 0 end
    local n = 0
    for _, id in ipairs(Power.HEADLIGHT_PARTS) do
        local p = vehicle:getPartById(id)
        if p and p:getLight() and p:getInventoryItem() then n = n + 1 end
    end
    return n * Power.HEADLIGHT_DRAIN * minutes
end

function Power.screenOff(vehicle, part)
    local rd = part:getDeviceData()
    if not rd then return end
    -- infotainment screen: a playing tape stops and stays inside (StopPlayMedia sends itself)
    if rd:isPlayingMedia() then rd:StopPlayMedia() end
    if rd:getIsTurnedOn() then
        rd:setIsTurnedOn(false)
        sendRadio(vehicle, part, rd)
    end
end

function Power.devicesOff(vehicle, keepLights)
    if not keepLights then vehicle:setHeadlightsOn(false) end
    eachScreen(vehicle, function(part) Power.screenOff(vehicle, part) end)
    local hd = heaterData(vehicle)
    if hd and hd.active then
        hd.active = false
        sendHeater(vehicle)   -- camping -> off: no engine shut-down clears it on the clients
    end
end

function Power.restore(vehicle, snap)
    if not snap then return end
    if snap.headlights then vehicle:setHeadlightsOn(true) end
    eachScreen(vehicle, function(part, rd)
        local k = SNAP_KEYS[part:getId()]
        if not snap[k] then return end
        if snap[k .. "Channel"] then rd:setChannel(snap[k .. "Channel"]) end
        if snap[k .. "Volume"] then rd:setDeviceVolume(snap[k .. "Volume"]) end
        rd:setIsTurnedOn(true)
        sendRadio(vehicle, part, rd)
    end)
    local hd = heaterData(vehicle)
    if hd and snap.heater then
        hd.active = true
        if snap.heaterTemp ~= nil then hd.temperature = snap.heaterTemp end
        sendHeater(vehicle)
    end
    if snap.fridge and NEVLib.Fridge and NEVLib.Fridge.part(vehicle) then NEVLib.Fridge.setOn(vehicle, true) end
end

---------------------------------------------------------------------------
-- Transitions
---------------------------------------------------------------------------

local REASON_TEXT = {
    noBattery = "IGUI_NEV_NoBattery",
    motorBroken = "IGUI_NEV_MotorBroken",
    noCharge = "IGUI_NEV_NoCharge",
    v2l = "IGUI_NEV_Reason_V2LOn",
}

function Power.reasonKey(reason)
    return REASON_TEXT[reason]
end

function Power.reasonText(reason)
    return REASON_TEXT[reason] and Util.text(REASON_TEXT[reason]) or nil
end

-- Floating text over `chr`: a translation key, translated where it is shown.
-- A multiplayer server has no HaloTextHelper and no mod translations
-- (GameServer loads them before mods), so it sends the key to that player; client/NEVLib/ServerCommands.lua
-- shows it.
local function tell(chr, key, bad)
    if not chr or not key then return end
    if isServer and isServer() then
        if sendServerCommand then sendServerCommand(chr, "NEVLib", "tell", { key = key, bad = bad == true }) end
        return
    end
    if not HaloTextHelper then return end
    local text = Util.text(key)
    if bad then HaloTextHelper.addBadText(chr, text) else HaloTextHelper.addText(chr, text) end
end
Power.tell = tell

local function enter(vehicle, from, to, st)
    if to ~= "off" then st.poweredOnce = true end   -- The fridge works from the first power-on
    if to == "drive" then
        vehicle:engineDoRunning()
        if from == "off" then
            Power.restore(vehicle, st.snap)
            st.snap = nil
        end
    elseif to == "camping" then
        if from == "drive" then
            -- vanilla's shut-down clears the heater on every side (BaseVehicle.onEngineStateChanged,
            -- ShuttingDown), but camping keeps the cabin powered and the heater working: put it back
            -- and send it (a client parses the engine state before the part modData of the same vehicle update)
            local hd = heaterData(vehicle)
            local heaterOn = hd ~= nil and hd.active == true
            vehicle:engineDoShuttingDown()
            if heaterOn and not hd.active then
                hd.active = true
                sendHeater(vehicle)
            end
        end
        if from == "off" then
            Power.restore(vehicle, st.snap)
            st.snap = nil
        end
    else -- off
        st.snap = Power.snapshot(vehicle)
        Power.devicesOff(vehicle, Power.keepsLights(st, (Battery.getSoc(vehicle)), Power.occupants(vehicle)))
        -- vehicle setting "leaving turns off every device": the
        -- fridge too, back on at the next power-on like the other devices
        local Fridge = NEVLib.Fridge
        if st.exitAllOff and Fridge and Fridge.part(vehicle) and Fridge.isOn(Fridge.part(vehicle)) then
            st.snap.fridge = true
            Fridge.setOn(vehicle, false)
        end
        if from == "drive" then vehicle:engineDoShuttingDown() end
        st.rexOn = false
    end
end

-- Re-decide and apply. Returns the new state and the refusal reason (if the
-- driver is seated and could not power on). `from` overrides the current
-- state when the caller just changed what it is derived from (camping flag).
function Power.evaluate(vehicle, why, from)
    if not Registry.isNEV(vehicle) then return nil end
    Battery.settle(vehicle, why) -- energy up to date before the state may change
    local st = State.get(vehicle)
    local s = Power.situation(vehicle)
    if from then s.current = from end
    -- the engine runs although camping keeps it off: something outside our
    -- menus started it (vanilla gas pedal, another mod) -> the driver wants
    -- to drive. Entering camping from drive passes from = "drive".
    if st.camping and s.current == "drive" and why ~= "campingOn" then
        return Power.requestDrive(vehicle, vehicle:getDriver(), why)
    end
    local target, blocker = Power.decide(s)
    if target ~= s.current then
        enter(vehicle, s.current, target, st)
        Util.log("POWER", { from = s.current, to = target, why = why or "?", soc = s.soc,
                            occupants = s.occupants, blocker = blocker or "none" })
    end
    return target, blocker
end

-- The driver asked to drive: the power-on menu / dashboard engine button
-- while camping, or the vanilla start sequence (gas pedal). When the car can
-- power on and camping ends (with a notice);
-- otherwise nothing changes, a vanilla start in progress is stopped and the
-- reason is shown.
function Power.requestDrive(vehicle, chr, why)
    Battery.settle(vehicle, why)
    local st = State.get(vehicle)
    local s = Power.situation(vehicle)
    s.camping = false
    if s.current == "camping" then s.current = "off" end
    local target, blocker = Power.decide(s)
    if target ~= "drive" then
        if vehicle:isEngineStarted() or vehicle:isEngineRunning() then vehicle:engineDoShuttingDown() end
        Util.log("POWER", { event = "driveRefused", why = why or "?", blocker = blocker or "none",
                            camping = st.camping == true })
        if blocker then tell(chr, Power.reasonKey(blocker), true) end
        return Power.current(vehicle), blocker
    end
    local wasCamping = st.camping == true
    if wasCamping then
        st.camping = false
        Util.log("CAMPING", { on = false, why = why or "?", soc = s.soc })
        tell(chr, "IGUI_NEV_CampingExited", false)
    end
    return Power.evaluate(vehicle, why, wasCamping and "camping" or nil)
end

-- Seat changes: every decision is logged with its inputs, so that a car that does not power on tells why.
function Power.seatLog(event, vehicle, chr, extra)
    local driver = vehicle:getDriver()
    local inv = chr and chr:getInventory()
    local fields = {
        event = event, isDriver = driver ~= nil and driver == chr, hasDriver = driver ~= nil,
        keyOnBody = inv ~= nil and inv:haveThisKeyId(vehicle:getKeyId()) ~= nil,
        keyInIgnition = vehicle:isKeysInIgnition() == true, hotwired = vehicle:isHotwired() == true,
        easyUse = SandboxVars ~= nil and SandboxVars.VehicleEasyUse == true,
        soc = (Battery.getSoc(vehicle)), running = vehicle:isEngineRunning() == true,
    }
    local st = State.get(vehicle)
    fields.camping = st.camping == true
    for k, v in pairs(extra or {}) do fields[k] = v end
    Util.log("SEAT", fields)
end

function Power.onSeated(vehicle, chr, event)
    if not Registry.isNEV(vehicle) then return end
    local target, blocker = Power.evaluate(vehicle, "seat")
    Power.seatLog(event or "seat", vehicle, chr, { target = target, blocker = blocker or "none" })
    if target ~= "drive" and blocker and vehicle:getDriver() == chr then
        tell(chr, Power.reasonKey(blocker), true)
    end
    NEVLib.ZeroGravity.resume(chr)
end

function Power.manualOn(vehicle, chr)
    local st = State.get(vehicle)
    if st.camping then return Power.requestDrive(vehicle, chr, "powerOn") end
    local target, blocker = Power.evaluate(vehicle, "manualOn")
    if target ~= "drive" and blocker then tell(chr, Power.reasonKey(blocker), true) end
    return target, blocker
end

---------------------------------------------------------------------------
-- Per-frame watch of the vehicle the local player sits in.
-- Pressing the gas pedal with the engine off makes Java's CarController call
-- BaseVehicle.tryStartEngine directly (no Lua): it takes 2.5 % off the
-- battery item - our traction battery - on every attempt, then runs the
-- vanilla start sequence. We give the 2.5 % back and treat the start as
-- "the driver wants to drive" instead of fighting it every second (each round of that would lose charge).
---------------------------------------------------------------------------

Power.STARTER_DRAIN = 0.025 -- BaseVehicle.tryStartEngine: currentCharge - 0.025f
Power.STARTER_BAND = 0.001  -- our own draw in one frame is far below this

-- Did the SOC change between two frames look like vanilla's starter drain?
function Power.isStarterDrain(prevSoc, soc)
    if not prevSoc or not soc then return false end
    local d = prevSoc - soc
    if math.abs(d - Power.STARTER_DRAIN) <= Power.STARTER_BAND then return true end
    -- below 2.5 % the drain is clamped at 0
    return soc <= 0 and prevSoc > 0 and prevSoc <= Power.STARTER_DRAIN + Power.STARTER_BAND
end

-- `mem` is the caller's memory between frames ({} at first).
function Power.onFrame(vehicle, mem)
    local soc = (Battery.getSoc(vehicle))
    local running = vehicle:isEngineRunning()
    if mem.vehicle == vehicle and not mem.running and not running and Power.isStarterDrain(mem.soc, soc) then
        Battery.setSoc(vehicle, mem.soc)
        Util.log("STARTER", { event = "refund", soc = mem.soc, drained = mem.soc - soc })
        soc = mem.soc
    end
    if not running and vehicle:isEngineStarted() then
        -- 读档时，存档前在运转的车由原版重放一次启动，停在 StartingSuccess；
        -- 驾驶座没人时这不是踩油门，直接回到运转。只看驾驶座会放过「启动失败
        -- 的同一刻换到后排」，所以还要看这个状态，其余一律按踩油门判。
        if not vehicle:getDriver() and tostring(vehicle:getEngineState()) == "StartingSuccess" then
            vehicle:engineDoRunning()
            Util.log("POWER", { event = "restoreRunning", why = "reload" })
        else
            -- we never use the vanilla start sequence: someone pressed the pedal
            Power.requestDrive(vehicle, vehicle:getDriver(), "pedal")
        end
        running = vehicle:isEngineRunning()
        soc = (Battery.getSoc(vehicle))
    end
    mem.vehicle, mem.soc, mem.running = vehicle, soc, running
end

return Power

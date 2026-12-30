-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: vehicle part Lua functions referenced from the vehicle scripts.
-- Java calls a part's update with the minutes since its last update; after
-- the area was unloaded that is one large catch-up value.
-- Vanilla Vehicles.* lives in server/ and is looked up at call time only.
require "NEVLib/Util"
require "NEVLib/Config"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Battery"
require "NEVLib/Powertrain"
require "NEVLib/Power"
require "NEVLib/Charging"
require "NEVLib/Camping"
require "NEVLib/Fridge"
require "NEVLib/Screen"
require "NEVLib/V2L"

local Util, Config, Registry, State, Battery, Powertrain, Power, Charging, Camping, Fridge =
    NEVLib.Util, NEVLib.Config, NEVLib.Registry, NEVLib.State, NEVLib.Battery, NEVLib.Powertrain, NEVLib.Power,
    NEVLib.Charging, NEVLib.Camping, NEVLib.Fridge
local V2L = NEVLib.V2L
local Parts = {}
NEVLib.Parts = Parts

Parts.REX_ID = "NEVRangeExtender"
Parts.REX_WEAR_MINUTES = 120 -- one condition point per 2 running hours
Parts.LIVE_UPDATE_MAX = 5    -- minutes: longer intervals are catch-ups (no sound, no regen)
-- The pedestrian monitor (client NEVLib/ZombieMonitor) works only while the car is powered and
-- then draws this, like the screen in the battery update and x AccessoryEnergyUse (powered only, billed with the
-- cabin devices). 1/6 of a vanilla television's generator load = half the screen (Screen.KW, 1/3): a few cameras and
-- their processor, about half a 15.7 in. screen.
Parts.MONITOR_KW = Registry.VANILLA_TV_LOAD * Registry.VANILLA_LOAD_KW / 6

-- What the pedestrian monitor draws now: Parts.MONITOR_KW while the car is powered (driving or camping), else 0.
function Parts.monitorKW(vehicle)
    if Battery.isPowered(vehicle) then return Parts.MONITOR_KW end
    return 0
end

local function vanilla(kind, name)
    local t = Vehicles and Vehicles[kind]
    return t and t[name]
end

local function tellDriver(vehicle, key, bad)
    local chr = vehicle:getDriver()
    if chr then Power.tell(chr, key, bad) end
end
Parts.tellDriver = tellDriver
-- the fridge module stays standalone; the library tells the driver about a reopen
Fridge.onReopen = function(vehicle) tellDriver(vehicle, "IGUI_NEV_FridgeReopened") end

---------------------------------------------------------------------------
-- Traction battery: all energy flows of the vehicle are settled here
---------------------------------------------------------------------------

-- Uninstall test of the traction battery: vanilla's
-- rule (not while the engine runs, Vehicles.UninstallTest.Battery) plus not
-- while camping, charging or powering the area (V2L) - the parked car uses
-- the battery then too.
-- Without the vanilla test (renamed in a game update) nothing is removable,
-- which shows up at once instead of silently allowing it.
function Parts.batteryUninstallTest(vehicle, part, chr)
    local base = vanilla("UninstallTest", "Battery")
    if not base or not base(vehicle, part, chr) then return false end
    local st = State.get(vehicle)
    return st.camping ~= true and st.charge == nil and not (st.v2l and st.v2l.on)
end

-- The battery item is gone (debug uninstall, another player, ...) although
-- the test above forbids it while camping / charging: leave both states so
-- nothing keeps running on a missing battery. The settles inside are no-ops
-- here (the part's lastUpdated is already now, Util.settlePart).
-- What it ended is sent to the clients here: the battery update returns right after this (no
-- battery item) and never reaches its own send, so their menus, the charger's look and the camping seats would keep
-- the old state. Sent only when the synced state did change (the battery update's own signature) - nothing for a car
-- that had nothing on.
function Parts.batteryGone(vehicle)
    local st = State.get(vehicle)
    local sign = Parts.syncSignature
    local sig0 = sign(st)
    if st.charge then Charging.stop(vehicle, "noBattery") end
    if st.camping then Camping.set(vehicle, false, "noBattery") end
    if st.v2l and st.v2l.on then V2L.stop(vehicle, "noBattery") end
    if isServer and isServer() and sign(st) ~= sig0 then vehicle:transmitModData() end
end

Parts.createBattery = Battery.create

local function fuelOf(vehicle)
    local gas = vehicle:getPartById("GasTank")
    if not gas or not gas:getInventoryItem() then return 0, nil end
    return gas:getContainerContentAmount(), gas
end

local function rexHealthy(vehicle)
    local rp = vehicle:getPartById(Parts.REX_ID)
    return rp ~= nil and rp:getInventoryItem() ~= nil and rp:getCondition() > 0
end

-- Seat count for the "nobody inside" rule below. Replaceable only so the
-- server self test can drive a car on an empty server (no player to seat).
function Parts.occupantCount(vehicle)
    return Power.occupants(vehicle)
end

-- 车自己现在用的电（kW）：行驶、暖风、露营、其他电器（中控屏、行人监控、零重力座椅）。
-- 冰箱和车灯不在这里：它们各自直接扣电池。
function Parts.loads(vehicle)
    local cfg, acc = Registry.get(vehicle), Config.get("AccessoryEnergyUse")
    local running = vehicle:isEngineRunning()
    local camping = State.get(vehicle).camping == true and not running
    local heater = vehicle:getPartById("Heater")
    local hd = heater and heater:getModData()
    local heaterActive = hd ~= nil and hd.active == true
    return running and Powertrain.driveKW(cfg, math.abs(vehicle:getCurrentSpeedKmHour())) or 0,
        (running and heaterActive) and cfg.heaterKW * acc or 0,
        camping and Camping.loadKW(cfg, heaterActive, hd and hd.temperature) or 0,
        (NEVLib.Screen.drawKW(vehicle) + Parts.monitorKW(vehicle) + NEVLib.ZeroGravity.drawKW(vehicle)) * acc
end

-- 上面几项加冰箱
function Parts.drawKW(vehicle)
    local drive, heater, camping, accessory = Parts.loads(vehicle)
    local fp = Fridge.part(vehicle)
    local fridge = Fridge.isOn(fp) and not Fridge.isPaused(fp) and Fridge.kw(vehicle) or 0
    return drive + heater + camping + accessory + fridge
end

-- 断电后还亮着的车灯，原版自己扣的那份
function Parts.lightsKW(vehicle)
    if vehicle:isEngineRunning() then return 0 end
    return Power.lightsDrainSoc(vehicle, 1) * 60 * Battery.capacityKWh(vehicle)
end

function Parts.updateBattery(vehicle, part, elapsedMinutes)
    -- vanilla Vehicles.Update.Battery also drives the lightbar; keep that
    local lightbar = vanilla("Update", "Lightbar")
    if lightbar then lightbar(vehicle, part, elapsedMinutes) end
    local cfg = Registry.get(vehicle)
    local item = part:getInventoryItem()
    if cfg and not item then Parts.batteryGone(vehicle) end
    if not cfg or not item or elapsedMinutes <= 0 then return end

    local st = State.get(vehicle)
    local sig0 = Parts.syncSignature(st)
    local live = elapsedMinutes <= Parts.LIVE_UPDATE_MAX
    local running = vehicle:isEngineRunning()
    local camping = st.camping == true and not running
    local speed = math.abs(vehicle:getCurrentSpeedKmHour())
    local cap = Powertrain.capacityKWh(cfg, part:getCondition(), Registry.installedBatteryKWh(vehicle))

    local chargeKW, stopReason = Charging.check(vehicle, cfg, cap)
    if stopReason then
        Charging.stop(vehicle, stopReason)
        chargeKW = 0
    end
    -- powering the area (V2L): what vanilla's generator burnt since the last write, in kWh; the
    -- checks inside may end the mode first (moved, generator gone)
    local v2lKWh, v2lGen, v2lEmptied = V2L.beforeUpdate(vehicle)
    local v2lOn = v2lGen ~= nil

    -- parked recharge: powered off, not camping, not charging and
    -- below 3 % -> the range extender may run until its hold rule stops it (fuel priority 20 % + the band);
    -- only a start below 3 % counts, a car parked while its extender ran does not keep charging by itself
    -- with fuel and a working range extender only; without them the trigger would set and clear itself on every update
    local parked = cfg.powertrain == "EREV" and not running and not camping and st.charge == nil and not v2lOn
        and fuelOf(vehicle) > 0 and rexHealthy(vehicle)
    if not parked then
        st.parkedRex = nil
    elseif Battery.getSoc(vehicle) < Powertrain.EV_REX_SOC then
        if not st.parkedRex then Util.log("REX", { event = "parkedStart", soc = Battery.getSoc(vehicle) }) end
        st.parkedRex = true
    end

    local rex = nil
    local fuel, gas = 0, nil
    if cfg.powertrain == "EREV" then
        fuel, gas = fuelOf(vehicle)
        rex = { mode = st.mode, holdSoc = st.holdSoc, speed = speed,
                wasOn = st.rexOn == true, fuelL = fuel, kw = Powertrain.rexOutputKW(cfg, st.mode),
                fuelKWhPerL = Powertrain.fuelKWhPerL(cfg), healthy = rexHealthy(vehicle),
                allowed = running or camping or st.parkedRex == true or v2lOn,
                parked = not running and not camping and not v2lOn,
                floor = v2lOn and V2L.rexFloor(V2L.cutoff()) or nil }
    end

    -- 先认出发电机再补电：补电可能正好把它的油用光、关掉，之后就找不到它了，会被当成不限量
    local charge = chargeKW > 0 and st.charge or nil
    local generator = charge and Charging.generatorFor(Charging.sourceSquare(charge)) or nil
    if charge then Charging.refill(vehicle) end
    local soc0 = Battery.getSoc(vehicle) -- the exact charge, not the item's whole steps
    -- charging on generator power (a home charger or a DC fast charger it powers) runs as far as the generator's fuel
    -- pays for, by the kWh at the library's one price; grid power is free
    local chargeKWhMax = generator and Charging.kwhLeft(generator) or nil
    -- energy-mode rules by charge: switch before the range
    -- extender decides, so it runs in the mode the charge allows
    if rex and NEVLib.EnergyMode then
        local m = NEVLib.EnergyMode.enforce(vehicle, soc0)
        if m then rex.mode = m; rex.holdSoc = st.holdSoc end
    end
    local driveKW, heaterKW, campingKW, accessoryKW = Parts.loads(vehicle)
    local out = Powertrain.simulate({
        soc = soc0, capKWh = cap, minutes = elapsedMinutes,
        driveKW = driveKW, heaterKW = heaterKW, campingKW = campingKW, accessoryKW = accessoryKW,
        chargeKW = chargeKW, chargeKWhMax = chargeKWhMax, rex = rex,
    })
    -- 充电暂停（桩那一格没加载）时是 0，以前剩的不留着
    if st.charge then Charging.setSpare(st.charge, chargeKW * elapsedMinutes / 60 - out.chargedKWh) end

    local soc = out.soc
    if out.rexMinutes > 0 then st.rexRunPending = (st.rexRunPending or 0) + out.rexMinutes end
    local regen = 0
    if running and live and speed < (st.lastSpeed or 0) and not vehicle:isGasPedalPressed() then
        regen = Powertrain.regenKWh(cfg, st.lastSpeed, speed)
        soc = math.min(1, soc + regen / cap)
    elseif running and live and speed > (st.lastSpeed or 0) then
        -- speeding up costs the kinetic energy gained
        soc = math.max(0, soc - Powertrain.accelKWh(cfg, st.lastSpeed or 0, speed) / cap)
    end
    if v2lKWh > 0 then soc = math.max(0, soc - v2lKWh / cap) end
    Battery.setSoc(vehicle, soc)

    -- empty battery, range extender running: limit the speed to what it
    -- generates; lifted once the charge is back above 1 %
    if running and out.limited then
        local limit = Powertrain.limpSpeed(cfg, out.genKW - heaterKW - accessoryKW)
        if not st.limpKmh then
            tellDriver(vehicle, "IGUI_NEV_LimpMode", true)
            Util.log("REX", { event = "limp", kmh = limit, gen = out.genKW })
        end
        st.limpKmh = math.floor(limit + 0.5)
    elseif st.limpKmh and (not running or soc >= Powertrain.LIMP_RELEASE_SOC) then
        st.limpKmh = nil
        Util.log("REX", { event = "limpEnd", soc = soc })
    end

    if gas and out.fuelUsedL > 0 then
        gas:setContainerContentAmount(math.max(0, fuel - out.fuelUsedL), false, true)
        vehicle:transmitPartModData(gas)
    end

    -- range extender state, fallback notice, noise
    if rex then
        if out.rexOn ~= (st.rexOn == true) then
            Util.log("REX", { on = out.rexOn, mode = st.mode, soc = soc, fuel = fuel - out.fuelUsedL, speed = speed })
        end
        st.rexOn = out.rexOn
        if out.parkedRex then st.parkedRex = true end
        if st.parkedRex and not out.rexOn then
            st.parkedRex = nil
            Util.log("REX", { event = "parkedEnd", soc = soc })
        end
        local wanted = rex.allowed and Powertrain.rexDecide(st.mode, soc, speed, false, st.holdSoc, rex.floor)
        if wanted and not out.rexOn and (not rex.healthy or fuel - out.fuelUsedL <= 0) then
            if not st.rexWarned then
                st.rexWarned = true
                tellDriver(vehicle, rex.healthy and "IGUI_NEV_RexNoFuel" or "IGUI_NEV_RexBroken", true)
                Util.log("REX", { event = "fallbackEV", healthy = rex.healthy, fuel = fuel })
            end
        else
            st.rexWarned = false
        end
        if out.rexOn and live then
            local r = Powertrain.rexNoiseRadius(st.mode)
            if r > 0 then
                addSound(vehicle, math.floor(vehicle:getX()), math.floor(vehicle:getY()), math.floor(vehicle:getZ()), r, r)
            end
        end
    end

    -- range estimate
    if running and live and speed > 5 then
        local km = speed * elapsedMinutes / 60
        st.kwhPerKm = Powertrain.updateKwhPerKm(st.kwhPerKm, driveKW * elapsedMinutes / 60, km, cfg)
    end
    st.lastSpeed = speed

    if generator then Charging.burnFuelKWh(generator, out.chargedKWh) end
    if v2lOn then
        -- the range extender keeps the mode on at the cutoff while it supplies
        local supplying = out.rexOn and rex ~= nil and rex.healthy and fuel - out.fuelUsedL > 0
        V2L.afterUpdate(vehicle, v2lGen, part, soc, cap, supplying, elapsedMinutes, v2lEmptied)
    end
    if out.campingExit then
        Camping.set(vehicle, false, "lowCharge")
        Util.log("CAMPING", { event = "autoExit", soc = soc })
    end
    if out.depleted then Power.evaluate(vehicle, "depleted") end
    -- nobody inside but still powered: the driver died or was dragged out, and
    -- no OnExitVehicle reached us. Last one out -> off.
    if vehicle:isEngineRunning() and Parts.occupantCount(vehicle) == 0 then Power.evaluate(vehicle, "empty") end
    if not charge then Parts.lightsLowOff(vehicle, elapsedMinutes) end   -- 桩在供电，车灯不耗车里的电
    if not live then
        Util.log("CATCHUP", { minutes = elapsedMinutes, soc0 = soc0, soc = soc, charged = chargeKW > 0,
                              rexMin = out.rexMinutes, camping = camping })
    end
    -- multiplayer: what the server changed here reaches the clients
    if isServer and isServer() and Parts.syncSignature(st) ~= sig0 then vehicle:transmitModData() end
end

-- Headlights left on while powered off (keepLights) go off below LIGHTS_OFF_SOC. Only on
-- a car with the setting on: with it off,
-- lights switched on in a powered-off car stay vanilla's and run the battery down. The
-- battery part updates before the headlight parts (script order: template Battery before template Headlight; checked
-- by the self test part-order), so vanilla's drain over these minutes is estimated first: one that would cross the
-- line - a long catch-up after the area was unloaded too - is taken down to the line here and the lights go off, and
-- the headlight parts updating next take nothing.
function Parts.lightsLowOff(vehicle, elapsedMinutes)
    local st = State.get(vehicle)
    if st.keepLights ~= true or vehicle:isEngineRunning() or st.camping == true or not vehicle:getHeadlightsOn() then return end
    local soc = Battery.getSoc(vehicle)
    if soc - Power.lightsDrainSoc(vehicle, elapsedMinutes) >= Power.LIGHTS_OFF_SOC then return end
    if soc > Power.LIGHTS_OFF_SOC then Battery.setSoc(vehicle, Power.LIGHTS_OFF_SOC) end
    vehicle:setHeadlightsOn(false)
    Util.log("LIGHTS", { event = "lowOff", soc = soc, minutes = elapsedMinutes })
end

-- Every game minute: keep part updates running for the loaded NEVs that have a fridge / charger / camping /
-- range extender / headlights working (vanilla's engine update switches them off, see updateMotor). A scan of the
-- squares around every online player costs too much on a server of 20-50 players, so the loaded NEVs are listed as
-- they appear - a part init when the car is loaded or spawned (VehicleParts.initParts, BaseVehicle.createPhysics:
-- every load, server and single player; the screen every NEV has, and the armour parts), every part update, and the
-- actions that start something - and the kick walks that list: its cost follows the NEVs, not players x squares. A
-- car that left the world is dropped (isRemovedFromWorld, as Armor.sweep; not getMovingObjectIndex < 0, which is -1
-- in the frame a car is loaded). needPartsUpdate is not saved (BaseVehicle has no field for it in save / load), so a
-- car loaded while charging / camping / with its fridge working is armed right at the init. A multiplayer client runs
-- no part Lua updates at all (VehicleParts.update returns after the signal devices on a client), so it neither lists
-- nor kicks.
local loaded = {}
Parts.loaded = loaded   -- tests
function Parts.track(vehicle)
    if not vehicle or (isClient and isClient()) or loaded[vehicle] then return end
    if not Parts.isRealVehicle(vehicle) or not Registry.isNEV(vehicle) then return end
    loaded[vehicle] = true
    -- The tank's capacity is fitted here, at load (in place). The tank's own part
    -- update is no place for it: vanilla runs part updates only while needPartsUpdate is set (someone at the wheel,
    -- the engine on, the mechanics window open), so a parked car would keep a vanilla 49 / 65 L tank - to fill,
    -- siphon and see - until it is driven
    local tank = vehicle:getPartById("GasTank")
    if tank then Parts.fitGasTank(vehicle, tank, "scale") end
    -- An old save's fridge holds 10, raised to Fridge.CAPACITY here for the same reason (a parked car)
    local fridge = vehicle:getPartById(Fridge.PART_ID)
    if fridge then Parts.migrateFridge(vehicle, fridge) end
    if Parts.needsLiveUpdates(vehicle) then vehicle:setNeedPartsUpdate(true) end
end

function Parts.kickTracked()
    if isClient and isClient() then return end
    for v in pairs(loaded) do
        if v:isRemovedFromWorld() then
            loaded[v] = nil
        elseif Parts.needsLiveUpdates(v) then
            v:setNeedPartsUpdate(true)
        end
    end
end

-- The vehicle state fields clients show or act on; a change on the server
-- is transmitted (the charge level itself travels with the battery item).
-- kwhPerKm (the range estimate's consumption, set only here on the server) goes in rounded to 0.001 kWh/km
-- (otherwise the clients' copy stays nil and their dashboard uses the default consumption): a change below that
-- sends nothing, so it is not a packet per part update - steady driving moves it about once every few km.
function Parts.syncSignature(st)
    local c = st.charge
    local k = st.kwhPerKm
    local v = st.v2l   -- vehicle-to-load: the menu reads unlocked / on / the load / the last stop reason
    return table.concat({ tostring(st.rexOn == true), tostring(st.mode), tostring(st.camping == true),
                          tostring(c and c.kind), tostring(st.holdSoc), tostring(st.limpKmh),
                          k and string.format("%.3f", k) or "nil",
                          v and tostring(v.unlocked == true) or "nil", v and tostring(v.on == true) or "nil",
                          v and tostring(v.kw) or "nil", v and tostring(v.stop) or "nil" }, "|")
end

-- The empty-battery speed limit on the vehicle the physics
-- runs for: every frame on the client (single player too), from the synced
-- state. BaseVehicle.maxSpeed is set from the script when the vehicle enters
-- the world (BaseVehicle:881) and never saved; CarController cuts the engine
-- force above it (:600-613). The original value is kept here and put back.
-- Weak keys: a vehicle that leaves the world must not be kept alive
-- by this table. Reachable as Parts._scriptMax for the unit test only.
-- The load speed limit (Powertrain.loadCapKmh) rides on the same path: read from the running mass
-- every frame (no synced state, no message), the lower of the two applies. The steering clamp
-- (getSteeringClamp) reads the script's top speed, so it is unchanged; the steering rate follows the runtime
-- one (CarController:288) and gets slower - known.
-- The drive top speed: the script maxSpeed is 130 for the steering's sake (the clamp and, off the throttle, the wheel
-- rate). While the throttle is down going forward the runtime top speed is the car's driveMaxKmh (L6 102.6,
-- Cybertruck 90): the force cut-off (CarController:600-613), the gear
-- (control_ForwardNew: getMaxSpeed / gearRatioCount), 0-100 and the top speed (about 110) follow it. Braking,
-- coasting and reversing run on 130: the wheel turns quickly. isGasPedalPressed on the client is the
-- controller's isGas || isGasR of the last update (CarController:942); a car rolling back is reversing. The empty-battery
-- and load limits apply on top (the lower one).
local scriptMax = setmetatable({}, { __mode = "k" })
Parts._scriptMax = scriptMax
function Parts.applyLimp(vehicle)
    if not vehicle then return end
    local limit = State.get(vehicle).limpKmh
    local load = Powertrain.loadCapKmh(vehicle:getMass())
    if load and (not limit or load < limit) then limit = load end
    local cfg = Registry.get(vehicle)
    local drive = cfg and cfg.driveMaxKmh
    if drive and not (vehicle:isGasPedalPressed() and vehicle:getCurrentSpeedKmHour() >= 0) then drive = nil end
    local orig = scriptMax[vehicle]
    if limit or drive then
        if not orig then
            orig = vehicle:getMaxSpeed()
            scriptMax[vehicle] = orig
        end
        local want = orig
        if drive then want = math.min(want, drive) end
        if limit then
            local driver = vehicle:getDriver()
            local fast, slow = false, false
            if driver and driver.hasTrait and CharacterTrait then
                fast = driver:hasTrait(CharacterTrait.SPEED_DEMON) == true
                slow = driver:hasTrait(CharacterTrait.SUNDAY_DRIVER) == true
            end
            want = math.min(want, Powertrain.maxSpeedForCap(limit, fast, slow))
        end
        if math.abs(vehicle:getMaxSpeed() - want) > 0.5 then vehicle:setMaxSpeed(want) end
    elseif orig then
        vehicle:setMaxSpeed(orig)
        scriptMax[vehicle] = nil
    end
end

-- 松油门减速（Powertrain.regenDecel）：每帧在司机自己的电脑上给，车的物理只在那里算，别的玩家照收位置就行。
-- 借引擎撞植物时的减速：力正好和车速相反、作用在车中心，不带转向；不占 addImpulse 唯一的那个位置，也不写日志。
-- 踩着油门、刹车、手刹时都不给，那几种照原版；定速巡航会自己断续松油门，拖着车时后车会顶上来，也不给。
-- 引擎把每次给的力乘 30，只在一个 0.01 秒的物理步里有效，所以按这一帧的时长折算，力度才不随帧率变。
local ENGINE_PUSH_S = 30 * 0.01
-- 正在用的力：换了车直接用那台车的，同一台车换了档才慢慢过去
local regenNow = { vehicle = nil, force = 0 }
local function regenForce(vehicle, dt)
    local want = Powertrain.REGEN_FORCE[Powertrain.regenLevel(State.get(vehicle))]
    local step = regenNow.vehicle == vehicle and Powertrain.REGEN_SHIFT * dt or math.huge
    regenNow.vehicle = vehicle
    regenNow.force = Util.clamp(want, regenNow.force - step, regenNow.force + step)
    return regenNow.force
end
function Parts.applyRegen(vehicle, player)
    if vehicle:getDriver() ~= player or not vehicle:isEngineRunning() or isGamePaused() then return end
    local dt = getGameTime():getPhysicsSecondsSinceLastUpdate()
    local force = regenForce(vehicle, dt)   -- 踩着油门时换的档也在这里跟上，松开时已经是新的
    if vehicle:isGasPedalPressed() or vehicle:isBrakePedalPressed() or vehicle:isRegulator() then return end
    if vehicle:getVehicleTowing() or vehicle:getVehicleTowedBy() then return end
    -- 倒着走时车速是负的，算出来是 0
    local decel = Powertrain.regenDecel(vehicle:getCurrentSpeedKmHour(), vehicle:getScript():getMass(), vehicle:getMass(), force)
    local speed = vehicle:getSpeed2D()
    if decel <= 0 or speed <= 0 then return end
    vehicle:applyImpulseFromHitPlant(vehicle, decel * dt / (ENGINE_PUSH_S * speed))
end

Battery.updateFn = Parts.updateBattery

---------------------------------------------------------------------------
-- Drive motor (the vanilla "Engine" part). Vanilla's engine
-- update switches all part updates off once the engine has cooled down with
-- nobody driving (Vehicles.Update.Engine -> setNeedPartsUpdate(false)). Our
-- fridge, charging and camping must keep running, so re-arm afterwards.
---------------------------------------------------------------------------

-- A paused fridge (off the car longer than FridgeOffCarHours) does nothing until the car is powered again, and
-- powering on starts the part updates by itself (the engine runs): it needs no live updates (the first
-- update after the pause is settled as paused, Fridge.update).
function Parts.needsLiveUpdates(vehicle)
    local st = State.get(vehicle)
    if st.camping or st.charge or st.rexOn or (st.v2l and st.v2l.on) then return true end
    -- headlights lit with the setting on (keepLights): the low-charge rule above runs in the battery update. Lit:
    -- at least one headlight part with its bulb (the switch alone, every bulb taken out, drains nothing).
    -- With the setting off the rule does nothing, so nothing to keep running for
    if st.keepLights == true and Power.lightsDrainSoc(vehicle, 1) > 0 then return true end
    local fp = Fridge.part(vehicle)
    return Fridge.isOn(fp) and not Fridge.isPaused(fp)
end

function Parts.updateMotor(vehicle, part, elapsedMinutes)
    local engine = vanilla("Update", "Engine")
    if engine then engine(vehicle, part, elapsedMinutes) end
    if Parts.needsLiveUpdates(vehicle) then vehicle:setNeedPartsUpdate(true) end
end

---------------------------------------------------------------------------
-- Fuel tank (EREV): fuel is only used by the range extender. Vanilla burns
-- fuel whenever the engine "runs" (= powered on for us) and refuses to run
-- without fuel (Vehicles.CheckEngine.GasTank), so the tank gets no vanilla
-- update and no checkEngine; vanilla's leak of a worn tank is
-- kept in our update (Parts.leakGasTank).
--
-- The tank is a vanilla tank, no car-specific part. Its
-- capacity is the item's own maxCapacity (whole litres, saved with the item; vanilla's createPartInventoryItem
-- rewrites it per part too), so the car's gasTankL (Register.lua: Small / Normal / Big = 3 / 4 / 5 for the L6) is
-- written on the fitted item at every point a tank can arrive: spawn (createGasTank), install (installGasTank =
-- install.complete), load (Parts.track, a parked car runs no part update) and, for paths that skip install.complete
-- (VehiclePart.repair, another mod's setInventoryItem), the tank's part update. Uninstall (uninstallGasTank) puts
-- the item's script value back. Missing one point = a 55-75 L tank on the car (about 12 x the range).
-- Fuel: spawn / load / update keep the share of the tank (65 L full -> 4 L full); install drops what does not fit
-- (a fuller vanilla tank put on the L6 loses the rest). Server only (single player: here); the item
-- and the fuel go to clients with transmitPartItem / transmitPartModData. Not re-installed after the change (the
-- fridge is, Parts.migrateFridge): setInventoryItem would pour the item's stale itemCapacity back into the part.
---------------------------------------------------------------------------

-- the litres this car's tank of this item holds; nil = not ours to change (no gasTankL, no item, not a sized tank)
function Parts.gasTankTarget(vehicle, item)
    local cfg = vehicle and Registry.get(vehicle)
    local t = cfg and cfg.gasTankL
    local full = t and item and item:getFullType()
    local size = full and full:match("^Base%.(%a+)GasTank%d$")
    return size and t[size] or nil
end

-- how = "scale" (fuel x new / old capacity) or "clamp" (fuel kept, cut at the new capacity); true when changed
function Parts.fitGasTank(vehicle, part, how)
    if isClient and isClient() then return false end
    local item = part and part:getInventoryItem()
    local want = Parts.gasTankTarget(vehicle, item)
    if not want then return false end   -- not a tank this car fits: its capacity is not even read
    local from = item:getMaxCapacity()
    if from == want then return false end
    local fuel = part:getContainerContentAmount() or 0
    item:setMaxCapacity(want)
    local l = fuel
    if how == "scale" then l = from > 0 and fuel * want / from or 0 end
    l = math.min(l, part:getContainerCapacity() or want)
    part:setContainerContentAmount(l, false, true)
    vehicle:transmitPartItem(part)
    vehicle:transmitPartModData(part)
    Util.log("GASTANK", { event = "capacity", item = item:getFullType(), from = from, to = want, how = how,
                          fuelL = fuel, newL = l })
    return true
end

function Parts.createGasTank(vehicle, part)
    local create = vanilla("Create", "GasTank")
    if create then create(vehicle, part) end
    return Parts.fitGasTank(vehicle, part, "scale")
end

function Parts.installGasTank(vehicle, part)
    return Parts.fitGasTank(vehicle, part, "clamp")
end

-- the part's init: an admin / debug repair (VehiclePart.repair) puts a new tank of the script capacity in, filled, then
-- calls it (vanilla's tank has no init); it also runs as the car is added to the world, where the capacity is already
-- right (no-op)
function Parts.initGasTank(vehicle, part)
    return Parts.fitGasTank(vehicle, part, "scale")
end

-- vanilla's capacity of this item type. The script Item has no getter for it (42.21 / 42.22 Item.java: maxCapacity is
-- private, copied into each new instance by InstanceItem), so a fresh instance of the same type gives it
function Parts.vanillaCapacity(item)
    local fresh = item and instanceItem(item:getFullType())
    return fresh and fresh:getMaxCapacity()
end

-- the item is already off the part, its fuel written on it (vanilla, before this call); only a tank this car's
-- fitting changes (gasTankTarget) is put back
function Parts.uninstallGasTank(vehicle, part, item)
    if isClient and isClient() then return end
    if not Parts.gasTankTarget(vehicle, item) then return end
    local cap = Parts.vanillaCapacity(item)
    if not cap or cap <= 0 or item:getMaxCapacity() == cap then return end
    Util.log("GASTANK", { event = "uninstalled", item = item:getFullType(), from = item:getMaxCapacity(), to = cap })
    item:setMaxCapacity(cap)
end

-- A worn tank leaks as vanilla's does: Vehicles.Update.GasTank (42.21
-- Vehicles.lua:489-494), while the engine runs (= powered on for us, the range extender on or not, as a vanilla car
-- idling) with fuel in the tank, a tank under condition 70 loses 0.01 L when ZombRand(condition x 2) == 0, once per
-- part update. The litres are scaled by this tank's share of vanilla's capacity of the item (4 / 65 for the L6
-- normal tank: about 0.0006 L), as the fuel is on spawn and load ("scale"): the share lost is vanilla's, not
-- about 13 x it. Server only (single player: here); sent to
-- clients the way vanilla sends its own use (only when the shown litres change: VehicleUtils.compareFloats with
-- 2 decimals under 0.5 L, else 1), so a slow leak is not a packet per tick.
Parts.LEAK_BELOW = 70     -- vanilla: condition < 70
Parts.LEAK_L = 0.01       -- vanilla: litres per leak, for a tank of vanilla's capacity
local vanillaCapOf = {}   -- item full type -> vanilla's capacity (Parts.vanillaCapacity makes an item: once a type)
Parts.vanillaCapOf = vanillaCapOf   -- tests

-- the litres one leak takes from this tank: LEAK_L x the item's capacity / vanilla's capacity of the item (LEAK_L when
-- either is unknown). The item's maxCapacity, not the part's capacity: the share is of the tank as fitted, and
-- a script with conditionAffectsCapacity would shrink the part's with wear (VehiclePart.getContainerCapacity:374-376;
-- the L6 has it off)
function Parts.leakLitres(part, item)
    local full = item:getFullType()
    local vcap = vanillaCapOf[full]
    if vcap == nil then
        vcap = Parts.vanillaCapacity(item) or 0
        vanillaCapOf[full] = vcap
    end
    local cap = item:getMaxCapacity() or 0
    if vcap > 0 and cap > 0 then return Parts.LEAK_L * cap / vcap end
    return Parts.LEAK_L
end

-- vanilla's VehicleUtils.compareFloats(old, new, new < 0.5 and 2 or 1): true = the litres a client shows changed
local function shownChanged(old, new)
    if (old == 0) ~= (new == 0) or (old == 1) ~= (new == 1) then return true end
    local m = new < 0.5 and 100 or 10
    return math.floor(old * m + 0.5) ~= math.floor(new * m + 0.5)
end

-- true when it leaked
function Parts.leakGasTank(vehicle, part, elapsedMinutes)
    if isClient and isClient() then return false end
    if not elapsedMinutes or elapsedMinutes <= 0 or not vehicle:isEngineRunning() then return false end
    local item = part:getInventoryItem()
    local fuel = part:getContainerContentAmount() or 0
    if not item or fuel <= 0 then return false end
    local cond = part:getCondition() or 100
    if cond >= Parts.LEAK_BELOW then return false end
    -- at condition 0 vanilla calls ZombRand(0), which is 0 (LuaManager.ZombRand:5794-5796): every update leaks
    -- there; the same without the call
    if cond > 0 and ZombRand(cond * 2) ~= 0 then return false end
    part:setContainerContentAmount(math.max(0, fuel - Parts.leakLitres(part, item)), false, true)
    local now = part:getContainerContentAmount() or 0
    if shownChanged(fuel, now) then vehicle:transmitPartModData(part) end
    return true
end

-- no fuel use here (the range extender burns it; a worn tank leaks, above); a tank that came in by a path without
-- install.complete is fitted. The part update runs every tick of a live car, so a
-- tank item already seen on this car is not fitted again: only the fitting and uninstall change an item's capacity,
-- and an item taken off comes back through install.complete or as another object. The leak comes after the fitting,
-- so it is taken from the fitted capacity
local tankSeen = setmetatable({}, { __mode = "k" })   -- vehicle -> the tank item its update last fitted / found right
Parts.tankSeen = tankSeen   -- tests
function Parts.updateGasTank(vehicle, part, elapsedMinutes)
    local item = part:getInventoryItem()
    if not item then return end
    if tankSeen[vehicle] ~= item then
        Parts.fitGasTank(vehicle, part, "scale")
        tankSeen[vehicle] = item
    end
    Parts.leakGasTank(vehicle, part, elapsedMinutes)
end

---------------------------------------------------------------------------
-- Range extender part (EREV)
---------------------------------------------------------------------------

function Parts.createRangeExtender(vehicle, part)
    VehicleUtils.createPartInventoryItem(part)
end

-- Wear counts the minutes the extender really ran, as integrated by the
-- battery update (out.rexMinutes), not this part's elapsed time: over a long
-- catch-up it may have run only part of it.
function Parts.updateRangeExtender(vehicle, part, elapsedMinutes)
    local st = State.get(vehicle)
    local ran = st.rexRunPending or 0
    st.rexRunPending = 0
    if ran <= 0 or not part:getInventoryItem() then return end
    local data = part:getModData()
    data.wear = (data.wear or 0) + ran
    if data.wear >= Parts.REX_WEAR_MINUTES then
        local points = math.floor(data.wear / Parts.REX_WEAR_MINUTES)
        data.wear = data.wear - points * Parts.REX_WEAR_MINUTES
        part:setCondition(math.max(0, part:getCondition() - points))
        vehicle:transmitPartCondition(part)
    end
end

---------------------------------------------------------------------------
-- Heater / AC: vanilla needs a hot combustion engine; ours works whenever the
-- cabin is powered (driving or camping).
---------------------------------------------------------------------------

function Parts.updateHeater(vehicle, part, elapsedMinutes)
    local pc = vehicle:getPartById("PassengerCompartment")
    if not pc then return end
    local pcData = pc:getModData()
    if not tonumber(pcData.temperature) then pcData.temperature = 0.0 end
    local partData = part:getModData()
    if not tonumber(partData.temperature) then partData.temperature = 0 end
    local target = partData.temperature
    local before = pcData.temperature
    if partData.active and Battery.isPowered(vehicle) and target ~= 0 then
        local inc = 1.0 * elapsedMinutes
        if target > 0 then
            pcData.temperature = math.min(pcData.temperature + inc, target)
        else
            pcData.temperature = math.max(pcData.temperature - inc, target)
        end
    elseif pcData.temperature > 0 then
        pcData.temperature = math.max(pcData.temperature - 0.1 * elapsedMinutes, 0)
    elseif pcData.temperature < 0 then
        pcData.temperature = math.min(pcData.temperature + 0.1 * elapsedMinutes, 0)
    end
    if before ~= pcData.temperature then
        vehicle:transmitPartModData(pc)
    end
end

---------------------------------------------------------------------------
-- Fridge (stand-alone module)
---------------------------------------------------------------------------

Parts.fridgeAccess = Fridge.access

-- Fridge part create: the library fridge NEVLib.Fridge (first in the part's itemType), never the vanilla glove box of
-- cars from the first versions, which the part still takes so old saves keep their fridge.
function Parts.createFridge(vehicle, part)
    Util.createFirstItem(part)
end

-- Old saves: a car's fridge is raised to 20 too. The capacity travels with the fitted item:
-- its MaxCapacity is saved with it (InventoryItem save / load) and every load sets the container's from it
-- (VehiclePart.doInventoryItemStats), so a fridge made at 10 - NEVLib.Fridge, or the first versions' glove box
-- Base.GloveBox2 (MaxCapacity 10) - stays 10 whatever the script says. At load (Parts.track) the server raises the
-- item's to Fridge.CAPACITY and fits the same item again: the container and what is in it stay, only its capacity
-- changes. Only up: a fridge already holding as much is left alone, so a second load does nothing. Server only
-- (single player: here); a client gets the item from the server, as the gas tank's.
function Parts.migrateFridge(vehicle, part)
    if isClient and isClient() then return false end
    local item = part:getInventoryItem()
    local from = item and item:getMaxCapacity() or 0
    if not item or from >= Fridge.CAPACITY then return false end
    item:setMaxCapacity(Fridge.CAPACITY)
    part:setInventoryItem(item)
    vehicle:transmitPartItem(part)
    Util.log("FRIDGE", { event = "capacity", item = item:getFullType(), from = from, to = Fridge.CAPACITY })
    return true
end
-- the fridge is fixed in its part (no install / uninstall): its item only comes with the car, so the
-- load (Parts.track) is the one place an old save's fridge is raised
Parts.updateFridge = Fridge.update

---------------------------------------------------------------------------
-- Single player: a vehicle unloaded while its engine, alarm or siren runs becomes a VirtualVehicle, and its parts go
-- on being updated (IsoChunk.removeFromWorld, VirtualVehicleManager.update). The owner a part update receives is then that VirtualVehicle, which has no getModData. Our part updates only work on a real
-- BaseVehicle: anything else is left alone (no NEV logic runs for that time, like a parked car).
--
-- 车辆脚本里 update = NEVLib.… 的函数全部列在这里，都过下面这一处判断；漏了哪个，扫车辆脚本的离线用例不过。
---------------------------------------------------------------------------

function Parts.isRealVehicle(vehicle)
    return instanceof(vehicle, "BaseVehicle")
end

Parts.UPDATE_FUNCTIONS = {
    { Parts, "updateBattery" }, { Parts, "updateMotor" }, { Parts, "updateGasTank" }, { Parts, "updateRangeExtender" },
    { Parts, "updateHeater" }, { Parts, "updateFridge" }, { NEVLib.Screen, "update" },
}
for _, entry in ipairs(Parts.UPDATE_FUNCTIONS) do
    local owner, name = entry[1], entry[2]
    local fn = owner[name]
    owner[name] = function(vehicle, part, elapsedMinutes)
        if not Parts.isRealVehicle(vehicle) then return end
        if not loaded[vehicle] then Parts.track(vehicle) end
        return fn(vehicle, part, elapsedMinutes)
    end
end
Battery.updateFn = Parts.updateBattery

return Parts

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: what a driver's screen shows beyond NEVLib/DashInfo, and what its buttons do. No drawing here: a car's
-- look (NEVLib/DashSkin) asks for the readings and the buttons. Client only, from values the client already has: no
-- network messages, nothing saved.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Config"
require "NEVLib/Battery"
require "NEVLib/Powertrain"
require "NEVLib/Power"
require "NEVLib/Fridge"
require "NEVLib/Screen"
require "NEVLib/Camping"
require "NEVLib/Parts"
require "NEVLib/V2L"
require "NEVLib/Armor"
require "NEVLib/EnergyMode"
require "NEVLib/DashInfo"
require "NEVLib/Dashboard"
require "NEVLib/Menu"
require "NEVLib/Mechanics"
require "NEVLib/ZombieMonitor"
require "NEVLib/Refuel"
require "NEVLib/Schedule"

local Util, Registry, State, Config, Battery, Powertrain, Power, Fridge, Armor, DashInfo, Dashboard, Menu =
    NEVLib.Util, NEVLib.Registry, NEVLib.State, NEVLib.Config, NEVLib.Battery, NEVLib.Powertrain, NEVLib.Power,
    NEVLib.Fridge, NEVLib.Armor, NEVLib.DashInfo, NEVLib.Dashboard, NEVLib.Menu
local Schedule = NEVLib.Schedule
local Cockpit = {}
NEVLib.Cockpit = Cockpit

local T = Util.text

Cockpit.READ_MS = 250          -- the numbers (as Dashboard.READ_MS)
Cockpit.POWER_MS = 100         -- the power arc
Cockpit.CHECK_MS = 1000        -- part conditions
Cockpit.PSI_PER_BAR = 14.5
Cockpit.TYRE_LOW = 0.7         -- of the tyre's own full pressure
Cockpit.TYRE_FLAT_PSI = 5      -- 低于它开起来会掉胎：和原版 Vehicles.Update.Tire 的线一致
Cockpit.PART_BAD = 20          -- %: a tip names the part
Cockpit.PART_OK, Cockpit.PART_WARN = 60, 25   -- %: green from, yellow from (red below)
Cockpit.NEAR_FAR, Cockpit.NEAR_CLOSE = 10, 4  -- squares: a zombie starts to show, shows brightest
Cockpit.CAR_HALF_LEN, Cockpit.CAR_HALF_WID = 1.7, 0.7   -- squares, about: which side of the car a zombie is on
Cockpit.MOVE_KMH, Cockpit.STOP_MS = 2, 2000   -- Cockpit.behind
Cockpit.POWER_FULL = 2         -- the arc's end = this x the draw at the car's top speed

---------------------------------------------------------------------------
-- Tyres, doors
---------------------------------------------------------------------------

Cockpit.TYRES = { "TireFrontLeft", "TireFrontRight", "TireRearLeft", "TireRearRight" }
Cockpit.DOORS = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "TrunkDoor" }

-- { { id, psi, bar, level = "ok" | "low" | "none", flat } x 4 }, in TYRES order; the game holds psi.
-- flat = 没气，开起来会掉胎。level 仍是 "low"，不另起一个值：车包可能比核心库旧，不认得的值会被当成正常来画。
function Cockpit.tyres(vehicle)
    local out = {}
    for i, id in ipairs(Cockpit.TYRES) do
        local part = vehicle:getPartById(id)
        if not part or not part:getInventoryItem() then
            out[i] = { id = id, level = "none" }
        else
            local psi, full = part:getContainerContentAmount(), part:getContainerCapacity()
            local flat = psi < Cockpit.TYRE_FLAT_PSI
            out[i] = { id = id, psi = psi, bar = psi / Cockpit.PSI_PER_BAR, flat = flat,
                       level = (flat or psi < full * Cockpit.TYRE_LOW) and "low" or "ok" }
        end
    end
    return out
end

-- "open" | "closed" | "none" (not fitted, or this car has none): a door, the tailgate, the bonnet.
function Cockpit.door(vehicle, id)
    local part = vehicle:getPartById(id)
    local door = part and part:getInventoryItem() and part:getDoor()
    if not door then return "none" end
    return door:isOpen() and "open" or "closed"
end

-- { [part id] = true } of the doors and the tailgate standing open.
function Cockpit.open(vehicle)
    local out = {}
    for _, id in ipairs(Cockpit.DOORS) do
        if Cockpit.door(vehicle, id) == "open" then out[id] = true end
    end
    return out
end

---------------------------------------------------------------------------
-- Part conditions
---------------------------------------------------------------------------

Cockpit.OUTER = { "^Door", "^Window", "^Windshield", "^EngineDoor", "^TrunkDoor", "^Headlight", "^Tire" }
Cockpit.HIDDEN_FIRST = { "Battery", "NEVRangeExtender" }
Cockpit.HIDDEN = { "^Brake", "^Suspension", "^Heater$" }

local function matches(id, patterns)
    for _, p in ipairs(patterns) do
        if string.find(id, p) then return true end
    end
    return false
end

function Cockpit.partName(vehicle, id)
    return T(Armor.nameKey(vehicle, id) or NEVLib.Mechanics.RENAME[id] or ("IGUI_VehiclePart" .. id))
end

function Cockpit.partLevel(cond)
    if cond == nil then return "none" end
    return DashInfo.level(cond, Cockpit.PART_OK, Cockpit.PART_WARN)
end

-- worst first; a part that is not on the car before all; equal ones keep the car's order
local function worse(a, b)
    local x, y = a.cond or -1, b.cond or -1
    if x ~= y then return x < y end
    return a.order < b.order
end

-- Built into the car, with nothing to take out (the heater): never "not fitted".
local function fixed(part)
    local types = part:getItemType()
    return types == nil or types:isEmpty()
end

-- { byId = { [id] = entry }, outer = { ... }, hidden = { ... } }; an entry: { id, cond = 0..100, nil when not fitted }.
-- outer: every part on the outside, armour included when fitted, worst first. hidden: battery and range extender,
-- then brakes, suspension and heater, worst first.
function Cockpit.parts(vehicle)
    local out = { byId = {}, outer = {}, hidden = {} }
    local armour = {}
    for _, a in ipairs(Armor.declOf(vehicle) or {}) do armour[a.part] = true end
    local first, rest = {}, {}
    for i = 0, vehicle:getPartCount() - 1 do
        local part = vehicle:getPartByIndex(i)
        local id = part:getId()
        local fitted = part:getInventoryItem() ~= nil or fixed(part)
        local e = { id = id, order = i, cond = fitted and part:getCondition() or nil }
        if armour[id] then
            if fitted then out.outer[#out.outer + 1] = e end
        elseif matches(id, Cockpit.OUTER) then
            out.outer[#out.outer + 1] = e
            out.byId[id] = e
        elseif id == Cockpit.HIDDEN_FIRST[1] or id == Cockpit.HIDDEN_FIRST[2] then
            first[id] = e
        elseif matches(id, Cockpit.HIDDEN) then
            rest[#rest + 1] = e
        end
    end
    Util.sort(out.outer, worse)
    Util.sort(rest, worse)
    for _, id in ipairs(Cockpit.HIDDEN_FIRST) do
        if first[id] then out.hidden[#out.hidden + 1] = first[id] end
    end
    for _, e in ipairs(rest) do out.hidden[#out.hidden + 1] = e end
    return out
end

---------------------------------------------------------------------------
-- Zombies near the car: the pedestrian monitor's last scan, so powered cars and mapped squares only
---------------------------------------------------------------------------

local origin, ahead = nil, nil

-- The car's forward direction on the map, or nil.
function Cockpit.forward(vehicle)
    origin, ahead = origin or Vector3f.new(), ahead or Vector3f.new()
    local o = vehicle:getWorldPos(0, 0, 0, origin)
    local ox, oy = o:x(), o:y()
    local a = vehicle:getWorldPos(0, 0, 1, ahead)
    local fx, fy = a:x() - ox, a:y() - oy
    local len = math.sqrt(fx * fx + fy * fy)
    if len < 1e-6 then return nil end
    return fx / len, fy / len
end

-- dots: flat x, y pairs. { f, b, l, r = 0..1 } of the sides with a zombie, or nil; the nearest one counts.
function Cockpit.sides(dots, x, y, fx, fy)
    local near = nil
    local far = Cockpit.NEAR_FAR
    for i = 1, #dots, 2 do
        local dx, dy = dots[i] - x, dots[i + 1] - y
        local d = math.sqrt(dx * dx + dy * dy)
        if d <= far then
            local f, r = dx * fx + dy * fy, dy * fx - dx * fy   -- the map's y grows southwards: right = (-fy, fx)
            local side
            if math.abs(f) - Cockpit.CAR_HALF_LEN > math.abs(r) - Cockpit.CAR_HALF_WID then
                side = f > 0 and "f" or "b"
            else
                side = r > 0 and "r" or "l"
            end
            local k = 0.35 + 0.65 * Util.clamp((far - d) / (far - Cockpit.NEAR_CLOSE), 0, 1)
            near = near or {}
            if k > (near[side] or 0) then near[side] = k end
        end
    end
    return near
end

function Cockpit.zombies(playerNum, vehicle)
    local dots = NEVLib.ZombieMonitor.dots(playerNum)
    if not dots or not dots[1] then return nil end
    local fx, fy = Cockpit.forward(vehicle)
    if not fx then return nil end
    return Cockpit.sides(dots, vehicle:getX(), vehicle:getY(), fx, fy)
end

---------------------------------------------------------------------------
-- How long the charge lasts
---------------------------------------------------------------------------

-- Everything a camping car draws now, in kW: what the battery update and the fridge book, and what it gives out.
function Cockpit.campKW(vehicle)
    local kw = NEVLib.Parts.drawKW(vehicle)
    if NEVLib.V2L.isOn(vehicle) then kw = kw + (NEVLib.V2L.data(vehicle).kw or 0) end
    return kw
end

-- Hours until camping ends by itself (Powertrain.CAMPING_EXIT_SOC); nil without a draw.
function Cockpit.campHours(vehicle, soc, cap)
    return NEVLib.V2L.hoursLeft(soc, cap, Powertrain.CAMPING_EXIT_SOC, Cockpit.campKW(vehicle))
end

-- The range extender may start on its own while camping: the hours do not count it.
function Cockpit.rexMayRun(vehicle)
    return State.get(vehicle).mode ~= "ev" and Power.rexAvailable(vehicle) and DashInfo.fuel(vehicle) > 0
end

function Cockpit.hoursText(h)
    if h >= 10 then return string.format("%d", math.floor(h + 0.5)) end
    return string.format("%.1f", h)
end

-- 充电时大数字上面那句和它的鼠标提示。charge：DashInfo.charging 的结果；key：这个版面用的「充满还要 %1」
function Cockpit.chargeText(charge, key, rangeKm)
    if charge.held then return T("IGUI_NEV_Held"), T("IGUI_NEV_Cockpit_HeldTip", tostring(rangeKm)) end
    return T(key, Cockpit.minutesText(charge.minutes)),
        T(charge.kind == "fast" and "IGUI_NEV_Cockpit_ChargingTipFast" or "IGUI_NEV_Cockpit_ChargingTipSlow", tostring(rangeKm))
end

function Cockpit.minutesText(m)
    if m < 60 then return T("IGUI_NEV_Cockpit_Minutes", tostring(m)) end
    local h = math.floor(m / 60)
    return T("IGUI_NEV_Cockpit_HoursMinutes", tostring(h), tostring(m - h * 60))
end

---------------------------------------------------------------------------
-- This trip: from getting into the driver's seat powered on until getting out (panel.nevTrip)
---------------------------------------------------------------------------

-- One reading: distance as the range estimate counts it (speed x game time); battery and fuel by how much they went
-- down. Charge won back by braking comes off the use; charge from outside (a charger, the range extender) and fuel put
-- in do not count. While charge comes from outside the battery's level says nothing about the use: `driven`, the
-- energy the library books for this stretch of driving (Cockpit.driveKWh), counts instead.
function Cockpit.tripStep(trip, now, kmh, kwh, fuelL, gained, driven)
    local last = trip.last
    if last and now > last.at then
        trip.km = trip.km + math.abs(kmh) * (now - last.at)
        local used = (gained or last.gained) and (driven or 0) or last.kwh - kwh
        trip.kwh = math.max(0, trip.kwh + used)
        if fuelL < last.fuelL then trip.fuelL = trip.fuelL + last.fuelL - fuelL end
    end
    if not last or now > last.at then
        trip.last = { at = now, kwh = kwh, fuelL = fuelL, gained = gained, speed = kmh }
    end
end

-- On the client's schedule, not when the panel draws: driving with the UI hidden counts too.
function Cockpit.sampleTrip(panel)
    local v = panel.vehicle
    local t = panel.nevTrip
    if t and t.vehicle ~= v then t, panel.nevTrip = nil, nil end
    local running = v:isEngineRunning()
    if not t then
        if not running then return end
        t = { vehicle = v, km = 0, kwh = 0, fuelL = 0 }
        panel.nevTrip = t
    end
    local st, now, speed = State.get(v), getGameTime():getWorldAgeHours(), v:getCurrentSpeedKmHour()
    local gained = st.charge ~= nil or st.rexOn == true
    local driven = 0
    if running and t.last and now > t.last.at then
        driven = Cockpit.driveKWh(Registry.get(v), t.last.speed, speed, now - t.last.at, v:isGasPedalPressed())
    end
    Cockpit.tripStep(t, now, speed, Battery.getSoc(v) * Battery.capacityKWh(v), (DashInfo.fuel(v)), gained, driven)
end

-- The driver may be gone without an event (car deleted, teleported): the trip is over, and DashRoute sorts the
-- panel out next tick, as it does when the panel draws.
Schedule.every("cockpitTrip", Cockpit.READ_MS, function()
    for n, panel in pairs(NEVLib.DashRoute.panels) do
        local v, chr = panel.vehicle, panel.character
        if v and panel.nevSkin and panel.nevSkin.trip then
            if chr and chr:getVehicle() == v and v:isDriver(chr) then
                Cockpit.sampleTrip(panel)
            else
                panel.nevTrip = nil
                NEVLib.DashRoute.later(n, "reconcile")
            end
        end
    end
end)

---------------------------------------------------------------------------
-- Tips, the most pressing first
---------------------------------------------------------------------------

local function badParts(parts)
    local bad = {}
    for _, list in ipairs({ parts.outer, parts.hidden }) do
        for _, e in ipairs(list) do
            if e.cond and e.cond < Cockpit.PART_BAD then bad[#bad + 1] = e end
        end
    end
    Util.sort(bad, worse)
    return bad
end

-- The texts, and beside each what it is about: { key, part = part id or nil, crit } (a look may leave out what it shows
-- in another way). crit: 用红色画，排在最前，条上只显示第一条时也看得到。
function Cockpit.tips(r)
    local v = r.vehicle
    local out, about = {}, {}
    local function add(key, ...)
        out[#out + 1] = T("IGUI_NEV_Cockpit_Tip_" .. key, ...)
        about[#out] = { key = key }
    end
    local function addPart(key, id)
        add(key, Cockpit.partName(v, id))
        about[#out].part = id
    end
    for _, t in ipairs(r.tyres) do
        if t.flat then
            addPart("TyreFlat", t.id)
            about[#out].crit = true
        end
    end
    if r.access == "none" and not r.running then add("NoKey") end
    if r.running and r.limpKmh then add("Limp", tostring(r.limpKmh)) end
    -- limited: the tip above says it; charging: the screen's left side does
    if r.soc < DashInfo.SOC_WARN and not r.limpKmh and not r.charge then
        add("SocLow", tostring(r.evKm))
    end
    if r.powered then
        for _, id in ipairs(Cockpit.DOORS) do
            if r.open[id] then addPart("Open", id) end
        end
    end
    for _, e in ipairs(badParts(r.parts)) do addPart("Bad", e.id) end
    for _, t in ipairs(r.tyres) do
        if t.level == "low" and not t.flat then addPart("TyreLow", t.id) end
        if t.level == "none" then addPart("TyreNone", t.id) end
    end
    if r.erev and r.fuelL <= 0 then add("NoFuel") end
    return out, about
end

---------------------------------------------------------------------------
-- The readings, every READ_MS (UI clock, Dashboard.clock); a new car, power or charging change reads at once
---------------------------------------------------------------------------

function Cockpit.read(panel)
    local v = panel.vehicle
    local now = Dashboard.clock
    local st = State.get(v)
    local running, camping = v:isEngineRunning(), st.camping == true
    local key = tostring(running) .. tostring(camping) .. tostring(st.charge ~= nil)
    local r = panel.nevRead
    if r and r.vehicle == v and r.key == key and now >= r.at and now < r.at + Cockpit.READ_MS then return r end
    local cfg = Registry.get(v)
    local old = r and r.vehicle == v and r or nil
    r = { vehicle = v, key = key, at = now, running = running, camping = camping and not running,
          powered = DashInfo.powered(v), erev = cfg.powertrain == "EREV" }
    r.speed = v:getCurrentSpeedKmHour()
    r.kmh = math.floor(math.abs(r.speed) * BaseVehicle.getFakeSpeedModifier() + 0.5)
    r.soc, r.cap = Battery.getSoc(v), Battery.capacityKWh(v)
    r.fuelL, r.fuelCap = DashInfo.fuel(v)
    r.fuel = r.fuelCap > 0 and Util.clamp(r.fuelL / r.fuelCap, 0, 1) or 0
    local ev, fuelKm, per100, free = DashInfo.rangeParts(v)
    r.evKm, r.fuelKm, r.per100, r.unlimited = math.floor(ev + 0.5), math.floor(fuelKm + 0.5), per100, free
    r.rangeKm = math.floor(DashInfo.rangeKm(v) + 0.5)
    r.rangeLevel = free and "ok" or DashInfo.rangeLevel(r.rangeKm, cfg)
    r.charge = DashInfo.charging(v)
    r.refuel = NEVLib.Refuel.of(v)
    r.access = DashInfo.access(v, panel.character)
    r.rex = DashInfo.rexLamp(v)
    r.limpKmh = st.limpKmh
    r.tyres, r.open = Cockpit.tyres(v), Cockpit.open(v)
    if old and old.parts and now >= old.partsAt and now < old.partsAt + Cockpit.CHECK_MS then
        r.parts, r.partsAt = old.parts, old.partsAt
    else
        r.parts, r.partsAt = Cockpit.parts(v), now
    end
    r.near = Cockpit.zombies(panel.playerNum, v)
    if r.camping then r.campHours, r.campRex = Cockpit.campHours(v, r.soc, r.cap), Cockpit.rexMayRun(v) end
    local d = NEVLib.V2L.data(v)
    if d and d.on then r.v2l, r.v2lHours = true, NEVLib.V2L.hoursLeft(r.soc, r.cap, NEVLib.V2L.cutoff(), d.kw) end
    if r.powered then
        r.daily = DashInfo.daily(v, panel.character)
        local core = getCore()
        r.clock = DashInfo.clockText(getGameTime():getTimeOfDay(), core:getOptionClock24Hour())
        r.temp = DashInfo.tempText((DashInfo.temperatures(v, panel.character)), core:getOptionDisplayAsCelsius())
        local climate = getClimateManager()
        r.snowing = climate:getPrecipitationIntensity() > 0 and climate:getPrecipitationIsSnow()
    end
    r.tips, r.tipAbout = Cockpit.tips(r)
    panel.nevRead = r
    return r
end

-- Which way the look shows the car: true = from behind. From MOVE_KMH on, until it has stood still for STOP_MS.
-- The check view (panel.nevCheck) ends when the car moves.
function Cockpit.behind(panel, r)
    local now = Dashboard.clock
    local kmh = math.abs(r.vehicle:getCurrentSpeedKmHour())
    if kmh > (panel.nevRear and DashInfo.MOVING_KMH or Cockpit.MOVE_KMH) then panel.nevMovedAt = now end
    if kmh > DashInfo.MOVING_KMH then panel.nevCheck = nil end
    return r.running and not r.charge and panel.nevMovedAt ~= nil and now - panel.nevMovedAt < Cockpit.STOP_MS
end

---------------------------------------------------------------------------
-- The power arc: -1 (winning back) .. 1; the energy the library books, smoothed. The root spreads the low end:
-- cruising and pulling away differ by far more than the arc is long. Slowing down off the pedal it shows only what
-- comes back: driving is booked by game time, so the sum of both would stay a draw in any real braking.
---------------------------------------------------------------------------

-- What going from v1 to v2 over `hours` books (as Parts.updateBattery): winning back only off the pedal.
function Cockpit.driveKWh(cfg, v1, v2, hours, gas)
    v1, v2 = math.abs(v1), math.abs(v2)
    local kwh = Powertrain.driveKW(cfg, v2) * hours
    if v2 > v1 then return kwh + Powertrain.accelKWh(cfg, v1, v2) end
    if v2 < v1 and not gas then return kwh - Powertrain.regenKWh(cfg, v1, v2) end
    return kwh
end

function Cockpit.powerFrac(cfg, v1, v2, hours, gas)
    if hours <= 0 then return 0 end
    local back = gas and 0 or Powertrain.regenKWh(cfg, v1, v2)
    local kw = (back > 0 and -back or Cockpit.driveKWh(cfg, v1, v2, hours, gas)) / hours
    local full = Powertrain.driveKW(cfg, cfg.driveMaxKmh or 100) * Cockpit.POWER_FULL
    if full <= 0 then return 0 end
    local k = Util.clamp(kw / full, -1, 1)
    return k < 0 and -math.sqrt(-k) or math.sqrt(k)
end

function Cockpit.power(panel)
    local v, now = panel.vehicle, Dashboard.clock
    local p = panel.nevPower
    if not p or p.vehicle ~= v or now < p.at then
        p = { vehicle = v, at = now, hours = getGameTime():getWorldAgeHours(), speed = v:getCurrentSpeedKmHour(), goal = 0,
              value = 0, drawn = now }
        panel.nevPower = p
    end
    if now >= p.at + Cockpit.POWER_MS then
        local hours, speed = getGameTime():getWorldAgeHours(), v:getCurrentSpeedKmHour()
        p.goal = Cockpit.powerFrac(Registry.get(v), p.speed, speed, hours - p.hours, v:isGasPedalPressed())
        p.at, p.hours, p.speed = now, hours, speed
    end
    p.value = p.value + (p.goal - p.value) * Util.clamp((now - p.drawn) / 250, 0, 1)
    p.drawn = now
    return p.value
end

---------------------------------------------------------------------------
-- Buttons: { state = "on" | "off" | "warn" | "bad" | "camp", text, tip, action }; same calls as the dashboard's
-- icons and lamps (NEVLib/DashPanel, NEVLib/Dashboard). nil: this car has none.
---------------------------------------------------------------------------

Cockpit.BUTTONS = {
    lock = function(panel, v)
        local all = v:areAllDoorsLocked()
        return { state = all and "on" or (v:isAnyDoorLocked() and "warn" or "off"),
                 text = all and "IGUI_NEV_Cockpit_Locked" or "IGUI_NEV_Cockpit_Lock", tip = "Tooltip_Dashboard_LockedDoors",
                 action = function() panel:onClickDoors() end }
    end,
    light = function(panel, v)
        local on = v:getHeadlightsOn()
        return { state = on and (v:getHeadlightCanEmmitLight() and "on" or "bad") or "off", text = "IGUI_NEV_Cockpit_Light",
                 tip = "Tooltip_Dashboard_Headlights", action = function() panel:onClickHeadlights() end }
    end,
    heat = function(panel, v)
        local part = v:getPartById("Heater")
        if not part then return nil end
        return { state = part:getModData().active and "on" or "off", text = "IGUI_NEV_Cockpit_Heat",
                 tip = "Tooltip_Dashboard_Heater", action = function() panel:onClickHeater() end }
    end,
    trunk = function(panel, v)
        if not v:getPartById("TruckBed") then return nil end
        local locked = v:isTrunkLocked()
        return { state = locked and "on" or "off", text = locked and "IGUI_NEV_Cockpit_Locked" or "IGUI_NEV_Cockpit_Trunk",
                 tip = locked and "Tooltip_Dashboard_TrunkLocked" or "Tooltip_Dashboard_TrunkUnlocked",
                 action = function() panel:onClickTrunk() end }
    end,
    fridge = function(panel, v)
        local part = Fridge.part(v)
        if not part then return nil end
        local on = Fridge.isOn(part)
        return { state = on and "on" or "off", text = "IGUI_NEV_Cockpit_Fridge",
                 tip = on and "IGUI_NEV_FridgeOff" or "IGUI_NEV_FridgeOn",
                 action = function() Menu.run(panel.character, "toggleFridge", v) end }
    end,
    camp = function(panel, v)
        if not Registry.get(v).camping then return nil end
        return { state = State.get(v).camping and "camp" or "off", text = "IGUI_NEV_Cockpit_Camp", tip = "IGUI_NEV_Cockpit_CampTip",
                 action = function() Menu.run(panel.character, "toggleCamping", v) end }
    end,
    settings = function(panel, v)
        return { state = NEVLib.ChoiceList.lists[panel.playerNum or 0] and "open" or "off", text = "IGUI_NEV_Cockpit_Settings",
                 tip = "IGUI_NEV_Settings", action = function() NEVLib.ChoiceList.toggleSettings(panel.character, v) end }
    end,
    screen = function(panel, v)
        local part = v:getPartById("Radio")
        local dd = part and part:getInventoryItem() and part:getDeviceData()
        local on = dd and dd:getIsTurnedOn()
        return { state = on and "on" or "off", none = not dd,
                 text = dd and not DashInfo.hasScreen(v) and "IGUI_NEV_Cockpit_Radio" or "IGUI_NEV_Cockpit_Screen",
                 action = function() panel:onClickRadio() end }
    end,
}

function Cockpit.button(panel, name) return Cockpit.BUTTONS[name](panel, panel.vehicle) end

-- The key: { icon, state = "hacked" | "warn" | "on" (powered on) | "off", tip, action = takes it out of the ignition }
local KEYS = {
    hacked = { "hacked", "hacked", "IGUI_NEV_Dash_Hacked" }, ignition = { "key_in", nil, "IGUI_NEV_Dash_AccessIgnition" },
    key = { "key", nil, "IGUI_NEV_Dash_AccessKey" }, none = { "key_none", "warn", "IGUI_NEV_Dash_AccessNone" },
}
function Cockpit.key(panel, r)
    local k, v, player = KEYS[r.access], r.vehicle, panel.character
    local action = nil
    if r.access == "ignition" and DashInfo.canTakeKey(v, player) then
        action = function() Menu.takeKey(player, v) end
    end
    return { icon = k[1], state = k[2] or (r.running and "on" or "off"), tip = T(k[3]), action = action }
end

-- What the buttons, the energy modes, the gear and the cruise ring show is live, not every READ_MS:
-- true when any of it is not as it was at the last call. For a look that keeps its drawing between readings.
function Cockpit.changed(panel)
    local v = panel.vehicle
    local was = panel.nevLive
    if not was then
        was = {}
        panel.nevLive = was
    end
    local diff = false
    local function look(i, value)
        if was[i] ~= value then was[i], diff = value, true end
    end
    look(1, v)
    look(2, v:areAllDoorsLocked())
    look(3, v:isAnyDoorLocked())
    look(4, v:isTrunkLocked())
    local lights = v:getHeadlightsOn()
    look(5, lights)
    look(6, lights and v:getHeadlightCanEmmitLight())
    local heater, fridge = v:getPartById("Heater"), Fridge.part(v)
    look(7, heater ~= nil and heater:getModData().active == true)
    look(8, fridge ~= nil and Fridge.isOn(fridge) == true)
    look(9, State.get(v).mode)
    look(10, DashInfo.gear(v))
    local cruise = v:isRegulator()
    look(11, cruise)
    look(12, cruise and v:getRegulatorSpeed())
    local radio = v:getPartById("Radio")
    local dd = radio and radio:getInventoryItem() and radio:getDeviceData()
    look(13, dd and dd:getIsTurnedOn() == true)
    look(14, NEVLib.ChoiceList.lists[panel.playerNum or 0] ~= nil)
    return diff
end

-- The energy modes: { mode, text, active, reason = text key when the charge does not allow it, action } x 3
function Cockpit.modes(panel)
    local v, player = panel.vehicle, panel.character
    local st, soc = State.get(v), Battery.getSoc(v)
    local out = {}
    for i, m in ipairs(State.MODES) do
        local ok, why = NEVLib.EnergyMode.allowed(m, soc)
        out[i] = { mode = m, active = st.mode == m, reason = not ok and (Menu.REASON[why] or "IGUI_NEV_Reason_NotSupported") or nil,
                   text = "IGUI_NEV_Cockpit_Mode_" .. m, action = function() Menu.run(player, "setMode", v, { mode = m }) end }
    end
    return out
end

-- The panel let go of its car.
function Cockpit.close(panel)
    panel.nevTrip, panel.nevPower, panel.nevRead, panel.nevLive = nil, nil, nil, nil
    panel.nevCheck, panel.nevRear, panel.nevMovedAt, panel.nevPicture = nil, nil, nil, nil
end

return Cockpit

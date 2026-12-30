-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: charging. Fast charging at a powered DC fast charger
-- (placed by the library next to the vanilla gas stations, NEVLib/
-- FastChargers; gas pumps only refuel), slow charging at a placed
-- home charger. Charging runs in the background: the
-- battery part update adds the energy, so the player may walk away.
--
-- 充满后不停：枪留在车上，车里用的电由桩出，直到拔枪、开走或断电。
-- Charging stops when the source loses power or is
-- gone, or the charging port is out of the source's reach - the same rule as
-- the start (portReaches). Every
-- stop goes through Charging.stop (the one way out: the gun's return hangs on the state it clears). After the area
-- was unloaded, the elapsed time is charged if the source is powered at the moment the vehicle loads again
-- (no back-dating of an outage).
require "NEVLib/Util"
require "NEVLib/Config"
require "NEVLib/Registry"
require "NEVLib/State"

local Util, Config, Registry, State = NEVLib.Util, NEVLib.Config, NEVLib.Registry, NEVLib.State
local Charging = {}
NEVLib.Charging = Charging

Charging.CHARGER_MOVEABLE_ITEM = "NEVLib.HomeCharger2"     -- placed as a Moveable tile object
Charging.CHARGER_TILESET = "nev_charger_01_"            -- its sprites
-- tiles 0-7 are the standby looks (0-3 standing, 4-7 on a wall); this plus the standby tile is its "charging"
-- look, which a client shows while a car charges from it (ChargeLook)
Charging.CHARGER_CHARGING_OFFSET = 8
-- DC fast charger: fixed at the gas stations, never moved, built or smashed;
-- four facings S / E / N / W = ids 0-3
Charging.FAST_CHARGER_TILESET = "nev_dcfast_01_"
-- the burned-out charger's first tile: 12-15 = S / E / N / W; 0-11 are the working one's three looks
Charging.BURNT_TILE = 12
-- 16-27 = 0-11 drawn half a square further west (for back-to-back pairs on a stall centre line; the picture moves 27
-- px of the 32). A working charger like 0-11, three looks too
Charging.HALF_TILE = 16
-- What a fast charger's spriteName field holds (as V2L_SHELL): this plus the facing's tile id 0-3.
-- No tile has these names, so every save keeps the field as text, a save without the mod too, and the load
-- callback (NEVLib/FastChargers onLoadShell) puts the tile back once the mod is back. No "." and no "fence".
Charging.FAST_CHARGER_SHELL = "nev_dcfast_shell_"
Charging.V2L_SPRITE = "nev_v2l_01_0"   -- the invisible generator of a car's vehicle-to-load (NEVLib/V2L)
Charging.V2L_ITEM = "NEVLib.V2LGenerator"   -- its item (nev_items.txt)
-- The name written to its spriteName field: no tile has it, so a save keeps it as text, a save without
-- the mod too, and the load callback finds the generator once the mod is back (NEVLib/V2L start). No "." (a name
-- with one is read as a texture file), no "fence" / "fencing" (IsoGridSquare reads those).
Charging.V2L_SHELL = "nev_v2l_shell"
Charging.START_RANGE = 6         -- tiles between car centre and source (models without a port area)
-- Squares between the charging port and a charger: its reach, to start and to keep charging. 4 for the DC fast
-- charger and the home charger alike: a shorter reach for the slow one only makes it a nuisance to use. A square box,
-- like vanilla refuelling.
Charging.PORT_RANGE = 4
Charging.FAST_PORT_RANGE = Charging.PORT_RANGE   -- one range; the name stays for its callers
-- A power station placed on the ground keeps 2, like vanilla refuelling. Its give-to-car action checks it, not
-- Charging.check.
Charging.STATION_PORT_RANGE = 2
-- Vanilla's default GeneratorFuelConsumption (SandboxOptions): the fuel per
-- kWh scales with the server's value relative to it.
Charging.VANILLA_GEN_CONSUMPTION = 0.1

---------------------------------------------------------------------------
-- Pure
---------------------------------------------------------------------------

-- Charging time ("megawatt flash charging"): a 0 -> 100 % fast
-- charge takes a vanilla full refuel (49 L at 0.277 game min/L) times
-- FAST_REFUELS, scaled by battery size against a 75 kWh pack, divided by the
-- sandbox fast charge speed.
-- Home charger: one charger power for every car,
-- set so the BEV reference (Li MEGA, 102.7 kWh) fills in SLOW_REFERENCE_HOURS
-- divided by the sandbox home charger speed (7 h: one vanilla sleep on an ordinary bed when gone to bed within an
-- hour of the tired moodle, 7-8 h); smaller batteries fill sooner, like real
-- cars (L6 51 kWh about 3.5 h).
Charging.REFUEL_FULL_MINUTES = 13.6
Charging.REFERENCE_KWH = 75
Charging.SLOW_REFERENCE_KWH = 102.7
Charging.FAST_REFUELS = 2.0
Charging.SLOW_REFERENCE_HOURS = 7.0

-- the home charger's power in kW (the same for every car)
function Charging.slowKW()
    return Charging.SLOW_REFERENCE_KWH / Charging.SLOW_REFERENCE_HOURS * Config.get("SlowChargeSpeed")
end

-- `kwh`: the nominal capacity of the battery fitted (the time follows the battery);
-- default the car's reference (its powertrain's middle battery).
function Charging.fullMinutes(cfg, kind, kwh)
    kwh = kwh or (cfg and cfg.batteryKWh)
    if not cfg or not kwh or kwh <= 0 then return nil end
    local fast = Charging.REFUEL_FULL_MINUTES * Charging.FAST_REFUELS * kwh / Charging.REFERENCE_KWH
        / Config.get("FastChargeSpeed")
    if kind == "fast" then return fast end
    return kwh / Charging.slowKW() * 60
end

-- Charging power in kW. Fast: 0 -> 100 % of the actual (possibly worn)
-- capacity takes fullMinutes. Slow: the charger's fixed power (a worn battery
-- holds less, so it fills sooner).
function Charging.rateKW(cfg, kind, capKWh, kwh)
    if kind == "slow" then
        if not cfg or not cfg.batteryKWh or cfg.batteryKWh <= 0 or not capKWh or capKWh <= 0 then return 0 end
        return Charging.slowKW()
    end
    local minutes = Charging.fullMinutes(cfg, kind, kwh)
    if not minutes or minutes <= 0 or not capKWh or capKWh <= 0 then return 0 end
    return capKWh / (minutes / 60)
end

-- Minutes left until full at the current rate.
function Charging.minutesLeft(soc, capKWh, kw)
    if kw <= 0 then return nil end
    return (1 - soc) * capKWh / kw * 60
end

---------------------------------------------------------------------------
-- World helpers
---------------------------------------------------------------------------

-- Same rule as the vanilla "refuel from pump" menu (ISVehicleMenu): grid
-- power, or a generator when exterior generators are allowed. A car's vehicle-to-load does
-- not count - haveElectricity() cannot tell whose power it is, so a generator must be found, and findGenerator skips
-- the vehicle-to-load ones (two cars powering each other's chargers would make energy from nothing).
-- Another mod's power (Charging.payerFor = OTHER_POWER: wind, solar, wiring mods that light squares with no generator)
-- counts like the grid: free, and not tied to AllowExteriorGenerator (that option is about vanilla generators).
-- Where the power comes from, for charging: "grid", "other" (another mod's), "generator" (a vanilla one, which pays),
-- or nil (not powered for charging). periodic: asked again and again while a charge runs (Charging.payerFor).
function Charging.powerSource(sq, periodic)
    if not sq then return nil end
    if sq:hasGridPower() then return "grid" end
    if not sq:haveElectricity() then return nil end
    local payer = Charging.payerFor(sq, periodic)
    if payer == Charging.OTHER_POWER then return "other" end
    if payer ~= nil and Config.vanilla("AllowExteriorGenerator", true) then return "generator" end
    return nil
end

function Charging.squarePowered(sq)
    return Charging.powerSource(sq) ~= nil
end

-- Powered only by a car's vehicle-to-load: the refusal names that instead of "no electricity here".
-- haveElectricity() with no generator found is not always that: vanilla keeps a square powered while the
-- generator's own square is not loaded (IsoChunk.checkForMissingGenerators skips it), so a vehicle-to-load one must
-- be found too.
function Charging.onlyV2L(sq)
    return sq ~= nil and not sq:hasGridPower() and sq:haveElectricity() and Charging.findGenerator(sq) == nil
        and Charging.findV2LGenerator(sq) ~= nil
end

-- Why a square that is not powered for charging is not (nil when it simply has no electricity):
-- "v2lPower" = only a car's vehicle-to-load; "powerUnseen" = it has electricity but nothing paying for it is
-- found (the generator's square is not loaded). Charging stays refused there (no free charge).
function Charging.unpaidPowerReason(sq)
    if sq == nil or sq:hasGridPower() or not sq:haveElectricity() then return nil end
    if Charging.payerFor(sq) ~= nil then return nil end
    return Charging.findV2LGenerator(sq) ~= nil and "v2lPower" or "powerUnseen"
end

-- The invisible generator of a car's vehicle-to-load (NEVLib/V2L). By its tile, else by what a save made without the
-- mod keeps: that save stores the sprite by number and, the tile pack missing, writes back
-- IsoSprite.DEFAULT_SPRITE_ID (IsoObject.load:1400, save:1416), so the tile is gone for good; kept is the modData
-- vanilla set from the item (IsoGenerator.setInfoFromItem:137 generatorFullType; a vanilla generator has its own item
-- there, Base.Generator...). The object's spriteName field (V2L.start sets it, saved as text) is what gets the load
-- callback to it.
function Charging.isV2LGenerator(obj)
    if not obj then return false end
    local sprite = obj:getSprite()
    if sprite ~= nil and sprite:getName() == Charging.V2L_SPRITE then return true end
    if not (obj.hasModData and obj:hasModData()) then return false end
    return obj:getModData().generatorFullType == Charging.V2L_ITEM
end

local function eachSquare(x, y, z, radius, fn)
    local cell = getCell()
    for dy = -radius, radius do
        for dx = -radius, radius do
            local sq = cell:getGridSquare(math.floor(x) + dx, math.floor(y) + dy, z)
            if sq then
                local r = fn(sq)
                if r ~= nil then return r end
            end
        end
    end
    return nil
end

-- A gas pump object: its sprite has the fuelAmount property (IsoObject.
-- getPipedFuelAmount:2382). A pump is no charging source; kept for the server self-test's negative control.
local function isPump(obj)
    local sprite = obj:getSprite()
    return sprite ~= nil and sprite:getProperties():has(IsoPropertyType.FUEL_AMOUNT)
end

-- A home charger on the square: the Moveable tile object (by sprite name - the Moveable flow keeps no item type on
-- the object).
local function isChargerTile(obj)
    local sprite = obj:getSprite()
    local name = sprite and sprite:getName()
    return name ~= nil and string.sub(name, 1, #Charging.CHARGER_TILESET) == Charging.CHARGER_TILESET
end
Charging.isChargerTile = isChargerTile

local function chargerOn(sq)
    local tiles = sq:getObjects()
    for i = 0, tiles:size() - 1 do
        local obj = tiles:get(i)
        if isChargerTile(obj) then return obj end
    end
    return nil
end

-- The tile id of a fast charger's sprite (nev_dcfast_01_<id>), nil for anything else.
local function fastTileId(obj)
    local sprite = obj:getSprite()
    local name = sprite and sprite:getName()
    if name == nil or string.sub(name, 1, #Charging.FAST_CHARGER_TILESET) ~= Charging.FAST_CHARGER_TILESET then return nil end
    return tonumber(string.sub(name, #Charging.FAST_CHARGER_TILESET + 1))
end

-- A burned-out fast charger (st16 only): tiles BURNT_TILE .. BURNT_TILE + 3.
local function isBurntChargerTile(obj)
    local id = fastTileId(obj)
    return id ~= nil and id >= Charging.BURNT_TILE and id <= Charging.BURNT_TILE + 3
end
Charging.isBurntChargerTile = isBurntChargerTile

-- a DC fast charger that works, by sprite name like the home charger. The burned-out ones share the tileset
-- and are left out HERE: every charging path (the car menu, the right-click, the server's check, the look)
-- asks this, so none of them ever sees one.
local function isFastChargerTile(obj)
    local id = fastTileId(obj)
    return id ~= nil and not (id >= Charging.BURNT_TILE and id <= Charging.BURNT_TILE + 3)
end
Charging.isFastChargerTile = isFastChargerTile

-- Either kind: what is fixed at a gas station (cannot be smashed or dismantled; the ledger's "already stands there").
function Charging.isFastChargerFixture(obj)
    return fastTileId(obj) ~= nil
end

local function fastChargerOn(sq)
    local tiles = sq:getObjects()
    for i = 0, tiles:size() - 1 do
        local obj = tiles:get(i)
        if isFastChargerTile(obj) then return obj end
    end
    return nil
end
Charging.isPump = isPump
Charging.chargerOn = chargerOn
Charging.fastChargerOn = fastChargerOn

local function burntChargerOn(sq)
    local tiles = sq:getObjects()
    for i = 0, tiles:size() - 1 do
        local obj = tiles:get(i)
        if isBurntChargerTile(obj) then return obj end
    end
    return nil
end
Charging.burntChargerOn = burntChargerOn

-- The finder of a source kind: fast -> the DC fast charger, else the home charger.
local function finderOf(kind)
    if kind == "fast" then return fastChargerOn end
    return chargerOn
end

-- How far the port may be from a source of `kind`: "fast", "slow" (home charger) or "station" (a placed power station).
function Charging.portRange(kind)
    if kind == "fast" then return Charging.FAST_PORT_RANGE end
    if kind == "station" then return Charging.STATION_PORT_RANGE end
    return Charging.PORT_RANGE
end

---------------------------------------------------------------------------
-- Charging port: the
-- charger must be within PORT_RANGE squares of the vehicle's charging port
-- area centre - the same square-box rule as vanilla refuelling, where the
-- pump must be within 2 squares of the GasTank area centre (ISVehiclePartMenu.
-- getNearbyFuelPump); the range is 4. Models without that area fall back to START_RANGE
-- squares around the vehicle centre.
---------------------------------------------------------------------------

-- World position (floats) of the port area centre, or nil (getAreaCenter
-- returns null for an unknown area, BaseVehicle:7531).
local function portPoint(vehicle)
    local cfg = Registry.get(vehicle)
    local area = cfg and cfg.chargePortArea
    if not area then return nil end
    local c = vehicle:getAreaCenter(area)
    if not c then return nil end
    return c:getX(), c:getY()
end

-- Square coordinates of the port area centre, or nil (two integers).
function Charging.portCenter(vehicle)
    local x, y = portPoint(vehicle)
    if not x then return nil end
    return math.floor(x), math.floor(y)
end

-- With a port: the square box of PORT_RANGE around the port centre's
-- square, exactly like vanilla refuelling (ISVehiclePartMenu.
-- getNearbyFuelPump; the one-sided feel comes from walking to the port, see Menu.beginCharge);
-- The range is portRange(kind); `kind` may be left out: then "fast" when `sq` holds a DC fast charger, else
-- "slow". A power station MUST pass "station": left out, it is taken
-- for "slow" and quietly reaches 4.
-- Without a port area: the box of START_RANGE around the vehicle centre's square, any kind.
-- Also what keeps a charge going (Charging.check): the same rule, read from the charge's source square.
local function reachesXY(vehicle, x, y, kind)
    local px, py = Charging.portCenter(vehicle)
    local r = Charging.portRange(kind)
    if not px then
        px, py, r = math.floor(vehicle:getX()), math.floor(vehicle:getY()), Charging.START_RANGE
    end
    return math.abs(x - px) <= r and math.abs(y - py) <= r
end

-- Is the cable's way from the source square to the port square blocked? The squares on the straight
-- line (Bresenham) are walked; a sideways step asks a:isBlockedTo(b) (42.22 IsoGridSquare:936-938 = a wall, a
-- blocked window, a blocked door, a stair edge; an open door / window does not block), a diagonal step tries both
-- turns (x first, y first) and passes when either is clear, since isWallTo only knows sideways
-- neighbours (:3069) - so a corner with both walls still blocks. Solid objects (furniture, the charger itself) do not
-- block: the cable goes over them, whether the character can walk there is the path-finder's call. A square that is
-- not loaded, or another level, counts as blocked (better refuse than lay a cable through the unknown). Rooms are not
-- looked at: an open garage door between inside and outside is fine.
local function stepBlocked(cell, x0, y0, x1, y1, z)
    local a, b = cell:getGridSquare(x0, y0, z), cell:getGridSquare(x1, y1, z)
    return not a or not b or a:isBlockedTo(b)
end

local function diagonalBlocked(cell, x0, y0, x1, y1, z)
    -- x first: (x0,y0) -> (x1,y0) -> (x1,y1); y first: (x0,y0) -> (x0,y1) -> (x1,y1)
    if not stepBlocked(cell, x0, y0, x1, y0, z) and not stepBlocked(cell, x1, y0, x1, y1, z) then return false end
    if not stepBlocked(cell, x0, y0, x0, y1, z) and not stepBlocked(cell, x0, y1, x1, y1, z) then return false end
    return true
end

function Charging.cableBlockedBetween(x0, y0, z0, x1, y1, z1)
    if z0 ~= z1 then return true end
    local cell = getCell()
    if not cell or not cell:getGridSquare(x0, y0, z0) then return true end
    local dx, dy = math.abs(x1 - x0), math.abs(y1 - y0)
    local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
    local err = dx - dy
    local x, y = x0, y0
    while x ~= x1 or y ~= y1 do
        local e2 = 2 * err
        local nx, ny = x, y
        if e2 > -dy then err = err - dy; nx = x + sx end
        if e2 < dx then err = err + dx; ny = y + sy end
        local blocked
        if nx ~= x and ny ~= y then
            blocked = diagonalBlocked(cell, x, y, nx, ny, z0)
        else
            blocked = stepBlocked(cell, x, y, nx, ny, z0)
        end
        if blocked then return true end
        x, y = nx, ny
    end
    return false
end

-- The vehicle's port square to the source square `sq`. A model without a port area: never blocked (it starts right
-- away, no walk, no cable look).
function Charging.cableBlocked(vehicle, sq)
    local px, py = Charging.portCenter(vehicle)
    if not px or not sq then return false end
    return Charging.cableBlockedBetween(sq:getX(), sq:getY(), sq:getZ(), px, py, math.floor(vehicle:getZ()))
end

function Charging.portReaches(vehicle, sq, kind)
    return reachesXY(vehicle, sq:getX(), sq:getY(), kind or (fastChargerOn(sq) and "fast" or "slow"))
end

-- The best source of `kind` in the square box of `radius` around (bx, by) for this vehicle, or nil. Best = a fast
-- charger no other car holds first (the first one scanned could be
-- the next stall's charger, busy or not), then the nearest to the square of (fx, fy) in squares (the reach rule's
-- distance), then by the true distance from (fx, fy) to the square's centre, then scan order. All busy: the nearest
-- busy one (the menu says "busy", not "no charger"). Home chargers too, one car each. Right after "busy", one whose
-- cable way to the port is blocked (Charging.cableBlocked) goes behind the clear ones, so a clear charger next to a
-- blocked one is offered instead of greying the whole kind out. All blocked: the nearest blocked one (the menu says
-- "cable blocked").
local function bestSource(vehicle, kind, bx, by, radius, fx, fy, z)
    local finder = finderOf(kind)
    local best, bestKey
    local ox, oy = math.floor(fx), math.floor(fy)
    eachSquare(bx, by, z, radius, function(sq)
        local obj = finder(sq)
        if not obj then return nil end
        local busy = Charging.sourceBusy(sq, kind, vehicle) and 1 or 0
        local dx, dy = sq:getX() - ox, sq:getY() - oy
        local ex, ey = sq:getX() + 0.5 - fx, sq:getY() + 0.5 - fy
        local blocked = Charging.cableBlocked(vehicle, sq) and 1 or 0
        local key = { busy, blocked, math.max(math.abs(dx), math.abs(dy)), ex * ex + ey * ey }
        local better = not bestKey
        for i = 1, #key do
            if better or key[i] ~= bestKey[i] then
                better = better or key[i] < bestKey[i]
                break
            end
        end
        if better then
            best, bestKey = obj, key
        end
        return nil
    end)
    return best
end

-- A source of `kind` for this vehicle: the best one the port reaches if there is one, else the best one around the
-- vehicle, still measured from the port (so the menu can grey it out and say "the port is too far" instead of
-- showing nothing, and names the charger the player stands at).
function Charging.findSourceFor(vehicle, kind)
    local z = math.floor(vehicle:getZ())
    local fx, fy = portPoint(vehicle)
    if fx then
        local hit = bestSource(vehicle, kind, fx, fy, Charging.portRange(kind), fx, fy, z)
        if hit then return hit end
        return bestSource(vehicle, kind, vehicle:getX(), vehicle:getY(), Charging.START_RANGE, fx, fy, z)
    end
    local vx, vy = vehicle:getX(), vehicle:getY()
    return bestSource(vehicle, kind, vx, vy, Charging.START_RANGE, vx, vy, z)
end

function Charging.findFastChargerNear(x, y, z, radius)
    return eachSquare(x, y, z, radius or Charging.START_RANGE, fastChargerOn)
end

function Charging.findChargerNear(x, y, z, radius)
    return eachSquare(x, y, z, radius or Charging.START_RANGE, chargerOn)
end

local function sourceOn(sq)
    local fast = fastChargerOn(sq)
    if fast then return { kind = "fast", obj = fast } end
    local charger = chargerOn(sq)
    if charger then return { kind = "slow", obj = charger } end
    return nil
end

-- Orthogonal neighbours first, then diagonal ones.
local NEIGHBOURS = { { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }

-- The charging source a right-click meant: on one of the clicked squares,
-- else on a square next to one (the placed charger is drawn
-- high in its tile, so the click often lands on the neighbour).
-- Returns { kind, obj } or nil.
local function findAt(squares, on)
    for _, sq in ipairs(squares) do
        local hit = on(sq)
        if hit then return hit end
    end
    local cell = getCell()
    for _, sq in ipairs(squares) do
        for _, d in ipairs(NEIGHBOURS) do
            local n = cell:getGridSquare(sq:getX() + d[1], sq:getY() + d[2], sq:getZ())
            local hit = n and on(n)
            if hit then return hit end
        end
    end
    return nil
end

function Charging.sourceAt(squares)
    return findAt(squares, sourceOn)
end

-- The burned-out charger a right-click meant: the same clicked squares and neighbours as
-- sourceAt, which leaves it out. Asked only when sourceAt found nothing: a working charger wins.
function Charging.burntAt(squares)
    return findAt(squares, burntChargerOn)
end

-- The source object recorded in the charge state, if it still exists.
function Charging.sourceSquare(charge)
    return getCell():getGridSquare(charge.x, charge.y, charge.z)
end

-- A save from before the fast chargers may hold a fast charge on a pump square: no fast charger there, so it stops as
-- "noSource" like any source that is gone.
function Charging.findSource(charge, sq)
    if not sq then return nil end
    return finderOf(charge.kind)(sq)
end

---------------------------------------------------------------------------
-- Start / stop / per-update check
---------------------------------------------------------------------------

-- 已经充满、正由桩供电。冰箱、车灯直接扣电池，下一次更新桩才补上，所以留半个百分点（显示出来正好是 100 %）。
Charging.HELD_SOC = 0.995
function Charging.isHeld(vehicle)
    local c = State.get(vehicle).charge
    return c ~= nil and (NEVLib.Battery.getSoc(vehicle)) >= Charging.HELD_SOC
end

function Charging.isCharging(vehicle)
    return State.get(vehicle).charge ~= nil
end

-- One charger charges one car, the DC fast charger and the home charger alike.
-- True when another NEV already holds a charge of `kind` on `sq`. First come first served: only a start asks, a
-- running charge is never cut (a save with two cars on one charger goes on, Charging.check does not ask), a late car
-- is refused (no queue, no hand-over). The other car's port reaches within portRange(kind) of the charger, its
-- centre lies at most START_RANGE from its port, so every square of that box is looked at.
function Charging.sourceBusy(sq, kind, vehicle)
    if not sq then return false end
    local cell = getCell()
    local r = Charging.portRange(kind) + Charging.START_RANGE
    for dy = -r, r do
        for dx = -r, r do
            local s = cell:getGridSquare(sq:getX() + dx, sq:getY() + dy, sq:getZ())
            local v = s and s:getVehicleContainer()
            if v and v ~= vehicle and Registry.isNEV(v) then
                local charge = State.get(v).charge
                if charge and charge.kind == kind and charge.x == sq:getX() and charge.y == sq:getY()
                    and charge.z == sq:getZ() then
                    return true
                end
            end
        end
    end
    return false
end

-- The name the fast charger's look (client/NEVLib/FastChargerLook.lua) and the tests use.
function Charging.fastChargerBusy(sq, vehicle)
    return Charging.sourceBusy(sq, "fast", vehicle)
end

-- Why charging could not start (nil = can start).
function Charging.cannotStart(vehicle, kind, sourceObj)
    local cfg = Registry.get(vehicle)
    if not cfg then return "notNEV" end
    if not sourceObj then return "noSource" end
    local _, part = NEVLib.Battery.getSoc(vehicle)
    if not part then return "noBattery" end
    -- No charging while the car powers the area (it would feed itself)
    if State.get(vehicle).v2l and State.get(vehicle).v2l.on then return "v2lOn" end
    if not Charging.portReaches(vehicle, sourceObj:getSquare()) then return "portFar" end
    if Charging.cableBlocked(vehicle, sourceObj:getSquare()) then return "cableBlocked" end   -- the cable's way to the port
    -- a source found by chargerOn is a home charger whatever kind the request named (Net.startCharge)
    if Charging.sourceBusy(sourceObj:getSquare(), kind == "fast" and "fast" or "slow", vehicle) then return "sourceBusy" end
    if not Charging.squarePowered(sourceObj:getSquare()) then
        return Charging.unpaidPowerReason(sourceObj:getSquare()) or "noPower"
    end
    return nil
end

function Charging.start(vehicle, kind, sourceObj)
    local why = Charging.cannotStart(vehicle, kind, sourceObj)
    if why then return false, why end
    -- the parked time before this moment is not charging time
    NEVLib.Battery.settle(vehicle, "chargeStart")
    local sq = sourceObj:getSquare()
    local st = State.get(vehicle)
    -- t0 / ms0: game hours and real milliseconds at the start, so the stop
    -- line shows both durations (game vs real time; ms is meaningless after a save / load)
    st.charge = { kind = kind, x = sq:getX(), y = sq:getY(), z = sq:getZ(),
                  sx = vehicle:getX(), sy = vehicle:getY(),
                  t0 = getGameTime():getWorldAgeHours(), ms0 = getTimestampMs(), src = Charging.powerSource(sq) }
    vehicle:setNeedPartsUpdate(true)
    Util.log("CHARGE", { event = "start", kind = kind, soc = (NEVLib.Battery.getSoc(vehicle)),
                         fullMin = Charging.fullMinutes(Registry.get(vehicle), kind, Registry.installedBatteryKWh(vehicle)) })
    return true
end

-- Called after every stop with (vehicle, reason, charge): `charge` is the state that ended (kind, x, y, z), the
-- vehicle's own is already nil. Single player and the server only (a multiplayer client never ends a charge; its
-- state arrives with the car's modData). Once per stop. A car deleted or destroyed while charging is no stop: no
-- call, so this is no counter to pair with the starts. An error in one is logged
-- and the stop stands.
local stopListeners = {}
function Charging.onStop(fn)
    stopListeners[#stopListeners + 1] = fn
end

-- The one way a charge ends (far, noSource, noPower, noBattery, manual):
-- nothing else clears the vehicle's charge state.
function Charging.stop(vehicle, reason)
    local st = State.get(vehicle)
    if not st.charge then return end
    NEVLib.Battery.settle(vehicle, "chargeStop") -- no-op when called from the battery update
    if not st.charge then return end          -- the settle itself ended it (far, noPower ...)
    Charging.refill(vehicle)
    local c = st.charge
    Util.log("CHARGE", { event = "stop", kind = c.kind, reason = reason or "?",
                         soc = (NEVLib.Battery.getSoc(vehicle)),
                         gameMin = c.t0 and (getGameTime():getWorldAgeHours() - c.t0) * 60 or -1,
                         realMs = c.ms0 and getTimestampMs() - c.ms0 or -1 })
    st.charge = nil
    st.chargeStopReason = reason
    if isClient and isClient() then return end
    for _, fn in ipairs(stopListeners) do
        local ok, err = pcall(fn, vehicle, reason, c)
        if not ok then Util.log("ERROR", { where = "chargeOnStop", msg = tostring(err) }) end
    end
end

-- Another mod's power drops for a moment between vanilla clearing its registration (IsoChunk.checkForMissingGenerators,
-- on chunk load) and the mod registering it again (wind power: every 2 s, SuWindPower_System REFRESH_MS). A charge whose
-- power last came from another mod pauses through such a gap and stops only when the power has been away
-- OTHER_GRACE_MS; one whose power last came from the grid or a vanilla generator stops at once, as before. By the power
-- the charge itself last used (charge.src, saved with it), not by what the square had: a square that went from another
-- mod's power to a generator's has no grace left. The clock starts at the first check that finds the power gone, not at
-- the last one that saw it: the battery update runs once a game minute, a real minute apart on a 24-hour day. `lost`
-- maps the charge to that first miss (real ms, weak keys: a charge that ended is forgotten); power back clears it.
Charging.OTHER_GRACE_MS = 10000
local powerLost = setmetatable({}, { __mode = "k" })

-- Powered now (src = its source): clear the miss. Not powered (src = nil): true while the gap may still be another
-- mod's re-registering.
function Charging.otherPowerGrace(lost, key, src, lastSrc)
    if src ~= nil then
        lost[key] = nil
        return false
    end
    if lastSrc ~= "other" then return false end
    local now = getTimestampMs and getTimestampMs() or 0
    local at = lost[key]
    if at == nil then
        lost[key] = now
        return true
    end
    return now - at < Charging.OTHER_GRACE_MS
end

-- Called from the battery update. Returns the charging power in kW (0 when
-- not charging or paused) and, when charging must end, a stop reason.
-- "far": the port is out of the source's reach, the start's rule. From the charge's coordinates, so it is known
-- before the source square is loaded. charge.sx / sy are still written by start (an older version reads them).
function Charging.check(vehicle, cfg, capKWh)
    local st = State.get(vehicle)
    local charge = st.charge
    if not charge then return 0, nil end
    if not reachesXY(vehicle, charge.x, charge.y, charge.kind) then
        return 0, "far"
    end
    local sq = Charging.sourceSquare(charge)
    if not sq then return 0, nil end -- source square not loaded: pause
    if not Charging.findSource(charge, sq) then return 0, "noSource" end
    local src = Charging.powerSource(sq, true)
    if Charging.otherPowerGrace(powerLost, charge, src, charge.src) then return 0, nil end
    if not src then return 0, "noPower" end
    if charge.src ~= src then charge.src = src end
    return Charging.rateKW(cfg, charge.kind, capKWh, Registry.installedBatteryKWh(vehicle)), nil
end

---------------------------------------------------------------------------
-- Generator fuel: a generator pays for what it
-- charges by the energy, at the library's one price (Registry.FUEL_KWH_PER_L,
-- 1 L = 30.6 kWh) x the sandbox factor - home chargers, DC fast chargers on
-- generator power and power stations alike. Grid power is free. Placed items never join the generator's
-- own consumer list, and neither does a DC fast charger (our
-- own map object, not a vanilla consumer), so we take the fuel ourselves.
---------------------------------------------------------------------------

-- How far a generator reaches: vanilla's GeneratorTileRange and GeneratorVerticalPowerRange. LG Extended Electricity
-- (workshop 3779562002) takes the range over by default: it holds vanilla's two options at 1 and lights each running
-- generator's circle itself, out to its own GeneratorRange / GeneratorVerticalRange. Searching only 1 square there would
-- find no vanilla generator and let it charge for free. Its own answer is asked when it is loaded (global LGEE:
-- generatorRange / generatorVertical, LGEECore): it knows whether this boot took the range over, which its switch alone
-- does not say - switched off mid-session the takeover holds until the restart (EE.takeoverLatched), switched off at
-- boot the vanilla range stands. Without it the options are read the way it reads them (EE.takeoverActive /
-- verticalTakeoverActive, the boot latch aside).
local function wholeOption(v, fallback)
    if type(v) ~= "number" or v < 1 then return fallback end
    return math.floor(v)
end

local function lgRange()
    local ee = LGEE
    if type(ee) ~= "table" or type(ee.generatorRange) ~= "function" or type(ee.generatorVertical) ~= "function" then
        return nil
    end
    local ok, range, vertical = pcall(function() return ee.generatorRange(), ee.generatorVertical() end)
    if not ok or type(range) ~= "number" or type(vertical) ~= "number" then return nil end
    return wholeOption(range, 20), math.max(0, math.floor(vertical))
end

-- This side's own reading (single player, a server; a client until the server's answer arrives).
function Charging.localGeneratorRange()
    local range, vertical = lgRange()
    if range then return range, vertical end
    range = wholeOption(Config.vanilla("GeneratorTileRange", 20), 20)
    vertical = wholeOption(Config.vanilla("GeneratorVerticalPowerRange", 3), 3)
    local lg = SandboxVars and SandboxVars.LGExtendedElectricity
    if type(lg) == "table" and lg.Enabled == true and lg.TakeOverGeneratorRange ~= false and range == 1 then
        range = wholeOption(lg.GeneratorRange, 20)
        if lg.TakeOverGeneratorVerticalRange ~= false and vertical == 1 then
            vertical = wholeOption(lg.GeneratorVerticalRange, 1)
        end
    end
    return range, vertical
end

-- In multiplayer a client takes the server's range. LG keeps its boot takeover only on the server (EE.takeoverLatched,
-- LGEEGrid); with the switch turned off mid-session the sandbox options reach the clients (vanilla options still 1)
-- but the latch does not, so a client reading for itself would search 1 square where the server searches LG's range:
-- a far generator paying on the server would be free on the client, a car's vehicle-to-load refused there let through
-- here. The client asks (genRange) when it has no answer and again every RANGE_ASK_MS; the server sends its answer to
-- every client when it changes. Until the first answer the client reads for itself.
Charging.RANGE_ASK_MS = 60000
Charging.serverRange = nil         -- client: { range, vertical, at } from the server
local rangeAskedAt = nil           -- client: when it last asked
local rangeSent = nil              -- server: what it last sent everyone

local function forgetPayers() end   -- set below, once the remembered payers exist

-- Server: the answer to a client's genRange (player), or to every client (player = nil).
function Charging.sendRange(player)
    if not sendServerCommand then return end
    local range, vertical = Charging.localGeneratorRange()
    local args = { range = range, vertical = vertical }
    if player then sendServerCommand(player, "NEVLib", "genRange", args)
    else sendServerCommand("NEVLib", "genRange", args) end
end

-- Client: the server's answer (ServerCommands genRange).
function Charging.setServerRange(args)
    if type(args) ~= "table" or type(args.range) ~= "number" or type(args.vertical) ~= "number" then return end
    local old = Charging.serverRange
    local range, vertical = wholeOption(args.range, 20), math.max(0, math.floor(args.vertical))
    Charging.serverRange = { range = range, vertical = vertical, at = getTimestampMs and getTimestampMs() or 0 }
    if not old or old.range ~= range or old.vertical ~= vertical then forgetPayers() end
end

local function askServerRange()
    local now = getTimestampMs and getTimestampMs() or 0
    local s = Charging.serverRange
    if s and now - s.at < Charging.RANGE_ASK_MS then return end
    if rangeAskedAt and now - rangeAskedAt < Charging.RANGE_ASK_MS / 6 then return end
    local player = getPlayer and getPlayer()
    if not player or not sendClientCommand then return end
    rangeAskedAt = now
    sendClientCommand(player, "NEVLib", "genRange", {})
end

function Charging.generatorRange()
    if isClient and isClient() then
        askServerRange()
        local s = Charging.serverRange
        if s then return s.range, s.vertical end
        return Charging.localGeneratorRange()
    end
    local range, vertical = Charging.localGeneratorRange()
    if isServer and isServer() and (not rangeSent or rangeSent.range ~= range or rangeSent.vertical ~= vertical) then
        local first = rangeSent == nil
        rangeSent = { range = range, vertical = vertical }
        if not first then Charging.sendRange(nil) end    -- changed: tell every client; at boot they ask themselves
    end
    return range, vertical
end

-- A solar mod's battery bank built as an IsoGenerator: Immersive Solar Arrays and its forks, and Plysken Solar Revolution
-- on the same tile sheet (LG Extended Electricity's FOREIGN_SHEET knows it by that sheet); Jeeve's and Kader come from the
-- same lineage. The bank wears solarmod_tileset_01_0 and re-dresses with its charge (PowerBankObject_Server). Its fuel is a mirror of the bank's charge that the mod writes or never refills,
-- so it is not ours to burn or switch off (ISA: drained to 0 and switched off, the house goes dark). Its power counts as
-- another mod's (OTHER_POWER). A vanilla generator wired to an ISA bank as its backup (the failsafe tile _15 stands on
-- that generator's square, not on the generator) is a vanilla generator.
Charging.SOLAR_BANK_TILESET = "solarmod_tileset_01_"
function Charging.isSolarBank(obj)
    local sprite = obj and obj:getSprite()
    local name = sprite and sprite:getName()
    return name ~= nil and string.sub(name, 1, #Charging.SOLAR_BANK_TILESET) == Charging.SOLAR_BANK_TILESET
end

-- A running generator that pays by its fuel: not a car's vehicle-to-load, not a solar bank.
local function paysFuel(gen)
    return not Charging.isV2LGenerator(gen) and not Charging.isSolarBank(gen)
end

-- The nearest running generator whose area covers `sq`: within
-- the range (generatorRange), on the same level or up to the vertical range
-- levels above / below (IsoGenerator.isPoweringSquare:671). Where areas overlap vanilla has no single
-- "the" generator; the nearest one pays, one on this level before any other.
-- Its fuel and on / off reach the clients by themselves: IsoGenerator.setFuel
-- and setActivated sync() on a server (:482-489, :495-522).
-- Every loaded generator is in the cell's list of objects to update (IsoGenerator.addToWorld, every side), so nothing has
-- to walk the squares. A car park's cars all settle in the same tick: a running charge takes the list the car before it
-- made (GEN_LIST_MS), anything else makes it anew. The cell adds at the end, so the same length with the same last
-- object means nothing came since: a generator just loaded is never missed (its car would charge for free).
Charging.GEN_LIST_MS = 50
local genList, genListAt, genListSize, genListLast = nil, 0, 0, nil
local function generators(periodic)
    local now = getTimestampMs and getTimestampMs() or 0
    local objs = getCell():getProcessIsoObjects()
    local size = objs:size()
    local last = size > 0 and objs:get(size - 1) or nil
    if periodic and genList and size == genListSize and last == genListLast
            and now >= genListAt and now - genListAt < Charging.GEN_LIST_MS then
        return genList
    end
    genList, genListAt, genListSize, genListLast = {}, now, size, last
    for i = 0, size - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoGenerator") then genList[#genList + 1] = o end
    end
    return genList
end

local function scanGenerator(sq, range, vertical, v2l, periodic)
    local cell = getCell()
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    v2l = v2l == true
    local best, bestLevel, bestD = nil, 1e9, 1e9
    for _, gen in ipairs(generators(periodic)) do
        local gs = gen:getSquare()
        if gs and gen:isActivated() then
            local dz = gs:getZ() - z
            -- this level first, then the one below before the one above
            local level = dz <= 0 and -2 * dz or 2 * dz + 1
            local d = Util.dist(x, y, gs:getX(), gs:getY())
            -- never a car's vehicle-to-load: where it overlaps a vanilla one, that one pays.
            -- v2l = true looks for the vehicle-to-load ones only (the refusal's reason, Charging.onlyV2L).
            if math.abs(dz) <= vertical and d <= range and (level < bestLevel or (level == bestLevel and d < bestD))
                    and cell:getGridSquare(gs:getX(), gs:getY(), gs:getZ()) == gs and gs:getGenerator() == gen
                    and (v2l and Charging.isV2LGenerator(gen) or (not v2l and paysFuel(gen))) then
                best, bestLevel, bestD = gen, level, d
            end
        end
    end
    return best
end

-- Every chunk a generator powering `sq` could stand in is loaded on this side. By chunk (IsoCell.getChunkForGridSquare
-- :361, 8 x 8, all levels), not by square: an upper floor with nothing built is nil squares in a loaded chunk. Only the
-- chunks that reach into the circle (the reach is round, IsoGenerator.isPoweringSquare): a corner chunk of the bounding
-- square with no square in range holds no generator that could power `sq`.
local CHUNK = 8
local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
local function rangeLoaded(sq, range)
    local cell = getCell()
    local x, y = sq:getX(), sq:getY()
    for cy = math.floor((y - range) / CHUNK), math.floor((y + range) / CHUNK) do
        for cx = math.floor((x - range) / CHUNK), math.floor((x + range) / CHUNK) do
            local nx = clamp(x, cx * CHUNK, cx * CHUNK + CHUNK - 1)
            local ny = clamp(y, cy * CHUNK, cy * CHUNK + CHUNK - 1)
            if Util.dist(x, y, nx, ny) <= range and cell:getChunkForGridSquare(cx * CHUNK, cy * CHUNK, 0) == nil then
                return false
            end
        end
    end
    return true
end

-- What pays for a square's electricity when the grid does not (Charging.payerFor):
-- a vanilla generator; OTHER_POWER = another mod's power - the square has electricity, every chunk in generator range is
-- loaded, and neither a vanilla generator nor a car's vehicle-to-load is found there (wind and solar mods that register
-- squares with chunk:addGeneratorPos and no generator, a wiring mod's far end, a solar bank): free, like the grid; nil =
-- nobody (a generator's chunk not loaded: "powerUnseen", or only a car's vehicle-to-load: "v2lPower").
-- The scan goes over every object the cell updates, and a power station charging asks twice a frame. The answer is
-- remembered per square and only re-checked (the generator still running, standing on its square, in range); a full
-- scan again when that fails and every GEN_RESCAN_MS, so the nearest one pays when another is started, and a vanilla
-- generator started where another mod's power was takes over within that time. "Nobody" is remembered too, with what
-- it saw (the square lit, the range loaded, a car's vehicle-to-load near), but only a running charge reads it back
-- (periodic = true: a car's charge check, a power station paused in its grace asking at every settlement). Those three
-- are asked again each time and any change scans at once - a chunk loading or a car switching off its vehicle-to-load -
-- so such a refusal lasts while nothing it rests on has moved (a vanilla generator started beside a car's
-- vehicle-to-load is seen within GEN_RESCAN_MS). A menu or a start never reads it: a generator just started is seen
-- there at once, as before.
Charging.OTHER_POWER = "other"
Charging.GEN_RESCAN_MS = 5000
local genMemo, genMemoSize = {}, 0
forgetPayers = function() genMemo, genMemoSize = {}, 0 end
-- Still in the world: an unloaded chunk's squares keep their objects (IsoChunk.removeFromWorld -> softClear keeps the
-- special objects, getGenerator reads them) but the cell no longer returns them - a generator there is not seen.
local function stillPowers(gen, sq, range, vertical)
    if not gen:isActivated() then return false end
    local gs = gen:getSquare()
    if not gs or gs:getGenerator() ~= gen then return false end
    if getCell():getGridSquare(gs:getX(), gs:getY(), gs:getZ()) ~= gs then return false end
    if math.abs(gs:getZ() - sq:getZ()) > vertical then return false end
    return Util.dist(sq:getX(), sq:getY(), gs:getX(), gs:getY()) <= range
end

-- That generator, found for another square, runs and pays for this one too (FastChargerLook: one search a car park).
function Charging.poweredBy(gen, sq)
    local range, vertical = Charging.generatorRange()
    return stillPowers(gen, sq, range, vertical) and Config.vanilla("AllowExteriorGenerator", true) == true
end

local function squareKey(sq)
    return sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()
end

local function nowMs()
    return getTimestampMs and getTimestampMs() or 0
end

-- A car's vehicle-to-load switched on within reach of `sq`, by the cars' own record (V2L.start notes where it put its
-- generator; the car's state reaches the clients with its modData). Cheap next to a square scan: the remembered
-- "another mod's power" is re-checked with it on every ask, so a car starting its vehicle-to-load there is refused at
-- once, not after GEN_RESCAN_MS.
local function v2lCarNear(sq, range, vertical)
    local cell = getCell()
    local set = cell and cell:getVehicles()
    if not set then return false end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    local it = set:iterator()
    while it:hasNext() do
        local v = it:next()
        local d = v and Registry.isNEV(v) and State.get(v).v2l
        if d and d.on and d.gx ~= nil and math.abs((d.gz or 0) - z) <= vertical
                and Util.dist(x, y, d.gx, d.gy) <= range then
            return true
        end
    end
    return false
end

function Charging.payerFor(sq, periodic)
    if not sq then return nil end
    local range, vertical = Charging.generatorRange()
    local key = squareKey(sq)
    local now = nowMs()
    local m = genMemo[key]
    if m and now - m.at < Charging.GEN_RESCAN_MS then
        if m.gen and stillPowers(m.gen, sq, range, vertical) then return m.gen end
        -- remembered as another mod's power: only the vanilla-generator scan is skipped (a generator started there is
        -- seen within GEN_RESCAN_MS and pays from then); the rest is asked again - a chunk unloaded or a car's
        -- vehicle-to-load started since must refuse now (powerUnseen / v2lPower), never charge free
        if m.other and sq:haveElectricity() and rangeLoaded(sq, range) and not v2lCarNear(sq, range, vertical) then
            return Charging.OTHER_POWER
        end
        if m.none and periodic and m.lit == sq:haveElectricity() and m.loaded == rangeLoaded(sq, range)
                and m.v2l == v2lCarNear(sq, range, vertical) then
            return nil
        end
    end
    local gen = scanGenerator(sq, range, vertical, false, periodic)
    local other = gen == nil and sq:haveElectricity() and rangeLoaded(sq, range)
        and scanGenerator(sq, range, vertical, true, periodic) == nil
    if not m then
        if genMemoSize >= 256 then genMemo, genMemoSize = {}, 0 end   -- bounded: a few charging spots at a time
        genMemoSize = genMemoSize + 1
    end
    if gen then
        genMemo[key] = { gen = gen, at = now }
        return gen
    end
    if other then
        genMemo[key] = { other = true, at = now }
        return Charging.OTHER_POWER
    end
    genMemo[key] = { none = true, at = now, lit = sq:haveElectricity(), loaded = rangeLoaded(sq, range),
                     v2l = v2lCarNear(sq, range, vertical) }
    return nil
end

-- The vanilla generator paying for `sq`, or nil (another mod's power, or none found). periodic: see payerFor.
local function findGenerator(sq, periodic)
    local payer = Charging.payerFor(sq, periodic)
    if payer == Charging.OTHER_POWER then return nil end
    return payer
end
Charging.findGenerator = findGenerator

-- A running vehicle-to-load generator covering `sq` (same range as a vanilla one), or nil. Not remembered: asked when
-- charging is refused (a menu being shown), and when another mod's power is re-checked (every GEN_RESCAN_MS).
function Charging.findV2LGenerator(sq)
    local range, vertical = Charging.generatorRange()
    return scanGenerator(sq, range, vertical, true)
end

-- The generator powering a source square, or nil (grid power, another mod's power, or none). periodic: see payerFor.
function Charging.generatorFor(sq, periodic)
    if not sq or sq:hasGridPower() then return nil end
    return findGenerator(sq, periodic)
end

---------------------------------------------------------------------------
-- What a kWh costs: charged X kWh cost X / E x GeneratorFuelFactor litres;
-- putting those X kWh out again burns X / E of the hidden generator's fuel, the same a vanilla generator burns for
-- the same appliances: one round gains nothing at the default factor. Not scaled by the vanilla
-- GeneratorFuelConsumption (the vehicle-to-load side already follows it; scaling here would bring the gain back
-- when it is set low); a consumption of 0 (free fuel) takes nothing, like vanilla.
---------------------------------------------------------------------------

Charging.FUEL_EPS = 1e-6   -- litres; below this the fuel counts as gone (float32)

-- Litres per kWh charged on generator power (0 = free).
function Charging.fuelPerKWh()
    if Config.vanilla("GeneratorFuelConsumption", Charging.VANILLA_GEN_CONSUMPTION) <= 0 then return 0 end
    return Config.get("GeneratorFuelFactor") / Registry.FUEL_KWH_PER_L
end

-- kWh a generator's fuel still pays for (nil = no limit: free).
function Charging.kwhLeft(generator)
    local per = Charging.fuelPerKWh()
    if per <= 0 then return nil end
    return math.max(0, generator:getFuel()) / per
end

-- Take the fuel for `kwh` charged; never below 0. Emptied here -> switch it
-- off ourselves, as vanilla does when its own consumption empties it: vanilla
-- only looks at the fuel when the game hour changes (IsoGenerator.update,
-- IsoGenerator.java:217-237), so an emptied generator would keep powering the area for up to an hour. Off -> the
-- square loses power -> charging stops with noPower.
local function takeFuel(generator, litres)
    local left = math.max(0, generator:getFuel() - litres)
    generator:setFuel(left)
    if left <= 0 and generator:isActivated() then
        generator:setActivated(false)
        Util.log("CHARGE", { event = "generatorEmpty" })
    end
end

-- The fuel for `kwh` charged on `generator` (a car or a power station).
function Charging.burnFuelKWh(generator, kwh)
    if not generator or not kwh or kwh <= 0 then return end
    local litres = kwh * Charging.fuelPerKWh()
    if litres <= 0 then return end
    -- the cap (kwhLeft) lets a charge take exactly the fuel there is; the float32 fuel (IsoGenerator.fuel) may keep
    -- a crumb, and a running generator with a crumb would pay for nothing more and never switch off
    if generator:getFuel() - litres < Charging.FUEL_EPS then litres = generator:getFuel() end
    takeFuel(generator, litres)
end

-- 桩最近一次更新里没用完的电（kWh），按那次充电的状态表记。冰箱在电池更新之后才扣同一段时间的电，直接从这里出；
-- 车灯由原版自己扣，下一次更新拿这份补上。所以离开几天后的一次补算，电池也不会少一截。
local spareKWh = setmetatable({}, { __mode = "k" })

function Charging.setSpare(charge, kwh) spareKWh[charge] = math.max(0, kwh) end

-- 从里面取最多 want kWh，桩接发电机时照样付油 -> 取到多少。桩这时没电就取不到：电池更新可能刚把发电机的油用光
function Charging.takeSpare(vehicle, want)
    local charge = State.get(vehicle).charge
    local spare = charge and spareKWh[charge] or 0
    if spare <= 0 or want <= 0 then return 0 end
    local sq = Charging.sourceSquare(charge)
    if not Charging.findSource(charge, sq) or not Charging.powerSource(sq, true) then return 0 end
    local generator = Charging.generatorFor(sq, true)
    local got = math.min(spare, want, generator and Charging.kwhLeft(generator) or math.huge)
    spareKWh[charge] = spare - got
    Charging.burnFuelKWh(generator, got)
    return got
end

-- 电池在上次更新之后被直接扣掉的电（车灯），用桩那段时间剩下的补上
function Charging.refill(vehicle)
    local soc, cap = NEVLib.Battery.getSoc(vehicle), NEVLib.Battery.capacityKWh(vehicle)
    if cap <= 0 then return end
    local got = Charging.takeSpare(vehicle, (1 - soc) * cap)
    if got > 0 then NEVLib.Battery.setSoc(vehicle, soc + got / cap) end
end

-- Charging load on `generator` right now, for its info window: the number of
-- vehicles charging on it (home charger or DC fast charger it powers)
-- and their fuel use in litres per hour (charging power x litres per kWh; 已充满的车只算它正在用的电). The
-- vanilla window lists only map objects (IsoGenerator.setSurroundingElectricity),
-- so the chargers powering our cars are found here. From the cell's vehicles by where each charge's source is:
-- every level the generator reaches (it pays for a charger a floor above or below it), each car once. The window
-- asks every frame (ISGeneratorInfoWindow.update -> getRichText), so the payers are read as a running charge reads
-- them (periodic): a refusal remembered is not scanned again each frame.
function Charging.generatorLoad(generator)
    local gsq = generator and generator:getSquare()
    if not gsq then return 0, 0 end
    local set = getCell():getVehicles()
    if not set then return 0, 0 end
    local range, vertical = Charging.generatorRange()
    local gx, gy, gz = gsq:getX(), gsq:getY(), gsq:getZ()
    local n, lph = 0, 0
    local it = set:iterator()
    while it:hasNext() do
        local v = it:next()
        local charge = v and Registry.isNEV(v) and State.get(v).charge
        if charge and type(charge.x) == "number" and type(charge.y) == "number"
                and math.abs((charge.z or 0) - gz) <= vertical and Util.dist(gx, gy, charge.x, charge.y) <= range
                and Charging.generatorFor(Charging.sourceSquare(charge), true) == generator then
            n = n + 1
            local kw = Charging.rateKW(Registry.get(v), charge.kind, NEVLib.Battery.capacityKWh(v),
                Registry.installedBatteryKWh(v))
            if Charging.isHeld(v) then kw = math.min(kw, NEVLib.Parts.drawKW(v) + NEVLib.Parts.lightsKW(v)) end
            lph = lph + kw * Charging.fuelPerKWh()
        end
    end
    return n, lph
end

return Charging

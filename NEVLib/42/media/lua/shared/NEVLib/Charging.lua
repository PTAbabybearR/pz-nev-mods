-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: charging (DESIGN 6). Fast charging at a powered DC fast charger
-- (#316: placed by the library next to the vanilla gas stations, NEVLib/
-- FastChargers; gas pumps only refuel from 1.7.0), slow charging at a placed
-- home charger. Charging runs in the background: the
-- battery part update adds the energy, so the player may walk away.
--
-- Charging stops when the battery is full, the source loses power or is
-- gone, or the charging port is out of the source's reach - the same rule as
-- the start (portReaches; user 11-17, dc-fast-charger-design.md 16.5). Every
-- stop goes through Charging.stop (the one way out, #402 hangs the gun's
-- return on the state it clears). After the area was unloaded, the elapsed time is
-- charged if the source is powered at the moment the vehicle loads again
-- (DESIGN 6.1: no back-dating of an outage).
require "NEVLib/Util"
require "NEVLib/Config"
require "NEVLib/Registry"
require "NEVLib/State"

local Util, Config, Registry, State = NEVLib.Util, NEVLib.Config, NEVLib.Registry, NEVLib.State
local Charging = {}
NEVLib.Charging = Charging

Charging.CHARGER_MOVEABLE_ITEM = "NEVLib.HomeCharger2"     -- v1.10: placed as a Moveable tile object
Charging.CHARGER_TILESET = "nev_charger_01_"            -- its sprites (art/items/gen_tiles.py)
-- #402: tiles 0-7 are the standby looks (0-3 standing, 4-7 on a wall); this plus the standby tile is its "charging"
-- look, which a client shows while a car charges from it (ChargeLook; charge-gun-design.md 7.1)
Charging.CHARGER_CHARGING_OFFSET = 8
-- #316 DC fast charger (dc-fast-charger-design.md 7): fixed at the gas stations, never moved, built or smashed;
-- four facings S / E / N / W = ids 0-3 (art/items/gen_tiles.py)
Charging.FAST_CHARGER_TILESET = "nev_dcfast_01_"
-- the burned-out charger's first tile (17.6): 12-15 = S / E / N / W; 0-11 are the working one's three looks
Charging.BURNT_TILE = 12
-- design 21.3: 16-27 = 0-11 drawn half a square further west (st30's back-to-back pairs on the stall centre line; the
-- picture moves 27 px of the 32, art/items/gen_tiles.py HALF_SHIFT). A working charger like 0-11, three looks too
Charging.HALF_TILE = 16
-- What a fast charger's spriteName field holds (design 13.6 (3), as V2L_SHELL): this plus the facing's tile id 0-3.
-- No tile has these names, so every save keeps the field as text, a save without the mod too, and the load
-- callback (NEVLib/FastChargers onLoadShell) puts the tile back once the mod is back. No "." and no "fence".
Charging.FAST_CHARGER_SHELL = "nev_dcfast_shell_"
Charging.V2L_SPRITE = "nev_v2l_01_0"   -- the invisible generator of a car's vehicle-to-load (#180, NEVLib/V2L)
Charging.V2L_ITEM = "NEVLib.V2LGenerator"   -- its item (nev_items.txt)
-- The name written to its spriteName field (3.10.1 (7)): no tile has it, so a save keeps it as text, a save without
-- the mod too, and the load callback finds the generator once the mod is back (NEVLib/V2L start). No "." (a name
-- with one is read as a texture file), no "fence" / "fencing" (IsoGridSquare reads those).
Charging.V2L_SHELL = "nev_v2l_shell"
Charging.START_RANGE = 6         -- tiles between car centre and source (models without a port area)
-- Squares between the charging port and a charger: its reach, to start and to keep charging. 4 for the DC fast
-- charger and the home charger since 11-17 (user: "快充慢充能不能都改成4格。慢充没必要比快充短，游戏体验不好。"; home
-- chargers were 2 like vanilla refuelling, fast chargers 4 from #316 Q1). Still a square box, like vanilla refuelling
-- (user 10-07). dc-fast-charger-design.md 16.
Charging.PORT_RANGE = 4
Charging.FAST_PORT_RANGE = Charging.PORT_RANGE   -- one range (11-17); the name stays for its callers
-- A power station placed on the ground keeps 2 (user 11-17: "充电宝现在的设计我认为没有任何问题，不需要修改",
-- "保持 2 格"; dc-fast-charger-design.md 16.6). Its give-to-car action checks it, not Charging.check.
Charging.STATION_PORT_RANGE = 2
-- Vanilla's default GeneratorFuelConsumption (SandboxOptions): the fuel per
-- kWh scales with the server's value relative to it (DESIGN 6.3).
Charging.VANILLA_GEN_CONSUMPTION = 0.1

---------------------------------------------------------------------------
-- Pure
---------------------------------------------------------------------------

-- Charging time (DESIGN 6.2, "megawatt flash charging"): a 0 -> 100 % fast
-- charge takes a vanilla full refuel (49 L at 0.277 game min/L, M0 V11) times
-- FAST_REFUELS, scaled by battery size against a 75 kWh pack, divided by the
-- sandbox fast charge speed (revision 66; before: the "fast charge time").
-- Home charger (I-235, user 2026-10-12): one charger power for every car,
-- set so the BEV reference (Li MEGA, 102.7 kWh) fills in SLOW_REFERENCE_HOURS
-- divided by the sandbox home charger speed (revision 66; 7 h: one vanilla sleep on an ordinary bed when gone to bed within an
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

-- `kwh`: the nominal capacity of the battery fitted (DESIGN 6.2 revision 17: the time follows the battery);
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
-- power, or a generator when exterior generators are allowed. #180 (v2l-design.md 3.7): a car's vehicle-to-load does
-- not count - haveElectricity() cannot tell whose power it is, so a generator must be found, and findGenerator skips
-- the vehicle-to-load ones (two cars powering each other's chargers would make energy from nothing).
function Charging.squarePowered(sq)
    if not sq then return false end
    if sq:hasGridPower() then return true end
    return Config.vanilla("AllowExteriorGenerator", true) and sq:haveElectricity() and Charging.findGenerator(sq) ~= nil
end

-- Powered only by a car's vehicle-to-load: the refusal names that instead of "no electricity here".
-- haveElectricity() with no generator found is not always that: vanilla keeps a square powered while the
-- generator's own square is not loaded (IsoChunk.checkForMissingGenerators skips it, review 18.2 must-fix 1),
-- so a vehicle-to-load one must be found too.
function Charging.onlyV2L(sq)
    return sq ~= nil and not sq:hasGridPower() and sq:haveElectricity() and Charging.findGenerator(sq) == nil
        and Charging.findV2LGenerator(sq) ~= nil
end

-- Why a square that is not powered for charging is not (nil when it simply has no electricity):
-- "v2lPower" = only a car's vehicle-to-load; "powerUnseen" = it has electricity but nothing paying for it is
-- found (the generator's square is not loaded). Charging stays refused there (coordinator 11-04: no free charge).
function Charging.unpaidPowerReason(sq)
    if sq == nil or sq:hasGridPower() or not sq:haveElectricity() then return nil end
    if Charging.findGenerator(sq) ~= nil then return nil end
    return Charging.findV2LGenerator(sq) ~= nil and "v2lPower" or "powerUnseen"
end

-- The invisible generator of a car's vehicle-to-load (NEVLib/V2L). By its tile, else (v2l-design 3.10.1 (7)) by what a save made without the mod keeps: that save
-- stores the sprite by number and, the tile pack missing, writes back IsoSprite.DEFAULT_SPRITE_ID (IsoObject.load:1400,
-- save:1416), so the tile is gone for good; kept is the modData vanilla set from the item
-- (IsoGenerator.setInfoFromItem:137 generatorFullType; a vanilla generator has its own item there, Base.Generator...).
-- The object's spriteName field (V2L.start sets it, saved as text) is what gets the load callback to it.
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
-- getPipedFuelAmount:2382, DESIGN 13.5-20). Since #316 (F5) a pump is no
-- charging source any more; kept for the server self-test's negative control.
local function isPump(obj)
    local sprite = obj:getSprite()
    return sprite ~= nil and sprite:getProperties():has(IsoPropertyType.FUEL_AMOUNT)
end

-- A home charger on the square: the Moveable tile object (v1.10, by sprite
-- name - the Moveable flow keeps no item type on the object). The old placed
-- world item NEVLib.HomeCharger was never released and is gone (REVIEW
-- 3.3-13), and with it the scan of the square's world items.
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

-- #316: the tile id of a fast charger's sprite (nev_dcfast_01_<id>), nil for anything else.
local function fastTileId(obj)
    local sprite = obj:getSprite()
    local name = sprite and sprite:getName()
    if name == nil or string.sub(name, 1, #Charging.FAST_CHARGER_TILESET) ~= Charging.FAST_CHARGER_TILESET then return nil end
    return tonumber(string.sub(name, #Charging.FAST_CHARGER_TILESET + 1))
end

-- A burned-out fast charger (dc-fast-charger-design.md 17.6, st16 only): tiles BURNT_TILE .. BURNT_TILE + 3.
local function isBurntChargerTile(obj)
    local id = fastTileId(obj)
    return id ~= nil and id >= Charging.BURNT_TILE and id <= Charging.BURNT_TILE + 3
end
Charging.isBurntChargerTile = isBurntChargerTile

-- #316: a DC fast charger that works, by sprite name like the home charger. The burned-out ones share the tileset
-- and are left out HERE (17.6): every charging path (the car menu, the right-click, the server's check, the look)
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

-- How far the port may be from a source of `kind`: "fast", "slow" (home charger) or "station" (a placed power
-- station, 2 since 11-17, dc-fast-charger-design.md 16.6).
function Charging.portRange(kind)
    if kind == "fast" then return Charging.FAST_PORT_RANGE end
    if kind == "station" then return Charging.STATION_PORT_RANGE end
    return Charging.PORT_RANGE
end

---------------------------------------------------------------------------
-- Charging port (user rule 2026-10-07, via session B's UI design): the
-- charger must be within PORT_RANGE squares of the vehicle's charging port
-- area centre - the same square-box rule as vanilla refuelling, where the
-- pump must be within 2 squares of the GasTank area centre (ISVehiclePartMenu.
-- getNearbyFuelPump); the range is 4 since 11-17. Models without that area fall back to START_RANGE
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

-- Square coordinates of the port area centre, or nil (format agreed with
-- session B's dashboard: two integers).
function Charging.portCenter(vehicle)
    local x, y = portPoint(vehicle)
    if not x then return nil end
    return math.floor(x), math.floor(y)
end

-- With a port: the square box of PORT_RANGE around the port centre's
-- square, exactly like vanilla refuelling (ISVehiclePartMenu.
-- getNearbyFuelPump; user decision 2026-10-07 - v1 follows vanilla, the
-- one-sided feel comes from walking to the port, see Menu.beginCharge);
-- The range is portRange(kind); `kind` may be left out: then "fast" when `sq` holds a DC fast charger, else
-- "slow" (#316 Q1). A power station MUST pass "station" (dc-fast-charger-design.md 16.6): left out, it is taken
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

-- #402 (charge-gun-design.md 15.2, user 11-17: "if the way from the charger to the charging port is blocked ... an
-- error message"): is the cable's way from the source square to the port square blocked? The squares on the straight
-- line (Bresenham) are walked; a sideways step asks a:isBlockedTo(b) (42.22 IsoGridSquare:936-938 = a wall, a
-- blocked window, a blocked door, a stair edge; an open door / window does not block), a diagonal step tries both
-- turns (x first, y first) and passes when either is clear (review 188 must 2), since isWallTo only knows sideways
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
-- away, no walk, no cable look - 15.1).
function Charging.cableBlocked(vehicle, sq)
    local px, py = Charging.portCenter(vehicle)
    if not px or not sq then return false end
    return Charging.cableBlockedBetween(sq:getX(), sq:getY(), sq:getZ(), px, py, math.floor(vehicle:getZ()))
end

function Charging.portReaches(vehicle, sq, kind)
    return reachesXY(vehicle, sq:getX(), sq:getY(), kind or (fastChargerOn(sq) and "fast" or "slow"))
end

-- The best source of `kind` in the square box of `radius` around (bx, by) for this vehicle, or nil. Best = a fast
-- charger no other car holds first (#316 after 11-17, dc-fast-charger-design.md 15.3: the first one scanned could be
-- the next stall's charger, busy or not), then the nearest to the square of (fx, fy) in squares (the reach rule's
-- distance), then by the true distance from (fx, fy) to the square's centre, then scan order. All busy: the nearest
-- busy one (the menu says "busy", not "no charger"). #402 (user 11-19): home chargers too, one car each.
-- #402 (charge-gun-design.md 15.4b): right after "busy", one whose cable way to the port is blocked
-- (Charging.cableBlocked) goes behind the clear ones, so a clear charger next to a blocked one is offered instead of
-- greying the whole kind out. All blocked: the nearest blocked one (the menu says "cable blocked").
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
-- else on a square next to one (M1 issue 10: the placed charger is drawn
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

-- The burned-out charger a right-click meant (17.6, review 191.7 ref 1): the same clicked squares and neighbours as
-- sourceAt, which no longer sees it. Asked only when sourceAt found nothing: a working charger wins.
function Charging.burntAt(squares)
    return findAt(squares, burntChargerOn)
end

-- The source object recorded in the charge state, if it still exists.
function Charging.sourceSquare(charge)
    return getCell():getGridSquare(charge.x, charge.y, charge.z)
end

-- A save from before #316 may hold a fast charge on a pump square: no fast charger there, so it stops as "noSource"
-- like any source that is gone (dc-fast-charger-design.md 8).
function Charging.findSource(charge, sq)
    if not sq then return nil end
    return finderOf(charge.kind)(sq)
end

---------------------------------------------------------------------------
-- Start / stop / per-update check
---------------------------------------------------------------------------

function Charging.isCharging(vehicle)
    return State.get(vehicle).charge ~= nil
end

-- One charger charges one car: #316 the DC fast charger (user 11-14 F7, 11-15 11:46 "一桩一车"); #402 the home
-- charger too (user 11-19: "一台充电桩（快充和慢充都一样）只能同时给一台车充电", charge-gun-design.md 15.3a).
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

-- #316 name, kept for the fast charger's look (client/NEVLib/FastChargerLook.lua) and its tests.
function Charging.fastChargerBusy(sq, vehicle)
    return Charging.sourceBusy(sq, "fast", vehicle)
end

-- Why charging could not start (nil = can start).
function Charging.cannotStart(vehicle, kind, sourceObj)
    local cfg = Registry.get(vehicle)
    if not cfg then return "notNEV" end
    if not sourceObj then return "noSource" end
    local soc, part = NEVLib.Battery.getSoc(vehicle)
    if not part then return "noBattery" end
    -- #180: no charging while the car powers the area (it would feed itself, v2l-design.md 3.7)
    if State.get(vehicle).v2l and State.get(vehicle).v2l.on then return "v2lOn" end
    if soc >= 0.999 then return "full" end
    if not Charging.portReaches(vehicle, sourceObj:getSquare()) then return "portFar" end
    if Charging.cableBlocked(vehicle, sourceObj:getSquare()) then return "cableBlocked" end   -- #402 15.2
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
    -- the parked time before this moment is not charging time (M1 issue 12)
    NEVLib.Battery.settle(vehicle, "chargeStart")
    local sq = sourceObj:getSquare()
    local st = State.get(vehicle)
    -- t0 / ms0: game hours and real milliseconds at the start, so the stop
    -- line shows both durations (measures game vs real time, M1-FIX-PLAN F8;
    -- ms is meaningless after a save / load)
    st.charge = { kind = kind, x = sq:getX(), y = sq:getY(), z = sq:getZ(),
                  sx = vehicle:getX(), sy = vehicle:getY(),
                  t0 = getGameTime():getWorldAgeHours(), ms0 = getTimestampMs() }
    vehicle:setNeedPartsUpdate(true)
    Util.log("CHARGE", { event = "start", kind = kind, soc = (NEVLib.Battery.getSoc(vehicle)),
                         fullMin = Charging.fullMinutes(Registry.get(vehicle), kind, Registry.installedBatteryKWh(vehicle)) })
    return true
end

-- Called after every stop with (vehicle, reason, charge): `charge` is the state that ended (kind, x, y, z), the
-- vehicle's own is already nil. Single player and the server only (a multiplayer client never ends a charge; its
-- state arrives with the car's modData). Once per stop. A car deleted or destroyed while charging is no stop: no
-- call, so this is no counter to pair with the starts (dc-fast-charger-design.md 16.5.4). An error in one is logged
-- and the stop stands.
local stopListeners = {}
function Charging.onStop(fn)
    stopListeners[#stopListeners + 1] = fn
end

-- The one way a charge ends (full, far, noSource, noPower, noBattery, manual; dc-fast-charger-design.md 16.5.4):
-- nothing else clears the vehicle's charge state (tools/check_static.py charge-writes).
function Charging.stop(vehicle, reason)
    local st = State.get(vehicle)
    if not st.charge then return end
    NEVLib.Battery.settle(vehicle, "chargeStop") -- no-op when called from the battery update
    if not st.charge then return end          -- the settle itself ended it (full)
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

-- Called from the battery update. Returns the charging power in kW (0 when
-- not charging or paused) and, when charging must end, a stop reason.
-- "far": the port is out of the source's reach, the start's rule (user 11-17, dc-fast-charger-design.md 16.5; it
-- replaces "moved", the car centre 3 tiles from where it started). From the charge's coordinates, so it is known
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
    if not Charging.squarePowered(sq) then return 0, "noPower" end
    return Charging.rateKW(cfg, charge.kind, capKWh, Registry.installedBatteryKWh(vehicle)), nil
end

---------------------------------------------------------------------------
-- Generator fuel (DESIGN 6.3 revision 51, #393): a generator pays for what it
-- charges by the energy, at the library's one price (Registry.FUEL_KWH_PER_L,
-- 1 L = 30.6 kWh) x the sandbox factor - home chargers, DC fast chargers on
-- generator power (#316) and power stations alike (replaces "load x time",
-- revision 14). Grid power is free. Placed items never join the generator's
-- own consumer list (13.5-18), and neither does a DC fast charger (#316: our
-- own map object, not a vanilla consumer), so we take the fuel ourselves.
---------------------------------------------------------------------------

-- The nearest running generator whose area covers `sq`: within
-- GeneratorTileRange, on the same level or up to GeneratorVerticalPowerRange
-- levels above / below (IsoGenerator.isPoweringSquare:671; REVIEW 3.2-7: only
-- the same level was searched). Where areas overlap vanilla has no single
-- "the" generator; the nearest one pays. Other levels are only searched when
-- none is on this one (each level is a 41 x 41 square scan).
-- Its fuel and on / off reach the clients by themselves: IsoGenerator.setFuel
-- and setActivated sync() on a server (:482-489, :495-522).
local function scanGenerator(sq, range, vertical, v2l)
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    v2l = v2l == true
    local function onLevel(level)
        local best, bestD = nil, 1e9
        eachSquare(x, y, level, range, function(s)
            local gen = s:getGenerator()
            -- #180: never a car's vehicle-to-load (v2l-design.md 3.7): where it overlaps a vanilla one, that one pays.
            -- v2l = true looks for the vehicle-to-load ones only (the refusal's reason, Charging.onlyV2L).
            if gen and gen:isActivated() and Charging.isV2LGenerator(gen) == v2l then
                local d = Util.dist(x, y, s:getX(), s:getY())
                if d <= range and d < bestD then best, bestD = gen, d end
            end
            return nil
        end)
        return best
    end
    local best = onLevel(z)
    if best then return best end
    for dz = 1, vertical do
        best = onLevel(z - dz) or onLevel(z + dz)
        if best then return best end
    end
    return nil
end

-- v1.1 (FINAL-REVIEW 2026-10-12 C1): the scan above runs up to 7 levels of 41 x 41 squares, and a power
-- station charging on a generator asked for it twice a frame. The generator found is remembered per
-- square and only re-checked (still running, still standing on its square, still in range); a full scan
-- again when that fails and every GEN_RESCAN_MS, so the nearest one still pays when another is started.
Charging.GEN_RESCAN_MS = 5000
local genMemo, genMemoSize = {}, 0
local function stillPowers(gen, sq, range, vertical)
    if not gen:isActivated() then return false end
    local gs = gen:getSquare()
    if not gs or gs:getGenerator() ~= gen then return false end
    if math.abs(gs:getZ() - sq:getZ()) > vertical then return false end
    return Util.dist(sq:getX(), sq:getY(), gs:getX(), gs:getY()) <= range
end

local function findGenerator(sq)
    local range = Config.vanilla("GeneratorTileRange", 20)
    local vertical = Config.vanilla("GeneratorVerticalPowerRange", 3)
    local key = sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()
    local now = getTimestampMs and getTimestampMs() or 0
    local m = genMemo[key]
    if m and now - m.at < Charging.GEN_RESCAN_MS and stillPowers(m.gen, sq, range, vertical) then return m.gen end
    local gen = scanGenerator(sq, range, vertical)
    if not m then
        if genMemoSize >= 256 then genMemo, genMemoSize = {}, 0 end   -- bounded: a few charging spots at a time
        genMemoSize = genMemoSize + 1
    end
    genMemo[key] = gen and { gen = gen, at = now } or { gen = nil, at = -math.huge }
    return gen
end
Charging.findGenerator = findGenerator

-- A running vehicle-to-load generator covering `sq` (same range as vanilla), or nil. Not remembered: only asked
-- when charging is refused (a menu being shown), never per frame.
function Charging.findV2LGenerator(sq)
    return scanGenerator(sq, Config.vanilla("GeneratorTileRange", 20), Config.vanilla("GeneratorVerticalPowerRange", 3), true)
end

-- The generator powering a source square, or nil (grid power, or none).
function Charging.generatorFor(sq)
    if not sq or sq:hasGridPower() then return nil end
    return findGenerator(sq)
end

---------------------------------------------------------------------------
-- What a kWh costs (#393, v2l-design 3.14 revision 24): charged X kWh cost X / E x GeneratorFuelFactor litres;
-- putting those X kWh out again burns X / E of the hidden generator's fuel, the same a vanilla generator burns for
-- the same appliances: one round gains nothing at the default factor. Not scaled by the vanilla
-- GeneratorFuelConsumption (the vehicle-to-load side already follows it; scaling here would bring the gain back
-- when it is set low); a consumption of 0 (free fuel) takes nothing, like vanilla.
---------------------------------------------------------------------------

Charging.FUEL_EPS = 1e-6   -- litres; below this the fuel counts as gone (float32, as v2l-design 3.10.1 (49.3))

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
-- IsoGenerator.java:217-237), so an emptied generator kept powering the area
-- for up to an hour (M1-3 issue 4). Off -> the square loses power ->
-- charging stops with noPower.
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

-- Charging load on `generator` right now, for its info window: the number of
-- vehicles charging on it (home charger or DC fast charger it powers, #316)
-- and their fuel use in litres per hour (charging power x litres per kWh). The
-- vanilla window lists only map objects (IsoGenerator.setSurroundingElectricity),
-- so the chargers powering our cars are found here (M1 issue 15). A vehicle
-- stands within START_RANGE of its source and the source within the generator range.
function Charging.generatorLoad(generator)
    local gsq = generator and generator:getSquare()
    if not gsq then return 0, 0 end
    local cell = getCell()
    local r = Config.vanilla("GeneratorTileRange", 20) + Charging.START_RANGE
    local seen, n, lph = {}, 0, 0
    for dy = -r, r, 2 do
        for dx = -r, r, 2 do
            local sq = cell:getGridSquare(gsq:getX() + dx, gsq:getY() + dy, gsq:getZ())
            local v = sq and sq:getVehicleContainer()
            if v and not seen[v] then
                seen[v] = true
                local charge = Registry.isNEV(v) and State.get(v).charge
                if charge and Charging.generatorFor(Charging.sourceSquare(charge)) == generator then
                    n = n + 1
                    lph = lph + Charging.rateKW(Registry.get(v), charge.kind, NEVLib.Battery.capacityKWh(v),
                        Registry.installedBatteryKWh(v)) * Charging.fuelPerKWh()
                end
            end
        end
    end
    return n, lph
end

return Charging

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: DC fast chargers at the vanilla gas stations and at the painted parking stalls all over the map.
-- Where they go is worked out offline from the vanilla map (NEVLib/FastChargerSites, generated);
-- in the game the server (and single player) only checks the site, places and books:
--   1. a vanilla pump square loads (MapObjects.OnLoadWithSprite, vanilla runs it on the server only) -> its station
--      goes into the queue unless the station is done;
--   2. once a second the queue is worked: the sites in pick order, each one only when its square is loaded;
--   3. a site is used when its floor is the one the table expects (else logged FASTCHG siteMismatch and skipped -
--      a mod or a game update changed the map there) and nothing at all is on it, a car, a thing of the game's, of a
--      mod's or of a player's (siteBlocked: skipped, not booked, tried again next time; a stand-in site is taken
--      meanwhile; only what lies flat does not count, and grass is cleared) and no fast charger stands on it already (then it is booked, not placed again); a station left
--   short (no stand-ins) stays queued and is worked again every RETRY_MS while its pumps are loaded;
--   4. placed with transmitAddObjectToSquare (the server sends it to the clients; a later client gets it with the
--      chunk), booked in the global ModData: a booked square is never placed again, a station with `need` chargers
--      is done (a save from before the update gets its chargers the next time a station loads). "Done" is
--      checked against the table each time: a table that asks more of a station opens it again.
-- The painted stalls (NEVLib/FastChargerTownSites, generated) are the same thing with one 8 x 8 map chunk as a "station":
-- they have no pump, so a chunk loading (LoadChunk) is what brings one up, and work() does the rest as above. What differs:
--   - the sandbox option FastChargerAmount says which of them there are: none (the default), those at public places
--     (`more`), or all. Nothing is kept of it: each time a chunk loads its chargers are put right for the option as it is;
--   - many of them, so they are placed a few a tick (TOWN_PER_TICK, TOWN_PLACE_PER_TICK), not all in one pass, and
--     logged as one line a burst (townPlaced), not one a charger;
--   - people live there: nothing is put under a roof or within NEAR_BUILT squares of something a player built, nor
--     right before their garage door or double gate;
--   - one whose floors do not match (a map mod) is not retried until its chunk loads again.
-- What the option does not ask for, and the squares older tables had and this one has not (NEVLib/FastChargerGoneSites,
-- generated), lose the charger a save still has there, once their chunk loads (takeBack); one a car charges from waits.
-- A site with `burnt = true` (st16) gets the burned-out charger: tile + Charging.BURNT_TILE, placed and
-- booked like any other, never charging (Charging.isFastChargerTile leaves it out).
require "NEVLib/Util"
require "NEVLib/Config"
require "NEVLib/State"
require "NEVLib/Charging"
require "NEVLib/FastChargerSites"
require "NEVLib/FastChargerTownSites"
require "NEVLib/FastChargerGoneSites"
require "TimedActions/ISDestroyStuffAction"   -- wrapped below at load (as V2L.lua does): loaded first, whatever the file order

local Util, Charging = NEVLib.Util, NEVLib.Charging
local FastChargers = {}
NEVLib.FastChargers = FastChargers

FastChargers.LEDGER = "NEVLib_FastChargers"
FastChargers.OBJECT_NAME = "NEVFastCharger"
-- the vanilla gas pump sprites with fuelAmount (the 8 the table was built from)
FastChargers.PUMP_SPRITES = {
    "location_shop_fossoil_01_12", "location_shop_fossoil_01_13", "location_shop_fossoil_01_14", "location_shop_fossoil_01_15",
    "location_shop_gas2go_01_12", "location_shop_gas2go_01_13", "location_shop_gas2go_01_14", "location_shop_gas2go_01_15",
}
-- face -> tile id (S, E, N, W)
FastChargers.FACE_TILE = { S = 0, E = 1, N = 2, W = 3 }
FastChargers.WORK_MS = 1000
-- A short station (a car or a player's things on a free site, the table has no stand-ins for it) stays
-- in the queue and is worked again every RETRY_MS while its pumps are loaded: if it left the queue until a pump
-- square loads again, a player who moves the car away and stays at the station would never get the charger. 10 s: a
-- retry is one pass over the station's free sites (at most 18 squares, st30: getGridSquare, isVehicleIntersecting,
-- siteBlocked; placed squares are booked and skipped), and few stations are short at a time, so the cost is nothing;
-- a moved car's charger shows up within 10 s; the logs stay once per square (siteVehicle, siteBlocked), so a car that
-- never moves costs no log lines. A station short for a floor mismatch (siteMismatch: the map changed there) is
-- retried the same way and never gets that site: it spins every RETRY_MS while its pumps are loaded, one pass over
-- its free sites each time, the mismatch logged once (kept, the cost is the same as a parked car's).
FastChargers.RETRY_MS = 10000
-- Stations not to place at (station keys). st0 is left out: a demo scene, not a map one plays on (its need is 0 in
-- the table too). Chargers a save already has there stay (not taken back).
FastChargers.EXCLUDE = { "15027,514" }

-- How many: the sandbox option "FastChargerAmount". 1 = gas stations only, 2 = and the stalls of public places, 3 = all.
FastChargers.FEW, FastChargers.MORE, FastChargers.ALL = 1, 2, 3
local function wanted(site)
    local amount = NEVLib.Config.get("FastChargerAmount")
    return amount == FastChargers.ALL or (amount == FastChargers.MORE and site.more == true)
end
FastChargers.wanted = wanted

FastChargers.TOWN_PER_TICK = 2     -- chunks worked a tick
-- Chargers placed and taken back a tick, whatever the chunks hold: one costs 2 to 3 ms, and an old save's chunk has up
-- to six to take.
FastChargers.TOWN_PLACE_PER_TICK = 2
FastChargers.TOWN_LOG_MS = 10000   -- at most one townPlaced line in this time
FastChargers.GATE_REACH = 6     -- squares kept free in front of a garage door or a double gate, as the site generator does
FastChargers.NEAR_BUILT = 2
-- A dedicated server puts a chunk's saved cars back some time after the chunk itself (ServerMap.ServerCell.Load2 hands
-- them to VehiclesDB2's thread) and Lua cannot ask whether they are back: a charger, gas station or stall, waits this
-- long after the chunks around it, or it could land on a parked car.
FastChargers.CARS_BACK_MS = 5000
-- Single player waits too, so that saved cars and things another mod puts down as the map loads are there to be seen.
FastChargers.SETTLE_MS = 1000

local function sites() return NEVLib.FastChargerSites end

local function key(x, y) return x .. "," .. y end

-- The town table's rows ({ chunk x, chunk y, then cell, facing, floor of each site }) and the gone table's ({ chunk x,
-- chunk y, cells }) as stations: chunk number -> { key, town, x, y = its first square, sites, gone = the gone table's
-- row }. Built once.
local FACES = { [0] = "S", "E", "N", "W" }
local CHUNK = 8
local townIndex, townByKey = nil, nil
local function chunkNumber(cx, cy) return cx * 10000 + cy end
local function siteKey(x, y) return x .. "," .. y .. ",0" end
local function buildTowns()
    townIndex, townByKey = {}, {}
    local function station(b)
        local n = chunkNumber(b[1], b[2])
        local st = townIndex[n]
        if not st then
            st = { key = "c" .. b[1] .. "," .. b[2], town = true, x = b[1] * CHUNK, y = b[2] * CHUNK, sites = {} }
            townIndex[n], townByKey[st.key] = st, st
        end
        return st
    end
    local t = NEVLib.FastChargerTownSites
    for _, b in ipairs(t.blocks) do
        local st = station(b)
        for i = 3, #b, 3 do
            local cell, face = b[i], b[i + 1]
            local dy = math.floor(cell / CHUNK)
            st.sites[#st.sites + 1] = { st.x + cell - dy * CHUNK, st.y + dy, 0, tier = 1,
                                        face = FACES[face % 4], covered = math.floor(face / 4) % 2 == 1 or nil,
                                        more = face >= 8 or nil, floor = t.floors[b[i + 2]] }
        end
    end
    for _, b in ipairs(NEVLib.FastChargerGoneSites.blocks) do station(b).gone = b end
end

-- f(x, y) for each square of the gone table in a town station.
function FastChargers.eachGone(st, f)
    local b = st.gone
    for i = 3, b and #b or 0 do
        local dy = math.floor(b[i] / CHUNK)
        f(st.x + b[i] - dy * CHUNK, st.y + dy)
    end
end

-- The town station of the 8 x 8 chunk square (x, y) is in, or nil. Its sites are all the table has, whatever the
-- option asks for.
function FastChargers.townAt(x, y)
    if not townIndex then buildTowns() end
    return townIndex[chunkNumber(math.floor(x / CHUNK), math.floor(y / CHUNK))]
end

-- The index itself: the same table until it is built again (FastChargerLook keeps lists made from it).
function FastChargers.towns()
    if not townIndex then buildTowns() end
    return townIndex
end

local function stationByKey(k)
    local st = sites().stations[k]
    if st then return st end
    if not townByKey then buildTowns() end
    return townByKey[k]
end
FastChargers.station = stationByKey

-- pump square "x,y" -> station key, built once from the table
local pumpIndex = nil
function FastChargers.stationOfPump(x, y)
    if not pumpIndex then
        pumpIndex = {}
        for k, st in pairs(sites().stations) do
            for _, p in ipairs(st.pumps) do pumpIndex[key(p[1], p[2])] = k end
        end
    end
    return pumpIndex[key(x, y)]
end

function FastChargers.excluded(stationKey)
    for _, k in ipairs(FastChargers.EXCLUDE) do
        if k == stationKey then return true end
    end
    return false
end

-- The ledger: stations[key] = { placed = n, done = bool }, sites["x,y,z"] = true. The painted stalls have their sites
-- booked and no station (2.2.0 and 2.2.1 kept a station for each chunk instead: bookOld). Kept on the server (and
-- in single player); clients never read it.
function FastChargers.ledger()
    local md = ModData.getOrCreate(FastChargers.LEDGER)
    md.stations = md.stations or {}
    md.sites = md.sites or {}
    return md
end

-- the tile id of a site: the facing's, + Charging.BURNT_TILE for a burned-out charger, + Charging.HALF_TILE for one
-- drawn half a square west (st30; never burnt)
local function tileId(face, burnt, half)
    return (FastChargers.FACE_TILE[face] or 0) + (burnt and Charging.BURNT_TILE or 0) + (half and Charging.HALF_TILE or 0)
end

function FastChargers.spriteFor(face, burnt, half)
    return Charging.FAST_CHARGER_TILESET .. tileId(face, burnt, half)
end

-- The square's floor sprite name (sq:getFloor()), what the table's `floor` was made from.
local function floorName(sq)
    local f = sq:getFloor()
    local sprite = f and f:getSprite()
    return sprite and sprite:getName() or nil
end
FastChargers.floorName = floorName

-- IsoGridSquare.isVehicleIntersecting: any vehicle of the chunks around whose body covers the square
local function vehicleOn(sq)
    return sq:isVehicleIntersecting()
end

-- What lies flat on the ground (painted lines, kerbs, cracks, stains, the strip a wheel stops at) or hangs overhead (a
-- roof's edge) takes no room; the site generator goes by the same list. A rug lies flat too, but can be picked up.
FastChargers.FLAT_PROPS = { "FloorOverlay", "attachedFloor", "solidfloor", "FasciaEdge" }

-- Some of these names are IsoFlagType flags, which are not found by their name.
local function hasProp(props, p)
    return props:has(IsoFlagType and IsoFlagType[p] or p) == true
end

local function liesFlat(obj)
    local sprite = obj.getSprite and obj:getSprite()
    local props = sprite and sprite:getProperties()
    if not props or hasProp(props, "IsMoveAble") then return false end
    for _, p in ipairs(FastChargers.FLAT_PROPS) do
        if hasProp(props, p) then return true end
    end
    return false
end

-- Ground cover: grass and weeds on a site do not keep the charger off it - place() clears them
-- first. Name prefixes: e_newgrass carries BlocksPlacement in game, so the property alone would push first-choice
-- sites to stand-ins. Erosion plants: the erosion system grows wild flowers (d_plants_1)
-- and ferns (d_generic_1) on a save's grass, both BlocksPlacement, so they would keep chargers off sites. Those two
-- prefixes
-- (GROUND_COVER_REMOVABLE) count only with the canBeRemoved flag - what vanilla's "remove grass" takes (ISRemoveGrass):
-- d_generic_1 also has twigs, stones, logs and small stumps (no canBeRemoved; they do not block either) that must
-- stay. The flag alone is no rule: d_streetcracks, f_wallvines and vegetation_farm_01 have it too. The first three
-- prefixes go by name only: vegetation_groundcover has no canBeRemoved at all and _16-_23 are IsMoveAble, so the flag
-- there would block four sites of the table (st24, st33). Full-grown grass and the low hedge a shovel can move are the
-- same tiles (NatureGeneric.init: e_newgrass_1_0-5 and so on), so a hedge goes as grass too.
FastChargers.GROUND_COVER = { "e_newgrass", "blends_grassoverlays", "vegetation_groundcover" }
FastChargers.GROUND_COVER_REMOVABLE = { "d_plants_1", "d_generic_1" }

local function hasPrefix(name, list)
    for _, p in ipairs(list) do
        if string.sub(name, 1, #p) == p then return true end
    end
    return false
end

local function groundCover(obj)
    local sprite = obj.getSprite and obj:getSprite()
    local name = sprite and sprite:getName()
    if not name then return false end
    if hasPrefix(name, FastChargers.GROUND_COVER) then return true end
    if hasPrefix(name, FastChargers.GROUND_COVER_REMOVABLE) then
        local props = sprite:getProperties()
        return props ~= nil and hasProp(props, "canBeRemoved")
    end
    return false
end
FastChargers.groundCover = groundCover

local function tileName(obj)
    local sprite = obj.getSprite and obj:getSprite()
    return sprite and sprite:getName() or nil
end

-- Why a site cannot take a charger now (nil = it can): anything on it, whoever put it there and whether or not it can
-- be moved - the charger comes once the square is free. The floor, what lies flat, ground cover and the tile the site's
-- own row names (`clear`: st27's concrete blocks) do not count.
local function siteBlocked(sq, clear)
    if sq:getWorldObjects():size() > 0 then return "items" end
    if sq:getMovingObjects():size() > 0 then return "moving" end
    if sq:getStaticMovingObjects():size() > 0 then return "corpse" end
    local floor = sq:getFloor()
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        local name = tileName(obj)
        if obj ~= floor and not groundCover(obj) and not liesFlat(obj) and not (clear and name == clear) then
            return "thing " .. tostring(name)
        end
    end
    return nil
end
FastChargers.siteBlocked = siteBlocked

-- st39: a site right in front of a vanilla bin waits until the bin is moved away (`after` = where it stands, its tile).
local function waitsFor(after)
    local sq = getCell():getGridSquare(after[1], after[2], 0)
    local objs = sq and sq:getObjects()
    if not objs then return "not loaded" end
    for i = 0, objs:size() - 1 do
        if tileName(objs:get(i)) == after[3] then return "next to " .. after[3] end
    end
    return nil
end

-- the spriteName field's name for a site (Charging.FAST_CHARGER_SHELL); SHELLS: all twelve, the
-- four facings of the working charger (0-3), of the burned-out one and of the half-square one
function FastChargers.shellFor(face, burnt, half)
    return Charging.FAST_CHARGER_SHELL .. tileId(face, burnt, half)
end
FastChargers.SHELLS = {}
for i = 0, 3 do
    FastChargers.SHELLS[#FastChargers.SHELLS + 1] = Charging.FAST_CHARGER_SHELL .. i
end
for i = 0, 3 do
    FastChargers.SHELLS[#FastChargers.SHELLS + 1] = Charging.FAST_CHARGER_SHELL .. (Charging.BURNT_TILE + i)
end
for i = 0, 3 do
    FastChargers.SHELLS[#FastChargers.SHELLS + 1] = Charging.FAST_CHARGER_SHELL .. (Charging.HALF_TILE + i)
end

-- IsoObject(square, tile, name) (42.22 IsoObject:339) writes the tile's name into the spriteName field too, and
-- IsoObject.save (:1462-1487) stores that field as the tile's number while the mod is loaded: a load without the mod
-- finds neither the sprite's number nor the field's, the charger becomes a nameless object, and once the mod is back
-- nothing knows it any more: the charger is lost for good while its station stays booked done. So the field gets
-- the shell name of the facing: setSprite(String) (:2004) writes the field (and a texture-only sprite), setSprite
-- (IsoSprite) puts the tile back and leaves the field.
-- The ground cover goes before the charger comes (backwards: removing shifts the list). transmitRemoveItemFromSquare
-- is the server's path and plain removal in single player (42.22 IsoGridSquare :5077-5097), as for the charger's add.
local function clearGroundCover(sq, quiet, clear)
    local floor = sq:getFloor()
    local objs = sq:getObjects()
    for i = objs:size() - 1, 0, -1 do
        local obj = objs:get(i)
        local name = tileName(obj)
        if obj ~= floor and (groundCover(obj) or (clear and name == clear)) then
            sq:transmitRemoveItemFromSquare(obj)
            if not quiet then
                Util.log("FASTCHG", { event = "groundCleared", x = sq:getX(), y = sq:getY(), z = sq:getZ(), tile = name })
            end
        end
    end
end

local function placeTile(sq, id)
    local obj = IsoObject.new(sq, Charging.FAST_CHARGER_TILESET .. id, FastChargers.OBJECT_NAME)
    local tile = obj:getSprite()
    obj:setSprite(Charging.FAST_CHARGER_SHELL .. id)
    obj:setSprite(tile)
    sq:transmitAddObjectToSquare(obj, -1)
end

local function place(sq, s, quiet)
    clearGroundCover(sq, quiet, s.clear)
    placeTile(sq, tileId(s.face, s.burnt, s.half))
end

-- The load callback for the shell names (Server.lua; registered on every side, a multiplayer client too: a client
-- may get the chunk as saved without the mod): MapObjects.loadGridSquare (:176 in 42.21 and 42.22) keys an
-- object by its sprite's name and, when that has none, by the spriteName field - so this runs for a charger whose
-- tile was lost by a save without the mod. A charger saved with the mod loads by its tile's number and is keyed by
-- the tile's name, which nothing is registered for. The tile is the shell name's number (12-15 for the
-- burned-out charger, or 16-19 for the half-square one); getSpriteName() gives the field first (42.22 :2269).
local function shellTile(name)
    local id = name and tonumber(string.match(name, "^" .. Charging.FAST_CHARGER_SHELL .. "(%d+)$"))
    if id and ((id >= 0 and id <= 3) or (id >= Charging.BURNT_TILE and id <= Charging.BURNT_TILE + 3)
        or (id >= Charging.HALF_TILE and id <= Charging.HALF_TILE + 3)) then return id end
    return nil
end

function FastChargers.onLoadShell(obj)
    local name = obj and obj:getSpriteName()
    local id = shellTile(name)
    if not id then return end
    local tile = getSprite(Charging.FAST_CHARGER_TILESET .. id)
    if not tile then return end
    obj:setSprite(tile)
    local sq = obj:getSquare()
    -- the square's properties were worked out before this callback, while the object had no tile (IsoChunk :2294
    -- RecalcProperties, :2564 RecalcAllWithNeighbours, then :3490 loadGridSquare): without this the
    -- charger shows but blocks nobody until the square is worked out again. setSprite(IsoSprite) does not mark the
    -- square dirty (42.22 IsoObject :1995) and RecalcAllWithNeighbours only redoes a dirty square's properties
    -- (IsoGridSquare :4333 RecalcPropertiesIfNeeded), so both, as vanilla does after changing a square's objects
    if sq then
        sq:RecalcProperties()
        sq:RecalcAllWithNeighbours(true)
    end
    Util.log("FASTCHG", { event = "restored", x = sq and sq:getX(), y = sq and sq:getY(), z = sq and sq:getZ(), tile = id })
end

-- A station is done when it was booked done AND has what the table asks now: a later table with a bigger `need` opens
-- it again. A smaller one changes nothing.
local function stationDone(rec, st)
    return rec ~= nil and rec.done == true and (rec.placed or 0) >= st.need
end

-- A garage door or a double gate straight ahead within GATE_REACH squares (one square to the side counts): a car comes out
-- of it in a line. The table keeps clear of the map's own; this is for those built since.
local function gateOn(cell, x, y, z)
    local q = cell:getGridSquare(x, y, z)
    local objs = q and q:getObjects()
    for k = 0, (objs and objs:size() or 0) - 1 do
        local obj = objs:get(k)
        local sprite = obj.getSprite and obj:getSprite()
        local props = sprite and sprite:getProperties()
        if props and (hasProp(props, "GarageDoor") or hasProp(props, "DoubleDoor")) then return true end
    end
    return false
end

local function beforeGate(cell, x, y, z)
    for a = -FastChargers.GATE_REACH, FastChargers.GATE_REACH do
        for b = -1, 1 do
            if gateOn(cell, x + a, y + b, z) or gateOn(cell, x + b, y + a, z) then return true end
        end
    end
    return false
end

-- Something a player built (IsoThumpable: walls, floors with walls, furniture of theirs) within NEAR_BUILT squares, or a
-- roof over the site: someone's home, a charger there could shut a door or a garage. Vanilla's map has neither at the
-- table's sites (its walls and doors are other classes); covered = the map itself has a deck or a carport over the site.
local function nearHome(sq, covered)
    if not covered and not sq:isOutside() then return "roof" end
    local cell, r = getCell(), FastChargers.NEAR_BUILT
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    for i = -r, r do
        for j = -r, r do
            local q = cell:getGridSquare(x + i, y + j, z)
            local objs = q and q:getObjects()
            for k = 0, (objs and objs:size() or 0) - 1 do
                if instanceof(objs:get(k), "IsoThumpable") then return "built near" end
            end
        end
    end
    return beforeGate(cell, x, y, z) and "before a gate" or nil
end

-- When each chunk loaded, kept only while its cars may still be on the way (two tables, the older one dropped
-- every CARS_BACK_MS).
local loadedAt, loadedBefore, loadedTurn = {}, {}, -math.huge
local function noteLoaded(sq)
    local now = getTimestampMs()
    if now - loadedTurn >= FastChargers.CARS_BACK_MS then
        loadedAt, loadedBefore, loadedTurn = {}, loadedAt, now
    end
    loadedAt[chunkNumber(math.floor(sq:getX() / CHUNK), math.floor(sq:getY() / CHUNK))] = now
end

-- When the cars of every chunk a car over (x, y) can belong to are back; nil = they are. By the site, not the station:
-- a gas station's lot may lie in two of the server's cells, loaded at different times.
local function carsBackAt(x, y)
    local cx, cy, last = math.floor(x / CHUNK), math.floor(y / CHUNK), nil
    for i = -1, 1 do
        for j = -1, 1 do
            local n = chunkNumber(cx + i, cy + j)
            local at = loadedAt[n] or loadedBefore[n]
            if at and (not last or at > last) then last = at end
        end
    end
    local back = last and last + (isServer() and FastChargers.CARS_BACK_MS or FastChargers.SETTLE_MS)
    return back and back > getTimestampMs() and back or nil
end

-- A town site is judged by what is around it (a wall of the player's next door), so only with the chunks around loaded.
-- Not asked of a gas station: its far sites lie 40 squares from the pumps, and one that waits holds up the whole row.
local function aroundReady(x, y)
    local cell = getCell()
    for i = -1, 1 do
        for j = -1, 1 do
            if not cell:getChunkForGridSquare(x + i * CHUNK, y + j * CHUNK, 0) then return false end
        end
    end
    return carsBackAt(x, y) == nil
end

---------------------------------------------------------------------------
-- Chargers to take back. Ours are told by the tile and the name place() gives them: one that a player painted with the
-- debug brush has no name and stays.
---------------------------------------------------------------------------
local function ownCharger(sq)
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        if Charging.isFastChargerTile(obj) and obj:getName() == FastChargers.OBJECT_NAME then return obj end
    end
    return nil
end

local takenBack = {}       -- site key -> the facing (tile id) of the charger taken back there in this session

-- What stands in the chunk and is not asked for: { { sq, obj, sk }, ... }
local function unwanted(st)
    local cell, out = getCell(), {}
    local function look(x, y)
        local sq = cell:getGridSquare(x, y, 0)
        local obj = sq and ownCharger(sq)
        if obj then out[#out + 1] = { sq = sq, obj = obj, sk = siteKey(x, y) } end
    end
    for _, s in ipairs(st.sites) do
        if not wanted(s) then look(s[1], s[2]) end
    end
    FastChargers.eachGone(st, look)
    return out
end

-- Is there anything to do in the chunk? Asked before waiting for the chunks around it.
local function townLeft(st)
    local led = FastChargers.ledger()
    if led.stations[st.key] then return true end
    for _, s in ipairs(st.sites) do
        if wanted(s) and not led.sites[siteKey(s[1], s[2])] then return true end
    end
    return #unwanted(st) > 0
end

-- A save of 2.2.0 or 2.2.1 has one station a chunk, "done" with its sites not named. Fewer standing than it placed: some
-- were removed, and those do not come back: the empty sites are booked, also one that is new in this table, as it is the
-- old one a square further. Otherwise a site that is empty is new.
local function bookOld(st)
    local led = FastChargers.ledger()
    local rec = led.stations[st.key]
    if not rec then return end
    local cell, standing, empty = getCell(), 0, {}
    local function stands(x, y)
        local sq = cell:getGridSquare(x, y, 0)
        return sq ~= nil and ownCharger(sq) ~= nil
    end
    for _, s in ipairs(st.sites) do
        if stands(s[1], s[2]) then standing = standing + 1 else empty[#empty + 1] = siteKey(s[1], s[2]) end
    end
    FastChargers.eachGone(st, function(x, y)
        if stands(x, y) then standing = standing + 1 end
        led.sites[siteKey(x, y)] = nil
    end)
    if rec.done and standing < (rec.placed or 0) then
        for _, sk in ipairs(empty) do led.sites[sk] = true end
    end
    led.stations[st.key] = nil
end

-- Takes them back, `most` at a time. Returns how many, and "more" (go on next tick) or "busy" (a car charges from one: it
-- keeps it until the gun is out). A charger that was gone already stays booked, so it does not come back with the option.
local function takeBack(st, most)
    local led, n, left = FastChargers.ledger(), 0, nil
    for _, c in ipairs(unwanted(st)) do
        if most and n >= most then return n, "more" end
        if Charging.fastChargerBusy(c.sq, nil) then
            left = "busy"
        else
            -- the facing alone: in single player it may show another look (FastChargerLook)
            local id = tonumber(string.sub(c.obj:getSprite():getName(), #Charging.FAST_CHARGER_TILESET + 1))
            takenBack[c.sk] = id % 4   -- kahlua-mod-ok: a tile number, never negative
            c.sq:transmitRemoveItemFromSquare(c.obj)
            led.sites[c.sk] = nil
            n = n + 1
        end
    end
    return n, left
end

-- Logged once per square, not on every retry
local function logBlocked(rec, stationKey, s, sk, what)
    rec.blockedLogged = rec.blockedLogged or {}
    if rec.blockedLogged[sk] then return end
    rec.blockedLogged[sk] = true
    Util.log("FASTCHG", { event = "siteBlocked", station = stationKey, x = s[1], y = s[2], z = s[3], what = what })
end

-- Works one station. Returns "done" (nothing more to do), "wait" (a site square in pick order is not loaded yet, or its cars are not back) or
-- "short" (every site seen, fewer than `need` placed: cars or a player's things on the free ones; tried again every
-- RETRY_MS while queued, and when the station loads). "changed": a town station short only for floors that do not match,
-- which do not come back while one waits. "more": go on next tick (`most` chargers are placed or taken and there is
-- another).
-- The second result is how many were placed, the third how many were taken back.
local townLogged = {}      -- town station key -> what was logged of it in this session
local function workStation(stationKey, most)
    local st = stationByKey(stationKey)
    if not st or FastChargers.excluded(stationKey) then return "done", 0, 0 end
    local led = FastChargers.ledger()
    local rec, sites, need = led.stations[stationKey], st.sites, st.need
    local taken, busy = 0, nil
    if st.town then
        if not townLeft(st) then return "done", 0, 0 end
        if not aroundReady(st.x, st.y) then return "wait", 0, 0 end
        bookOld(st)
        taken, busy = takeBack(st, most)
        if busy == "more" then return "more", 0, taken end
        if most then most = most - taken end
        townLogged[stationKey] = townLogged[stationKey] or {}
        rec, sites = townLogged[stationKey], {}
        rec.placed = 0
        for _, s in ipairs(st.sites) do
            if wanted(s) then
                sites[#sites + 1] = s
                if led.sites[siteKey(s[1], s[2])] then rec.placed = rec.placed + 1 end
            end
        end
        need = #sites
    else
        if not rec then
            rec = { placed = 0, done = false }
            led.stations[stationKey] = rec
        end
        if stationDone(rec, st) then return "done", 0, 0 end
        if rec.done then
            -- booked done under an older table: open it again, once (done stays false until it has `need`)
            rec.done = false
            Util.log("FASTCHG", { event = "reopened", station = stationKey, placed = rec.placed, need = need })
        end
    end
    local cell = getCell()
    -- a floor mismatch is logged once per station (the first pass that sees it); booked before any return, a "wait"
    -- included, or a station waiting on an unloaded square would log it every tick
    local mismatch, waiting, count = false, false, 0
    for _, s in ipairs(sites) do
        if rec.placed >= need then break end
        local sk = s[1] .. "," .. s[2] .. "," .. s[3]
        if not led.sites[sk] then
            local sq = cell:getGridSquare(s[1], s[2], s[3])
            if not sq then   -- keep the pick order: a nearer site first, once it is loaded
                if mismatch then rec.mismatchLogged = true end
                return "wait", count, taken
            end
            -- the ledger was lost (second guard): book what stands there - the kind the site asks for
            local standing = s.burnt and Charging.burntChargerOn(sq) or (not s.burnt and Charging.fastChargerOn(sq))
            if standing then
                led.sites[sk] = true
                rec.placed = rec.placed + 1
            elseif floorName(sq) ~= s.floor then
                if not rec.mismatchLogged then
                    Util.log("FASTCHG", { event = "siteMismatch", station = stationKey, x = s[1], y = s[2], z = s[3],
                                          want = s.floor, got = tostring(floorName(sq)) })
                end
                mismatch = true
            elseif carsBackAt(s[1], s[2]) then
                if mismatch then rec.mismatchLogged = true end
                return "wait", count, taken
            elseif vehicleOn(sq) then
                waiting = true
                -- not placed, not booked: tried again on the next retry. Logged once per square (the first time and
                -- when it is placed, not on every retry)
                rec.vehicleLogged = rec.vehicleLogged or {}
                if not rec.vehicleLogged[sk] then
                    rec.vehicleLogged[sk] = true
                    Util.log("FASTCHG", { event = "siteVehicle", station = stationKey, x = s[1], y = s[2], z = s[3],
                                          state = "car" })
                end
            else
                local what = siteBlocked(sq, s.clear) or (st.town and nearHome(sq, s.covered)) or (s.after and waitsFor(s.after))
                if what then
                    waiting = true
                    -- not placed, not booked: the next site in pick order is tried; this one again next time
                    logBlocked(rec, stationKey, s, sk, what)
                elseif most and count >= most then
                    if mismatch then rec.mismatchLogged = true end
                    return "more", count, taken
                else
                    place(sq, s, st.town ~= nil)
                    led.sites[sk] = true
                    rec.placed = rec.placed + 1
                    count = count + 1
                    if not st.town then
                        Util.log("FASTCHG", { event = "placed", station = stationKey, x = s[1], y = s[2], z = s[3],
                                              tier = s.tier, face = s.face, burnt = s.burnt or nil, half = s.half or nil })
                    end
                    if rec.vehicleLogged and rec.vehicleLogged[sk] then
                        rec.vehicleLogged[sk] = nil
                        Util.log("FASTCHG", { event = "siteVehicle", station = stationKey, x = s[1], y = s[2], z = s[3],
                                              state = "placed" })
                    end
                end
            end
        end
    end
    if mismatch then rec.mismatchLogged = true end
    if rec.placed >= need then
        if not st.town then
            rec.done = true
            Util.log("FASTCHG", { event = "stationDone", station = stationKey, placed = rec.placed })
        end
        return busy and "short" or "done", count, taken
    end
    if st.town and not waiting and not busy then return "changed", count, taken end
    return "short", count, taken
end

-- The painted stalls' chargers placed and taken back since the last townPlaced line; seen = their chunks
local function newTally(at) return { chargers = 0, taken = 0, chunks = 0, seen = {}, at = at } end
local tally = newTally(-math.huge)

function FastChargers.work(stationKey, most)
    local r, count, taken = workStation(stationKey, most)
    if count + taken > 0 and stationByKey(stationKey).town then
        tally.chargers, tally.taken, tally.last = tally.chargers + count, tally.taken + taken, stationKey
        if not tally.seen[stationKey] then
            tally.seen[stationKey] = true
            tally.chunks = tally.chunks + 1
        end
    end
    return r, count + taken
end

-- One line for it all, once there is nothing left to do for now. Written on the game's own thread, a line for each
-- charger held a frame up for 100 ms on a slow disk.
local function logTown(now)
    if now - tally.at < FastChargers.TOWN_LOG_MS then return end
    Util.log("FASTCHG", { event = "townPlaced", chargers = tally.chargers, taken = tally.taken, chunks = tally.chunks, last = tally.last })
    tally = newTally(now)
end

-- The queue: station key -> true (work it on the next tick) or the time of its next retry (a short station).
local queue, queued = {}, 0
local lastWork = -math.huge

function FastChargers.onLoadPump(obj)
    local sq = obj and obj:getSquare()
    if not sq then return end
    local k = FastChargers.stationOfPump(sq:getX(), sq:getY())
    if not k or queue[k] or FastChargers.excluded(k) then return end
    if stationDone(FastChargers.ledger().stations[k], sites().stations[k]) then return end
    queue[k] = true
    queued = queued + 1
end

-- Town stations to work, in order, TOWN_PER_TICK a tick. One that has to wait goes to the queue above with a time and
-- comes back here when it is due, so retries keep to the same limit. The end is counted: in Kahlua # of a table
-- whose front was cleared is not the last index.
local pending, pendingFirst, pendingLast, isPending = {}, 1, 0, {}
local function addPending(k)
    pendingLast = pendingLast + 1
    pending[pendingLast] = k
    isPending[k] = true
end

-- A dedicated server may put a saved car back later than CARS_BACK_MS after its chunk: a charger it was charging from may
-- have been taken back by then. The car is still on its way into the world here, before its first charge check, so the charger is
-- put up again and goes once the gun is out.
function FastChargers.onCarBack(vehicle)
    if isClient() then return end
    local state = vehicle:getModData()[NEVLib.State.KEY]   -- as it is: State.get would make one for a car that has none
    local charge = type(state) == "table" and state.charge
    if type(charge) ~= "table" or charge.kind ~= "fast" then return end
    local sk = siteKey(charge.x, charge.y)
    local id = charge.z == 0 and takenBack[sk]
    local sq = id and getCell():getGridSquare(charge.x, charge.y, 0)
    if not sq then return end
    takenBack[sk] = nil
    if Charging.fastChargerOn(sq) then return end
    placeTile(sq, id)
    Util.log("FASTCHG", { event = "goneBack", x = charge.x, y = charge.y, vehicle = vehicle:getId() })
    local k = FastChargers.townAt(charge.x, charge.y).key
    if not queue[k] and not isPending[k] then
        queue[k] = getTimestampMs() + FastChargers.RETRY_MS
        queued = queued + 1
    end
end
Events.OnSpawnVehicleStart.Add(Util.guardKeep("fastChargerCarBack", FastChargers.onCarBack))

-- LoadChunk (server and single player; IsoChunk.doLoadGridsquare runs it last). A dedicated server marks its whole cell
-- loaded first and then runs its chunks one by one, so a neighbour found here may not be through yet: only noted and
-- queued, the work waits for the next tick.
function FastChargers.onLoadChunk(chunk)
    local sq = chunk and chunk:getGridSquare(0, 0, 0)
    if not sq then return end
    noteLoaded(sq)
    local st = FastChargers.townAt(sq:getX(), sq:getY())
    if st and not queue[st.key] and not isPending[st.key] then addPending(st.key) end
end

local function workPending()
    local left = FastChargers.TOWN_PLACE_PER_TICK
    for _ = 1, FastChargers.TOWN_PER_TICK do
        if pendingFirst > pendingLast or left <= 0 then return end
        local k = pending[pendingFirst]
        pending[pendingFirst] = nil
        pendingFirst = pendingFirst + 1
        isPending[k] = nil
        local r, count = FastChargers.work(k, left)
        left = left - count
        if r == "more" then   -- back to the front: the rest of it on the next tick
            pendingFirst = pendingFirst - 1
            pending[pendingFirst] = k
            isPending[k] = true
            return
        end
        if r == "short" or r == "wait" then
            local now = getTimestampMs()
            local st = stationByKey(k)
            queue[k] = r == "short" and now + FastChargers.RETRY_MS
                or carsBackAt(st.x, st.y) or now + FastChargers.WORK_MS
            queued = queued + 1
        end
    end
end

-- A station whose pumps are all unloaded again leaves the queue (its next load queues it again); a short one too,
-- between its retries. A town station has no pumps: its chunk.
local function pumpsLoaded(st)
    local cell = getCell()
    if st.town then return cell:getGridSquare(st.x, st.y, 0) ~= nil end
    for _, p in ipairs(st.pumps) do
        if cell:getGridSquare(p[1], p[2], 0) then return true end
    end
    return false
end

function FastChargers.onTick()
    if pendingFirst <= pendingLast then workPending()
    elseif tally.chunks > 0 then logTown(getTimestampMs()) end
    if queued == 0 then return end
    local now = getTimestampMs()
    if now - lastWork < FastChargers.WORK_MS then return end
    lastWork = now
    local drop, retry = {}, {}
    for k, at in pairs(queue) do
        local st = stationByKey(k)
        local town = st.town
        if town and now >= at and pumpsLoaded(st) then
            addPending(k)
            drop[#drop + 1] = k
        end
        local r = not town and (at == true or now >= at) and FastChargers.work(k) or nil   -- nil: a short station not due yet
        if r == "done" or r == "changed" or not pumpsLoaded(st) then
            drop[#drop + 1] = k
        elseif r == "short" then
            retry[#retry + 1] = k
        end
    end
    for _, k in ipairs(retry) do queue[k] = now + FastChargers.RETRY_MS end
    for _, k in ipairs(drop) do
        queue[k] = nil
        queued = queued - 1
    end
end

function FastChargers.queued()
    local list = {}
    for k in pairs(queue) do list[#list + 1] = k end
    for i = pendingFirst, pendingLast do list[#list + 1] = pending[i] end
    return list
end

---------------------------------------------------------------------------
-- Not smashed: vanilla's sledgehammer takes any object but a few (ISDestroyCursor:canDestroy, gas
-- pumps included). The cursor says no on a fast charger (client); the action is refused in isValid (the bar stops
-- on the client) and in complete() (the server runs only complete(), as for V2L's generator). V2L wraps the
-- same action for its generator; each wrap calls the one before it.
---------------------------------------------------------------------------

-- either kind: the burned-out charger is no more to be smashed than a working one
local function isFast(obj)
    return obj ~= nil and obj.getSprite ~= nil and Charging.isFastChargerFixture(obj)
end
FastChargers.isFast = isFast

function FastChargers.wrapDestroyAction()
    local cls = ISDestroyStuffAction
    if type(cls) ~= "table" or cls.nevFastWrapped then return false end
    cls.nevFastWrapped = true
    local origComplete, origValid = cls.complete, cls.isValid
    cls.complete = function(self, ...)
        if isFast(self.item) then
            Util.log("FASTCHG", { event = "refused", action = "ISDestroyStuffAction",
                                  player = self.character and self.character:getUsername() or "?" })
            return false
        end
        return origComplete(self, ...)
    end
    if origValid then
        cls.isValid = function(self, ...)
            if isFast(self.item) then return false end
            return origValid(self, ...)
        end
    end
    return true
end

-- ISDestroyCursor is a server/ file (BuildingObjects): wrapped from NEVLib/Server, which loads after it.
function FastChargers.wrapDestroyCursor()
    local cls = ISDestroyCursor
    if type(cls) ~= "table" or cls.nevFastWrapped then return false end
    cls.nevFastWrapped = true
    local orig = cls.canDestroy
    cls.canDestroy = function(self, object, ...)
        if isFast(object) then return false end
        return orig(self, object, ...)
    end
    return true
end
FastChargers.wrapDestroyAction()

-- tests: forget the queue, the indexes and what was noted of this session
function FastChargers.reset()
    pending, pendingFirst, pendingLast, isPending, townIndex, townByKey = {}, 1, 0, {}, nil, nil
    loadedAt, loadedBefore, loadedTurn = {}, {}, -math.huge
    queue, queued, lastWork, pumpIndex = {}, 0, -math.huge, nil
    takenBack, townLogged, tally = {}, {}, newTally(-math.huge)
end

return FastChargers

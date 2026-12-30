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
--      a mod or a game update changed the map there), no vehicle is on it and nothing a player (or the game) brought
--      is on it (siteBlocked: skipped, not booked, tried again next time; a stand-in site is taken
--      meanwhile) and no fast charger stands on it already (then it is booked, not placed again); a station left
--   short (no stand-ins) stays queued and is worked again every RETRY_MS while its pumps are loaded;
--   4. placed with transmitAddObjectToSquare (the server sends it to the clients; a later client gets it with the
--      chunk), booked in the global ModData: a booked square is never placed again, a station with `need` chargers
--      is done (a save from before the update gets its chargers the next time a station loads). "Done" is
--      checked against the table each time: a table that asks more of a station opens it again.
-- The painted stalls (NEVLib/FastChargerTownSites, generated) are the same thing with one 8 x 8 map chunk as a "station":
-- they have no pump, so a chunk loading (LoadChunk) is what brings one up, and work() does the rest as above. What differs:
--   - thousands of them, so they are placed a few a tick (TOWN_PER_TICK, TOWN_PLACE_PER_TICK), not all in one pass, and
--     logged as one line a burst (townPlaced), not one a charger;
--   - people live there: nothing is put under a roof or within NEAR_BUILT squares of something a player built;
--   - one whose floors do not match (a map mod) is not retried until its chunk loads again;
--   - some stand inside the stall, on its innermost square (`inside`): a car nobody has used is set further out as it
--     comes into the world (makeRoom), or as soon as the map around it is loaded (makeRoomLate), so the two do not
--     share the square.
-- Squares an older table had and this one has not (NEVLib/FastChargerGoneSites, generated: crossings, courts) lose the
-- charger a save still has there, once their chunk loads (workGone).
-- A site with `burnt = true` (st16) gets the burned-out charger: tile + Charging.BURNT_TILE, placed and
-- booked like any other, never charging (Charging.isFastChargerTile leaves it out).
require "NEVLib/Util"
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
-- its free sites each time, the mismatch logged once (kept, the cost is the same as a parked car's). st07's freezer
-- (RELOCATE) waiting on a blocked spot is retried the same way.
FastChargers.RETRY_MS = 10000
-- Stations not to place at (station keys). st0 is left out: a demo scene, not a map one plays on (its need is 0 in
-- the table too). Chargers a save already has there stay (not taken back).
FastChargers.EXCLUDE = { "15027,514" }

-- The painted stalls by the building they lie next to: one line a kind, false = none placed there (what a save already
-- has stays, and keeps its looks). "gas" = stalls near a gas station that are not in its own table.
FastChargers.TOWN_KINDS = {
    police = true,
    mall = true,
    supermarket = true,
    store = true,
    hospital = true,
    school = true,
    fire = true,
    gas = true,
    other = true,
}
FastChargers.TOWN_PER_TICK = 2     -- chunks worked a tick
-- Chargers placed a tick, whatever the chunks hold: one costs 2 to 3 ms, and a chunk has up to six.
FastChargers.TOWN_PLACE_PER_TICK = 2
FastChargers.TOWN_LOG_MS = 10000   -- at most one townPlaced line in this time
FastChargers.NEAR_BUILT = 2
-- A dedicated server puts a chunk's saved cars back some time after the chunk itself (ServerMap.ServerCell.Load2 hands
-- them to VehiclesDB2's thread) and Lua cannot ask whether they are back: a charger, gas station or stall, waits this
-- long after the chunks around it, or it could land on a parked car.
FastChargers.CARS_BACK_MS = 5000

local function sites() return NEVLib.FastChargerSites end

local function key(x, y) return x .. "," .. y end

-- The town table's rows ({ chunk x, chunk y, kind, then cell, facing, floor of each site }) as stations: chunk number ->
-- { key, kind, need, sites }, the shape work() takes. Built once.
local FACES = { [0] = "S", "E", "N", "W" }
local CHUNK = 8
local townIndex, townByKey = nil, nil
local function chunkNumber(cx, cy) return cx * 10000 + cy end
local function buildTowns()
    townIndex, townByKey = {}, {}
    local t = NEVLib.FastChargerTownSites
    for _, b in ipairs(t.blocks) do
        local st = { key = "c" .. b[1] .. "," .. b[2], kind = b[3], sites = {} }
        for i = 4, #b, 3 do
            local cell, face = b[i], b[i + 1]
            local dy = math.floor(cell / CHUNK)
            st.sites[#st.sites + 1] = { b[1] * CHUNK + cell - dy * CHUNK, b[2] * CHUNK + dy, 0, tier = 1,
                                        face = FACES[face % 4], covered = math.floor(face / 4) % 2 == 1 or nil,
                                        inside = face >= 8 or nil, floor = t.floors[b[i + 2]] }
        end
        st.need = #st.sites
        townIndex[chunkNumber(b[1], b[2])] = st
        townByKey[st.key] = st
    end
end

-- The town station of the 8 x 8 chunk square (x, y) is in, or nil.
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

-- The ledger: stations[key] = { placed = n, done = bool }, sites["x,y,z"] = true; relocated["x,y,z"] = what
-- became of the thing RELOCATE moves off that site ("moved" / "gone" / "failed"); takenAway["x,y,z"] = what
-- became of the things TAKE_AWAY lists for that site ("taken" / "gone" / "failed"). Kept on the server (and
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

-- What may not have a charger put over it: the same four tile properties the generator keeps every site
-- clear of on the vanilla map - so on a site they were brought by a
-- player (or the game). solid / solidtrans are IsoFlagType flags (as SelfTest reads them), the other two named
-- properties. Floor stickers (kerbs, parking lines, stains) have none of them.
FastChargers.SITE_BLOCK_PROPS = { "solid", "solidtrans", "BlocksPlacement", "IsMoveAble" }
local SITE_BLOCK_FLAGS = { solid = true, solidtrans = true }

local function tileBlocks(obj)
    local sprite = obj.getSprite and obj:getSprite()
    local props = sprite and sprite:getProperties()
    if not props then return nil end
    for _, p in ipairs(FastChargers.SITE_BLOCK_PROPS) do
        local flag = SITE_BLOCK_FLAGS[p] and IsoFlagType and IsoFlagType[p]
        if props:has(flag or p) then return p end
    end
    return nil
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
-- there would block four sites of the table (st24, st33).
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
        local flag = IsoFlagType and IsoFlagType.canBeRemoved
        return props ~= nil and props:has(flag or "canBeRemoved") == true
    end
    return false
end
FastChargers.groundCover = groundCover

-- Why a site cannot take a charger now (nil = it can): items on the ground, a person or a zombie on it (they would
-- be shut in a solid tile), a corpse, something built (IsoThumpable), or a tile with one of
-- SITE_BLOCK_PROPS (moved furniture, solid things). The floor and ground cover are not looked at.
-- keep: tile names the site may keep under the charger (a RELOCATE entry's, below); nil for every other site.
local function siteBlocked(sq, keep)
    if sq:getWorldObjects():size() > 0 then return "items" end
    if sq:getMovingObjects():size() > 0 then return "moving" end
    if sq:getStaticMovingObjects():size() > 0 then return "corpse" end
    local floor = sq:getFloor()
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        local sprite = obj.getSprite and obj:getSprite()
        local kept = keep ~= nil and sprite ~= nil and keep[sprite:getName()] == true
        if obj ~= floor and not groundCover(obj) and not kept then
            if instanceof(obj, "IsoWorldInventoryObject") then return "items" end
            if instanceof(obj, "IsoThumpable") then return "built" end
            local p = tileBlocks(obj)
            if p then
                local sprite = obj:getSprite()
                return p .. " " .. tostring(sprite and sprite:getName())
            end
        end
    end
    return nil
end
FastChargers.siteBlocked = siteBlocked

---------------------------------------------------------------------------
-- st07's freezer: moved to the south wall, its things kept. A vanilla two-square Popsicle
-- freezer stands on st07's site D (against the shop's west wall). Before the charger goes there the
-- freezer is moved, once: new pieces are built on the spot, the things in each old piece go into the new one, the
-- new ones are sent and only then the old pieces taken away. The wall turns 90 degrees, so does the freezer: still
-- long side on the wall, the east-west pair of tiles (_38 / _39, Facing S; vanilla has only Facing E and S for it).
---------------------------------------------------------------------------
FastChargers.FREEZER_SPOTS = {
    -- the one used: outside the shop's south wall, about 4 squares from where it stood, ICE facing out (south)
    south = { { 13016, 2163, 0, "appliances_refrigeration_01_38" }, { 13017, 2163, 0, "appliances_refrigeration_01_39" } },
    -- the other choice: outside the north wall, about 11 squares away, ICE facing the wall (as it did on the west wall)
    north = { { 13013, 2148, 0, "appliances_refrigeration_01_38" }, { 13014, 2148, 0, "appliances_refrigeration_01_39" } },
}
-- site "x,y,z" -> what stands on it and is moved before the charger comes. from[i] goes to to[i]: SpriteGridPos 0,0
-- (_21 on 2159) -> 0,0 (_38, west), 0,1 (_20 on 2160) -> 1,0 (_39, east).
FastChargers.RELOCATE = {
    ["13012,2159,0"] = {
        from = { { 13012, 2159, 0, "appliances_refrigeration_01_21" }, { 13012, 2160, 0, "appliances_refrigeration_01_20" } },
        -- the south wall; FREEZER_SPOTS.north is the north wall, 13013-13014,2148, not used
        to = FastChargers.FREEZER_SPOTS.south,
        -- the outdoor lamp on the same square stays: the charger goes in under it
        keep = { lighting_outdoor_01_45 = true },
    },
}

local function tileOn(sq, name)
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        local sprite = obj.getSprite and obj:getSprite()
        if sprite and sprite:getName() == name then return obj end
    end
    return nil
end

-- Why the freezer cannot go on a spot square now (nil = it can): no floor, a vehicle over it (built under
-- a car it would be booked moved for good), items, someone standing there, a corpse, something built, a solid or
-- placement-blocking tile, another container. The shop wall and the signs on it are fine (WallN, wall objects: none
-- of these).
local SPOT_BLOCK_PROPS = { "solid", "solidtrans", "BlocksPlacement" }
local function spotBlocked(sq)
    local taken = (sq:getWorldObjects():size() > 0 and "items") or (sq:getMovingObjects():size() > 0 and "moving")
        or (sq:getStaticMovingObjects():size() > 0 and "corpse") or nil
    if taken then return taken end
    local floor = sq:getFloor()
    if not floor then return "nofloor" end
    if vehicleOn(sq) then return "vehicle" end
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        if obj ~= floor and not groundCover(obj) then
            if instanceof(obj, "IsoWorldInventoryObject") then return "items" end
            if instanceof(obj, "IsoThumpable") then return "built" end
            if obj.getContainerCount and obj:getContainerCount() > 0 then return "container" end
            local sprite = obj.getSprite and obj:getSprite()
            local props = sprite and sprite:getProperties()
            if props then
                for _, p in ipairs(SPOT_BLOCK_PROPS) do
                    local flag = SITE_BLOCK_FLAGS[p] and IsoFlagType and IsoFlagType[p]
                    if props:has(flag or p) then return p .. " " .. tostring(sprite:getName()) end
                end
            end
        end
    end
    return nil
end
FastChargers.spotBlocked = spotBlocked

-- the things of every container of `from` into the same-index container of `to`; returns the moves made, so they
-- can be undone ({ item, container it came from })
local function moveThings(from, to, moves)
    for c = 0, from:getContainerCount() - 1 do
        local src, dst = from:getContainerByIndex(c), to:getContainerByIndex(c)
        local items = src and src:getItems()
        if items and items:size() > 0 and not dst then error("no container " .. c .. " on the new piece") end
        if src and dst then
            -- not looked into yet: the new one fills itself the first time, as the old one would have
            dst:setExplored(src:isExplored())
            dst:setHasBeenLooted(src:isHasBeenLooted())
            local list = {}
            for k = 0, items:size() - 1 do list[#list + 1] = items:get(k) end
            for _, item in ipairs(list) do
                dst:AddItem(item)          -- AddItem takes it out of src (ItemContainer.AddItem: item.container.Remove)
                moves[#moves + 1] = { item, src }
            end
        end
    end
end

-- Logged once per site and outcome in a session (a station waiting on a blocked spot is retried every RETRY_MS)
local relocateLogged = {}
local function logOnce(sk, event, fields)
    local k = sk .. " " .. event
    if relocateLogged[k] then return end
    relocateLogged[k] = true
    fields.event = event
    Util.log("FASTCHG", fields)
end

-- on the map now (a server's transmitRemoveItemFromSquare takes the whole multi-square object, so a piece may be gone
-- without its own call)
local function onMap(p)
    return p.obj ~= nil and p.sq:getObjects():contains(p.obj)
end

-- Moves what RELOCATE lists for site sk, once (the ledger's `relocated`, saved with the world: a reload does not move
-- it again). Returns "moved", "gone" (no piece there any more: a player took it - nothing to do, ever), "failed"
-- (an error: logged, never tried again; the site stays blocked), or, tried again on the next pass: "wait" (a square
-- not loaded), "partial" (one piece only - left alone), "blocked" (a spot square taken). Server and single player.
-- Order: build and fill the new pieces, SEND them, only then take the old ones away. An error leaves
-- the things where a freezer still stands: old freezer whole -> the things back in it and the new pieces taken off
-- again ("failed"); old freezer gone, all or part of it -> the things stay in the new one, which is on the map, and
-- what is left of the old one (empty by then) is taken off once more: all gone -> "moved", a piece still there ->
-- "failed" (an empty piece left behind). Logged either way. The worst is one freezer too many, never things lost.
-- Those two take-offs remove the one square only (safelyRemove false): what they take off is a multi-square object
-- with a piece missing, and the whole-object removal then finds not all of it and removes nothing (server and single
-- player alike: IsoGridSquare.transmitRemoveItemFromSquare :5077, IsoObjectUtils.safelyRemoveTileObjectFromSquare /
-- getAllMultiTileObjects -> -1).
function FastChargers.relocate(stationKey, sk, rel)
    local led = FastChargers.ledger()
    led.relocated = led.relocated or {}
    if led.relocated[sk] then return led.relocated[sk] end
    local cell = getCell()
    local old, new = {}, {}
    local found = 0
    for i, f in ipairs(rel.from) do
        local sq = cell:getGridSquare(f[1], f[2], f[3])
        if not sq then return "wait" end
        old[i] = { sq = sq, obj = tileOn(sq, f[4]) }
        if old[i].obj then found = found + 1 end
    end
    if found == 0 then
        led.relocated[sk] = "gone"
        Util.log("FASTCHG", { event = "relocateGone", station = stationKey, site = sk })
        return "gone"
    end
    if found < #rel.from then
        logOnce(sk, "relocatePartial", { station = stationKey, site = sk, found = found })
        return "partial"
    end
    for i, t in ipairs(rel.to) do
        local sq = cell:getGridSquare(t[1], t[2], t[3])
        if not sq then return "wait" end
        local why = spotBlocked(sq)
        if why then
            logOnce(sk, "relocateBlocked", { station = stationKey, site = sk, x = t[1], y = t[2], z = t[3], what = why })
            return "blocked"
        end
        new[i] = { sq = sq }
    end
    local moves = {}
    local ok, err = pcall(function()
        -- built (as vanilla places furniture, ISMoveableSpriteProps: IsoObject.new(cell, square, sprite)) and filled
        -- before anything is sent: an error up to here changes nothing on the map
        for i, t in ipairs(rel.to) do
            local obj = IsoObject.new(cell, new[i].sq, getSprite(t[4]))
            obj:createContainersFromSpriteProperties()
            new[i].obj = obj
        end
        for i, o in ipairs(old) do moveThings(o.obj, new[i].obj, moves) end
        -- the new pieces sent first, with their containers (transmitAddObjectToSquare: the server sends the whole
        -- object, its things included), so the things are on the map before the old freezer leaves it
        for _, n in ipairs(new) do n.sq:transmitAddObjectToSquare(n.obj, -1) end
        -- then the old pieces go (on a server taking one takes its whole multi-square object; the second only if it
        -- is still there)
        for _, o in ipairs(old) do
            if onMap(o) then o.sq:transmitRemoveItemFromSquare(o.obj) end
        end
    end)
    if not ok then
        local whole, left = true, 0
        for _, o in ipairs(old) do
            if onMap(o) then left = left + 1 else whole = false end
        end
        local kept
        if whole then
            -- the old freezer still stands: the things back where they were, the new pieces sent so far taken off
            for i = 1, #moves do
                local item, src = moves[i][1], moves[i][2]
                pcall(function() src:AddItem(item) end)
            end
            for _, n in ipairs(new) do
                if onMap(n) then pcall(function() n.sq:transmitRemoveItemFromSquare(n.obj, false) end) end
            end
            kept = "old"
        else
            -- the old freezer (or part of it) is gone: the new pieces were all sent before, the things stay in them;
            -- what is left of the old one is empty, take it off once more
            kept = "new"
            left = 0
            for _, o in ipairs(old) do
                if onMap(o) then pcall(function() o.sq:transmitRemoveItemFromSquare(o.obj, false) end) end
                if onMap(o) then left = left + 1 end
            end
        end
        local outcome = (kept == "new" and left == 0) and "moved" or "failed"
        led.relocated[sk] = outcome
        Util.log("FASTCHG", { event = "relocateFailed", station = stationKey, site = sk, kept = kept, booked = outcome,
                              err = tostring(err) })
        return outcome
    end
    led.relocated[sk] = "moved"
    local to1 = rel.to[1]
    Util.log("FASTCHG", { event = "relocated", station = stationKey, site = sk, x = to1[1], y = to1[2], z = to1[3],
                          items = #moves })
    return "moved"
end

---------------------------------------------------------------------------
-- Vanilla things taken away before a charger goes on a site. Both are map tiles (lotpack), moveable in vanilla too:
-- - st27: the white concrete blocks (street_decoration_01_29, IsMoveAble, BlocksPlacement) on 4 of its 5 sites. Only
--   those 4: a car comes in from the east and the player stands east of the charger, so the other 8 blocks of the x
-- 11806 column stand in nobody's way and stay.
-- - st39: the orange Fossoil bin (location_shop_fossoil_01_32, a container) on the shop wall square behind site
--   8292,12242. Its things are not deleted (a player may have put things in it in an old save): they go
--   on the ground of `drop`, a curb square between two chargers that a player walks to, and only then is the bin taken.
-- site "x,y,z" -> { { x, y, z, tile[, drop = { x, y, z }] }, ... }; worked once per site, before the site is looked at.
---------------------------------------------------------------------------
local BLOCK = "street_decoration_01_29"
FastChargers.TAKE_AWAY = {
    ["11806,6874,0"] = { { 11806, 6874, 0, BLOCK } },
    ["11806,6877,0"] = { { 11806, 6877, 0, BLOCK } },
    ["11806,6883,0"] = { { 11806, 6883, 0, BLOCK } },
    ["11806,6886,0"] = { { 11806, 6886, 0, BLOCK } },
    ["8292,12242,0"] = { { 8292, 12241, 0, "location_shop_fossoil_01_32", drop = { 8291, 12242, 0 } } },
}

-- every thing of every container of obj onto sq's ground, as vanilla empties a campfire on the server
-- (SCampfireGlobalObject.transferItemsToGround: DoRemoveItem, then AddWorldInventoryItem, which sends it on a server).
-- One that cannot be put down goes back into its container and the error is raised: nothing is ever out of both.
local function dropThings(obj, sq, dropped)
    for c = 0, obj:getContainerCount() - 1 do
        local cont = obj:getContainerByIndex(c)
        local items = cont and cont:getItems()
        local list = {}
        for k = 0, (items and items:size() or 0) - 1 do list[#list + 1] = items:get(k) end
        for i, item in ipairs(list) do
            cont:DoRemoveItem(item)
            -- spread a little over the square, so they do not all lie on one point
            local ok, err = pcall(function() sq:AddWorldInventoryItem(item, 0.3 + (i % 3) * 0.2, 0.3 + (i % 2) * 0.3, 0) end) -- kahlua-mod-ok: operands never negative
            if not ok then
                cont:AddItem(item)
                error(err, 0)
            end
            dropped[#dropped + 1] = item
        end
    end
end

-- Takes away what TAKE_AWAY lists for site sk, once (the ledger's `takenAway`, saved with the world). Returns "taken",
-- "gone" (none of it there any more: a player took it), "failed" (an error: logged, never tried again; what was not
-- taken stays), or "wait" (a square not loaded; not booked, tried again). Server and single player. An error never
-- loses a thing: what was put on the ground stays there (it is on the map), the rest stays in the bin, which stays.
function FastChargers.takeAway(stationKey, sk, list)
    local led = FastChargers.ledger()
    led.takenAway = led.takenAway or {}
    if led.takenAway[sk] then return led.takenAway[sk] end
    local cell = getCell()
    local found = {}
    for _, t in ipairs(list) do
        local sq = cell:getGridSquare(t[1], t[2], t[3])
        if not sq then return "wait" end
        local dsq = t.drop and cell:getGridSquare(t.drop[1], t.drop[2], t.drop[3])
        if t.drop and not dsq then return "wait" end
        local obj = tileOn(sq, t[4])
        if obj then found[#found + 1] = { sq = sq, obj = obj, t = t, dsq = dsq } end
    end
    if #found == 0 then
        led.takenAway[sk] = "gone"
        Util.log("FASTCHG", { event = "takeAwayGone", station = stationKey, site = sk })
        return "gone"
    end
    local dropped, taken = {}, 0
    local ok, err = pcall(function()
        for _, f in ipairs(found) do
            if f.dsq then dropThings(f.obj, f.dsq, dropped) end
            f.sq:transmitRemoveItemFromSquare(f.obj)
            taken = taken + 1
        end
    end)
    local outcome = ok and "taken" or "failed"
    led.takenAway[sk] = outcome
    local t1 = found[1].t
    Util.log("FASTCHG", { event = ok and "takenAway" or "takeAwayFailed", station = stationKey, site = sk, x = t1[1],
                          y = t1[2], z = t1[3], tile = t1[4], taken = taken, dropped = #dropped,
                          err = (not ok) and tostring(err) or nil })
    return outcome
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
local function clearGroundCover(sq, quiet)
    local floor = sq:getFloor()
    local objs = sq:getObjects()
    for i = objs:size() - 1, 0, -1 do
        local obj = objs:get(i)
        if obj ~= floor and groundCover(obj) then
            local name = obj:getSprite():getName()
            sq:transmitRemoveItemFromSquare(obj)
            if not quiet then
                Util.log("FASTCHG", { event = "groundCleared", x = sq:getX(), y = sq:getY(), z = sq:getZ(), tile = name })
            end
        end
    end
end

local function place(sq, face, burnt, half, quiet)
    clearGroundCover(sq, quiet)
    local obj = IsoObject.new(sq, FastChargers.spriteFor(face, burnt, half), FastChargers.OBJECT_NAME)
    local tile = obj:getSprite()
    obj:setSprite(FastChargers.shellFor(face, burnt, half))
    obj:setSprite(tile)
    sq:transmitAddObjectToSquare(obj, -1)
    return obj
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
    return nil
end

-- Server: when each chunk loaded, kept only while its cars may still be on the way (two tables, the older one dropped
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
    if not isServer() then return nil end
    local cx, cy, last = math.floor(x / CHUNK), math.floor(y / CHUNK), nil
    for i = -1, 1 do
        for j = -1, 1 do
            local n = chunkNumber(cx + i, cy + j)
            local at = loadedAt[n] or loadedBefore[n]
            if at and (not last or at > last) then last = at end
        end
    end
    local back = last and last + FastChargers.CARS_BACK_MS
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
local function townReady(st) return aroundReady(st.sites[1][1], st.sites[1][2]) end

---------------------------------------------------------------------------
-- Room for a charger inside a stall. The game parks a car with its nose half a square from the stall's end, on the
-- charger's square. createPhysics fires OnSpawnVehicleStart BEFORE it reads x / y for the physics (42.22
-- BaseVehicle:833, :852), for a new car and for one read from a save alike: setX / setY there simply make it come into
-- the world further out, with everything it has. No client has it yet either.
-- That does not do while a square on its way out is not loaded: a wall the player built or a car may stand there, and
-- the game pushes a car whose middle comes to lie on a chunk that is missing back into its own (BaseVehicle.update,
-- :3282). It waits for the charger's turn (makeRoomLate), which comes once all chunks around are loaded, and is moved in
-- the world, the way the game itself sets a trailer behind a car (positionTrailer, :9481); update() hands it to the
-- chunk it now stands on.
---------------------------------------------------------------------------
FastChargers.ROOM_GAP = 0.05       -- squares left between the charger's square and the car
FastChargers.ROOM_MAX = 2.5        -- a car that needs more is not parked in this stall: left alone
-- Vanilla's own marks for a used car miss some: one towed in (only the towing car is marked), one entered through a door
-- that stood open. A car the game parked stands dead straight on the middle of its square (IsoChunk.AddVehicles_OnZone);
-- nobody parks like that by hand, and it can be told on any old save.
FastChargers.PARKED_EXACT = 0.05   -- squares: off the middle, and how much a turned body is wider than the car
local FACE_STEP = { S = { 0, 1 }, E = { 1, 0 }, N = { 0, -1 }, W = { -1, 0 } }

-- Did the game park it: along the way the charger faces, straight and centred?
local function parkedByGame(vehicle, x0, y0, x1, y1, step)
    local alongX = step[1] ~= 0
    local mid = alongX and vehicle:getY() or vehicle:getX()
    local wide = alongX and y1 - y0 or x1 - x0
    return math.abs(mid - math.floor(mid) - 0.5) <= FastChargers.PARKED_EXACT
        and wide - vehicle:getScript():getExtents():x() <= FastChargers.PARKED_EXACT
end

-- The box x0, y0, x1, y1 around the car's body on the map.
local function carBox(vehicle)
    local script = vehicle:getScript()
    local ext, com, v = script:getExtents(), script:getCenterOfMassOffset(), Vector3f.new()
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for i = -1, 1, 2 do
        for j = -1, 1, 2 do
            vehicle:getWorldPos(com:x() + i * ext:x() / 2, 0, com:z() + j * ext:z() / 2, v)
            x0, y0, x1, y1 = math.min(x0, v:x()), math.min(y0, v:y()), math.max(x1, v:x()), math.max(y1, v:y())
        end
    end
    return x0, y0, x1, y1
end

-- A car other than `own` on the square. A car on its way into the world is on no square yet (own = nil); one that is in
-- it may be the only one the square tells of, so then the others are asked themselves.
local function otherCarOn(sq, own)
    if not vehicleOn(sq) then return false end
    if not own or sq:getVehicleContainer() ~= own then return true end
    local it = getCell():getVehicles():iterator()
    while it:hasNext() do
        local v = it:next()
        if v ~= own and v:isIntersectingSquare(sq:getX(), sq:getY(), sq:getZ()) then return true end
    end
    return false
end

-- Is the way out free: no wall, nothing standing there, no other car? The second result: is all of it loaded? What is
-- not loaded yet does not count against the first.
local function wayFree(x0, y0, x1, y1, step, by, own)
    local cell, alongX = getCell(), step[1] ~= 0
    local sign = alongX and step[1] or step[2]
    local front = alongX and (sign > 0 and x1 or x0) or (not alongX and (sign > 0 and y1 or y0))
    local from, to = math.floor(front), math.floor(front + sign * by)
    local a, b = math.floor((alongX and y0 or x0) + 0.1), math.floor((alongX and y1 or x1) - 0.1)
    local loaded = true
    for lane = a, b do
        local last = nil
        for i = from, to, sign do
            local sq = cell:getGridSquare(alongX and i or lane, alongX and lane or i, 0)
            loaded = loaded and sq ~= nil
            if sq then
                if otherCarOn(sq, own) or (last and last:isWallTo(sq)) then return false end
                local floor, objs = sq:getFloor(), sq:getObjects()
                if not floor then return false end
                for k = 0, objs:size() - 1 do
                    local obj = objs:get(k)
                    if obj ~= floor and not groundCover(obj) and (instanceof(obj, "IsoThumpable") or tileBlocks(obj)) then
                        return false
                    end
                end
            end
            last = sq
        end
    end
    return true, loaded
end

-- Plugged in: moved, its port could end up out of the cable's reach, and the charge would be over. Read from the saved
-- state as it is: State.get would make one for a car that has none.
local function pluggedIn(vehicle)
    local state = vehicle:getModData()[NEVLib.State.KEY]
    return type(state) == "table" and state.charge ~= nil
end

-- Where a car on the square of a charger inside a stall has to go: { x, y, face, by, sites = the squares it is on,
-- ok = it can, wait = nothing seen in its way, but not all of the way is loaded }; nil = it has nothing to do with one,
-- or a player has used it. inWorld = the car is in the world already.
local function roomFor(vehicle, inWorld)
    local x, y = vehicle:getX(), vehicle:getY()
    -- most cars have no stall with a charger near: seen from the index alone
    local near = {}
    for cx = math.floor((x - 4) / CHUNK), math.floor((x + 4) / CHUNK) do
        for cy = math.floor((y - 4) / CHUNK), math.floor((y + 4) / CHUNK) do
            local st = FastChargers.townAt(cx * CHUNK, cy * CHUNK)
            if st and FastChargers.TOWN_KINDS[st.kind] then near[#near + 1] = st end
        end
    end
    if #near == 0 or math.floor(vehicle:getZ()) ~= 0 or not vehicle:getScript() then return nil end
    if vehicle:isPreviouslyEntered() or vehicle:isPreviouslyMoved() or vehicle:isHotwired() or pluggedIn(vehicle) then return nil end
    local x0, y0, x1, y1 = carBox(vehicle)
    local cell, face, by, on = getCell(), nil, 0, {}
    for _, st in ipairs(near) do
        for _, s in ipairs(st.sites) do
            if s.inside and x0 < s[1] + 1 and x1 > s[1] and y0 < s[2] + 1 and y1 > s[2] then
                local sq = cell:getGridSquare(s[1], s[2], 0)
                if not sq or floorName(sq) == s.floor then
                    if face and face ~= s.face then return nil end   -- across two rows: no way out
                    face = s.face
                    on[#on + 1] = s[1] .. "," .. s[2] .. "," .. s[3]
                    local need = (face == "S" and s[2] + 1 - y0) or (face == "N" and y1 - s[2])
                        or (face == "E" and s[1] + 1 - x0) or x1 - s[1]
                    by = math.max(by, need + FastChargers.ROOM_GAP)
                end
            end
        end
    end
    if not face then return nil end
    local step = FACE_STEP[face]
    local free, loaded = false, true
    if by <= FastChargers.ROOM_MAX and parkedByGame(vehicle, x0, y0, x1, y1, step) then
        free, loaded = wayFree(x0, y0, x1, y1, step, by, inWorld and vehicle or nil)
    end
    return { x = x + step[1] * by, y = y + step[2] * by, face = face, by = by, sites = on, ok = free and loaded, wait = free and not loaded }
end

local function logRoom(event, x, y, room, fields)
    fields.event, fields.x, fields.y, fields.face = event, math.floor(x), math.floor(y), room.face
    fields.by = math.floor(room.by * 100) / 100
    Util.log("FASTCHG", fields)
end

-- Cars waiting for the chunk next door: charger square -> the car. Of this session only: a car read from a save comes
-- through makeRoom again.
local waitingCars = {}
local movedCars = {}      -- charger square -> true: moved the last time, seen again only if it did not go

-- OnSpawnVehicleStart, server and single player. Only a car as the game parked it: one a player parked stays where
-- it was put, and the charger comes once it is gone.
function FastChargers.makeRoom(vehicle)
    if isClient() then return end
    local x, y = vehicle:getX(), vehicle:getY()
    local room = roomFor(vehicle)
    if not room then return end
    if room.wait then
        for _, sk in ipairs(room.sites) do waitingCars[sk] = vehicle end
        return
    end
    if room.ok then
        vehicle:setX(room.x)
        vehicle:setY(room.y)
    end
    logRoom(room.ok and "carMoved" or "carStays", x, y, room, { new = not vehicle:isCreated() })
end

-- Moves a car that is in the world to x, y, as positionTrailer does. setWorldTransform alone leaves the outline that
-- tells which squares the car is on as it was; setAngles works it out anew, but only for an angle that differs: a
-- thousandth of a degree. A server never sends a parked car's new place to a client that has it
-- (ServerVehicleState.shouldSend: flags only), so the clients are told to do the same.
-- The physics of a car that stands still go to sleep after 3 seconds, and a sleeping body does not take a new place: the
-- next frame reads the old one back. So it is woken first (it goes to sleep again by itself), which the game refuses
-- while a chunk around the car is missing. False = not now, nothing was done. A server has no physics.
function FastChargers.shiftCar(vehicle, x, y)
    if not isServer() then
        local cell = getCell()
        for i = -1, 1 do
            for j = -1, 1 do
                if not cell:getChunkForGridSquare(math.floor(x) + i * CHUNK, math.floor(y) + j * CHUNK, 0) then return false end
            end
        end
        vehicle:setPhysicsActive(true)
        if not vehicle:isPhysicsActive() then return false end
    end
    local at = vehicle:getWorldTransform(Transform.new())
    at:getOrigin():add(x - vehicle:getX(), 0, y - vehicle:getY())
    vehicle:setWorldTransform(at)
    vehicle:setX(x)
    vehicle:setLastX(x)
    vehicle:setY(y)
    vehicle:setLastY(y)
    vehicle:setCurrentSquareFromPosition(x, y, 0)
    vehicle:setAngles(vehicle:getAngleX(), vehicle:getAngleY(), vehicle:getAngleZ() + 0.001)
    if isServer() then sendServerCommand("NEVLib", "carRoom", { vehicle = vehicle:getId(), x = x, y = y }) end
    return true
end

-- Client: the cars the server moved (carRoom). The chunk a car goes to may not be loaded here though it is on the
-- server: the car waits for it, or the game would push it back into its own chunk. One that has gone or moved since
-- (driven off, or sent anew by the server) is left alone.
local shifts = {}
function FastChargers.onCarRoom(args)
    local car = getVehicleById(args.vehicle)
    if not car then return end
    shifts[#shifts + 1] = { id = args.vehicle, x = args.x, y = args.y, fromX = car:getX(), fromY = car:getY() }
    FastChargers.shiftWaiting()
end
function FastChargers.shiftWaiting()
    for i = #shifts, 1, -1 do
        local s = shifts[i]
        local car = getVehicleById(s.id)
        if not car or math.abs(car:getX() - s.fromX) + math.abs(car:getY() - s.fromY) > 0.01 then
            table.remove(shifts, i)
        elseif FastChargers.shiftCar(car, s.x, s.y) then
            table.remove(shifts, i)
        end
    end
end

-- The charger's turn, nothing but a car in its way: if it is one that waited, it is looked at once more and moved.
-- True = moved. Whether it is off the square is for the next tick to see, when the physics have had their say: a charger
-- must not come to stand in a car that did not go. It stays put, and goes on waiting, while the charger could not go
-- there anyway: blocked(what is in the way). One that did not go is tried again on the next retry, not every tick.
local function makeRoomLate(sk, sq, covered, blocked)
    local car = waitingCars[sk]
    if not car then return false end
    if sq:getVehicleContainer() ~= car then
        waitingCars[sk] = nil
        return false
    end
    if movedCars[sk] then
        movedCars[sk] = nil
        return false
    end
    local what = siteBlocked(sq) or nearHome(sq, covered)
    if what then
        blocked(what)
        return false
    end
    local x, y = car:getX(), car:getY()
    local room = roomFor(car, true)
    if room and room.ok and not FastChargers.shiftCar(car, room.x, room.y) then return false end
    if room and room.ok then movedCars[sk] = true else waitingCars[sk] = nil end
    if room then logRoom(room.ok and "carMoved" or "carStays", x, y, room, { late = true }) end
    return room ~= nil and room.ok
end

-- Registered here, in a shared file: before vanilla's ProfessionVehicles (server/), which may swap the car for another
-- model in the same event and builds the physics right there.
Events.OnSpawnVehicleStart.Add(Util.guardKeep("fastChargerRoom", FastChargers.makeRoom))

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
-- which do not come back while one waits. "more": go on next tick (`most` chargers are placed and there is another to
-- place, or a car was just moved out of the way).
-- The second result is how many were placed.
local function workStation(stationKey, most)
    local st = stationByKey(stationKey)
    if not st or FastChargers.excluded(stationKey) then return "done", 0 end
    local led = FastChargers.ledger()
    local rec = led.stations[stationKey]
    if st.kind and not stationDone(rec, st) and not townReady(st) then return "wait", 0 end
    if not rec then
        rec = { placed = 0, done = false }
        led.stations[stationKey] = rec
    end
    if stationDone(rec, st) then return "done", 0 end
    if rec.done then
        -- booked done under an older table: open it again, once (done stays false until it has `need`)
        rec.done = false
        -- a stall's squares are not kept once done: what stands is counted again below, or the new one would be left out
        if st.kind then rec.placed = 0 end
        Util.log("FASTCHG", { event = "reopened", station = stationKey, placed = rec.placed, need = st.need })
    end
    local cell = getCell()
    -- a floor mismatch is logged once per station (the first pass that sees it); booked before any return, a "wait"
    -- included, or a station waiting on an unloaded square would log it every tick
    local mismatch, waiting, count = false, false, 0
    for _, s in ipairs(st.sites) do
        if rec.placed >= st.need then break end
        local sk = s[1] .. "," .. s[2] .. "," .. s[3]
        if not led.sites[sk] then
            local sq = cell:getGridSquare(s[1], s[2], s[3])
            if not sq then   -- keep the pick order: a nearer site first, once it is loaded
                if mismatch then rec.mismatchLogged = true end
                return "wait", count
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
                return "wait", count
            elseif waitingCars[sk] and most and count >= most then   -- moved only when its charger can follow at once
                if mismatch then rec.mismatchLogged = true end
                return "more", count
            elseif vehicleOn(sq) then
                if makeRoomLate(sk, sq, s.covered, function(what) logBlocked(rec, stationKey, s, sk, what) end) then
                    if mismatch then rec.mismatchLogged = true end
                    return "more", count
                end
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
                -- st07 site D: the freezer moves first (once); the lamp stays under the charger
                local rel = FastChargers.RELOCATE[sk]
                if rel then FastChargers.relocate(stationKey, sk, rel) end
                -- st27's concrete blocks, st39's bin: once, before the site is looked at
                local away = FastChargers.TAKE_AWAY[sk]
                if away then FastChargers.takeAway(stationKey, sk, away) end
                local what = siteBlocked(sq, rel and rel.keep) or (st.kind and nearHome(sq, s.covered))
                if what then
                    waiting = true
                    -- not placed, not booked: the next site in pick order is tried; this one again next time
                    logBlocked(rec, stationKey, s, sk, what)
                elseif most and count >= most then
                    if mismatch then rec.mismatchLogged = true end
                    return "more", count
                else
                    place(sq, s.face, s.burnt, s.half, st.kind ~= nil)
                    waitingCars[sk], movedCars[sk] = nil, nil
                    led.sites[sk] = true
                    rec.placed = rec.placed + 1
                    count = count + 1
                    if not st.kind then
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
    if rec.placed >= st.need then
        rec.done = true
        if st.kind then
            -- thousands of these: the count says it all, the squares and log marks are not kept in the save
            for _, s in ipairs(st.sites) do led.sites[s[1] .. "," .. s[2] .. "," .. s[3]] = nil end
            led.stations[stationKey] = { placed = rec.placed, done = true }
        else
            Util.log("FASTCHG", { event = "stationDone", station = stationKey, placed = rec.placed })
        end
        return "done", count
    end
    if st.kind and not waiting then return "changed", count end
    return "short", count
end

-- The painted stalls' chargers since the last townPlaced line; seen = the chunks that got one
local tally = { chargers = 0, chunks = 0, seen = {}, at = -math.huge }

function FastChargers.work(stationKey, most)
    local r, count = workStation(stationKey, most)
    if count > 0 and stationByKey(stationKey).kind then
        tally.chargers, tally.last = tally.chargers + count, stationKey
        if not tally.seen[stationKey] then
            tally.seen[stationKey] = true
            tally.chunks = tally.chunks + 1
        end
    end
    return r, count
end

-- One line for what was placed, once there is nothing left to do for now. Written on the game's own thread, a line for
-- each charger held a frame up for 100 ms on a slow disk.
local function logTown(now)
    if now - tally.at < FastChargers.TOWN_LOG_MS then return end
    Util.log("FASTCHG", { event = "townPlaced", chargers = tally.chargers, chunks = tally.chunks, last = tally.last })
    tally = { chargers = 0, chunks = 0, seen = {}, at = now }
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

---------------------------------------------------------------------------
-- Chargers to take back: the squares of FastChargerGoneSites. Nothing but this mod puts a fast charger anywhere and
-- players cannot, so one that stands there is ours. Looked at each time the chunk loads: no mark in the save is needed.
---------------------------------------------------------------------------
local goneIndex = nil              -- chunk number -> { { x, y }, ... }
local goneWaiting, goneCount = {}, 0   -- chunk number -> when to look
local function buildGone()
    goneIndex = {}
    for _, b in ipairs(NEVLib.FastChargerGoneSites.blocks) do
        local list = {}
        for i = 3, #b do
            local dy = math.floor(b[i] / CHUNK)
            list[#list + 1] = { b[1] * CHUNK + b[i] - dy * CHUNK, b[2] * CHUNK + dy }
        end
        goneIndex[chunkNumber(b[1], b[2])] = list
    end
end

-- The ledger first: a station still short counts these squares as placed, and would leave its real ones empty.
local function noteGone(x, y)
    if not goneIndex then buildGone() end
    local n = chunkNumber(math.floor(x / CHUNK), math.floor(y / CHUNK))
    local list = goneIndex[n]
    if not list then return end
    local led, st = FastChargers.ledger(), FastChargers.townAt(x, y)
    local k = "c" .. math.floor(x / CHUNK) .. "," .. math.floor(y / CHUNK)
    local rec = led.stations[k]
    for _, s in ipairs(list) do
        local sk = s[1] .. "," .. s[2] .. ",0"
        if led.sites[sk] then
            led.sites[sk] = nil
            if rec then rec.placed = rec.placed - 1 end
        end
    end
    if rec and not st then
        led.stations[k] = nil
    elseif rec and rec.done and rec.placed > st.need then
        rec.placed = st.need
    end
    if not goneWaiting[n] then goneCount = goneCount + 1 end
    goneWaiting[n] = getTimestampMs()
end

-- One chunk's: true = nothing left to do there (or it is unloaded again: its next load brings it back).
local function takeGone(list)
    local cell, left, taken = getCell(), false, 0
    for _, s in ipairs(list) do
        local sq = cell:getGridSquare(s[1], s[2], 0)
        local obj = sq and Charging.fastChargerOn(sq)
        if obj then
            -- a car charging there keeps it until the gun is out; it can stand a chunk away
            if not aroundReady(s[1], s[2]) or Charging.fastChargerBusy(sq, nil) then
                left = true
            else
                sq:transmitRemoveItemFromSquare(obj)
                taken = taken + 1
            end
        end
    end
    if taken > 0 then
        Util.log("FASTCHG", { event = "goneTaken", x = list[1][1], y = list[1][2], chargers = taken })
    end
    return not left
end

local function workGone()
    local now, due = getTimestampMs(), {}
    for n, at in pairs(goneWaiting) do
        if now >= at then due[#due + 1] = n end
        if #due >= FastChargers.TOWN_PER_TICK then break end
    end
    for _, n in ipairs(due) do
        if takeGone(goneIndex[n]) then
            goneWaiting[n] = nil
            goneCount = goneCount - 1
        else
            goneWaiting[n] = now + FastChargers.WORK_MS
        end
    end
end

-- LoadChunk (server and single player; IsoChunk.doLoadGridsquare runs it last). A dedicated server marks its whole cell
-- loaded first and then runs its chunks one by one, so a neighbour found here may not be through yet: only noted and
-- queued, the work waits for the next tick.
function FastChargers.onLoadChunk(chunk)
    local sq = chunk and chunk:getGridSquare(0, 0, 0)
    if not sq then return end
    if isServer() then noteLoaded(sq) end
    noteGone(sq:getX(), sq:getY())
    local st = FastChargers.townAt(sq:getX(), sq:getY())
    if not st or not FastChargers.TOWN_KINDS[st.kind] then return end
    if queue[st.key] or isPending[st.key] then return end
    if stationDone(FastChargers.ledger().stations[st.key], st) then return end
    addPending(st.key)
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
            local s = stationByKey(k).sites[1]
            queue[k] = r == "short" and now + FastChargers.RETRY_MS
                or carsBackAt(s[1], s[2]) or now + FastChargers.WORK_MS
            queued = queued + 1
        end
    end
end

-- A station whose pumps are all unloaded again leaves the queue (its next load queues it again); a short one too,
-- between its retries. A town station has no pumps: its sites.
local function pumpsLoaded(st)
    local cell = getCell()
    for _, p in ipairs(st.pumps or st.sites) do
        if cell:getGridSquare(p[1], p[2], 0) then return true end
    end
    return false
end

function FastChargers.onTick()
    if goneCount > 0 then workGone() end
    if pendingFirst <= pendingLast then workPending()
    elseif tally.chargers > 0 then logTown(getTimestampMs()) end
    if queued == 0 then return end
    local now = getTimestampMs()
    if now - lastWork < FastChargers.WORK_MS then return end
    lastWork = now
    local drop, retry = {}, {}
    for k, at in pairs(queue) do
        local st = stationByKey(k)
        local town = st.kind ~= nil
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

-- tests: forget the queue, the indexes and the once-a-session relocate logs
function FastChargers.reset()
    pending, pendingFirst, pendingLast, isPending, townIndex, townByKey = {}, 1, 0, {}, nil, nil
    loadedAt, loadedBefore, loadedTurn = {}, {}, -math.huge
    queue, queued, lastWork, pumpIndex, relocateLogged = {}, 0, -math.huge, nil, {}
    goneIndex, goneWaiting, goneCount = nil, {}, 0
    waitingCars, movedCars, shifts, tally = {}, {}, {}, { chargers = 0, chunks = 0, seen = {}, at = -math.huge }
end

return FastChargers

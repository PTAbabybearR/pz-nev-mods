-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: makes the chargers visible to 3D view mods (Viewpoint). Such a mod turns a tile into a solid from its tile
-- geometry, and Viewpoint 0.1.7.2 only asks the game's own set ("game": TileMeshes.lookup ->
-- TileGeometryManager.getGeometry("game", tileset, index % 8, index / 8)); a tile it finds nothing for and that has no
-- collideN / collideW is not drawn at all. The game does read each mod's common/media/tileGeometry.txt, but keeps it
-- under the mod's id, where that lookup never goes. So at boot this adds the library's charger geometry to the "game"
-- set, tile by tile, and never over a tile the game set already has.
-- The game itself only reads "game" geometry for depth textures in the tile geometry editor (TileDepthTexture
-- .recalculateDepth, called from the debug UI); the depth maps it draws the world with are files, so the normal
-- top-down view does not change. Once Viewpoint also looks in the mods' sets, this file can go (the geometry file
-- stays: that is where such a lookup would find it).
-- Client only: a dedicated server draws nothing. The game reloads all geometry (TileGeometryManager.Reset / init)
-- right before every OnGameBoot (Core.ResetLua, IngameState.exit), so registering there each time is enough.
require "NEVLib/Util"
require "NEVLib/Charging"

local Util, Charging = NEVLib.Util, NEVLib.Charging
local Compat = {}
NEVLib.TileGeometryCompat = Compat

Compat.MOD_ID = "NEVLib"      -- the key the game files our tileGeometry.txt under (mod.info id)
Compat.GAME = "game"

local function sheet(prefix) return (string.gsub(prefix, "_$", "")) end

-- The tiles registered: every look of the fast charger (0-11, burnt 12-15, half-square 16-27) and the home charger
-- (standby 0-7, charging 8-15). Not nev_v2l_01_0: the invisible generator must stay invisible.
Compat.TILESETS = {
    { name = sheet(Charging.FAST_CHARGER_TILESET), count = Charging.HALF_TILE + 12 },
    { name = sheet(Charging.CHARGER_TILESET), count = Charging.CHARGER_CHARGING_OFFSET * 2 },
}

-- Geometry is filed by column and row of an 8-wide sheet, whatever the sheet's own width
-- (TileGeometryFile$Tileset.initSpriteProperties: col + row * 8).
function Compat.cell(index)
    local row = math.floor(index / 8)
    return index - row * 8, row
end

function Compat.tiles()
    local out = {}
    for _, set in ipairs(Compat.TILESETS) do
        for i = 0, set.count - 1 do out[#out + 1] = { tileset = set.name, index = i } end
    end
    return out
end

function Compat.manager()
    local cls = rawget(_G, "TileGeometryManager")
    if not cls or not cls.getInstance then return nil end
    return cls.getInstance()
end

-- getGeometry with an id the game has no set for fails in Java (getModData gives null), so look first
local function hasSet(mgr, id)
    local ids = mgr:getModIDs()
    for i = 0, ids:size() - 1 do
        if ids:get(i) == id then return true end
    end
    return false
end

local function present(list) return list ~= nil and not list:isEmpty() end

-- Adds the library's geometry to the game set; returns how many tiles it added (nil when it could not run).
function Compat.register()
    local mgr = Compat.manager()
    if not mgr then
        Util.log("TILEGEOMETRY", { result = "skip", why = "no TileGeometryManager" })
        return nil
    end
    if not hasSet(mgr, Compat.GAME) or not hasSet(mgr, Compat.MOD_ID) then
        Util.log("TILEGEOMETRY", { result = "skip", why = "no geometry set", game = tostring(hasSet(mgr, Compat.GAME)),
            mod = tostring(hasSet(mgr, Compat.MOD_ID)) })
        return nil
    end
    local added, kept, missing = 0, 0, 0
    for _, t in ipairs(Compat.tiles()) do
        local col, row = Compat.cell(t.index)
        local own = mgr:getGeometry(Compat.MOD_ID, t.tileset, col, row)
        if not present(own) then
            missing = missing + 1
        elseif present(mgr:getGeometry(Compat.GAME, t.tileset, col, row)) then
            kept = kept + 1
        else
            mgr:copyGeometry(Compat.GAME, t.tileset, col, row, own)
            added = added + 1
        end
    end
    Util.log("TILEGEOMETRY", { added = added, kept = kept, missing = missing })
    return added
end

-- For checks: the registered tiles the game set still lacks (empty when all are there), and whether it has the V2L
-- generator's tile (it must not).
function Compat.status()
    local mgr = Compat.manager()
    if not mgr or not hasSet(mgr, Compat.GAME) then return nil end
    local lacking = {}
    for _, t in ipairs(Compat.tiles()) do
        local col, row = Compat.cell(t.index)
        if not present(mgr:getGeometry(Compat.GAME, t.tileset, col, row)) then
            lacking[#lacking + 1] = t.tileset .. "_" .. t.index
        end
    end
    local v2l = present(mgr:getGeometry(Compat.GAME, sheet(string.gsub(Charging.V2L_SPRITE, "%d+$", "")), 0, 0))
    return lacking, v2l
end

Events.OnGameBoot.Add(Util.guard("tileGeometryCompat", Compat.register))

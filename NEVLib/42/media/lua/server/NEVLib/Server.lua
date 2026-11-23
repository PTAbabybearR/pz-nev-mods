-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: server side of player actions in multiplayer (see NEVLib/Net).
require "NEVLib/Util"
require "NEVLib/Net"
require "NEVLib/Parts"
require "NEVLib/Armor"
require "NEVLib/V2L"
require "NEVLib/FastChargers"
require "NEVLib/ChargeGun"
require "BuildingObjects/ISDestroyCursor"

-- core: one bad command must not switch off every later one (REVIEW 3.1-5 / 3.3-15)
Events.OnClientCommand.Add(NEVLib.Util.guardKeep("clientCommand", NEVLib.Net.onClientCommand))

-- Dedicated / hosting server: the 1-minute part-update kick (REVIEW 3.2-8) over the loaded NEVs, once per minute
-- whatever the number of players (#253: 1.3.1 scanned squares around every online player). Single player runs the
-- client's (no isServer()).
local function kickAll()
    if not (isServer and isServer()) then return end
    NEVLib.Parts.kickTracked()
end
if isServer() then   -- #327: registered only where it works
    Events.EveryOneMinute.Add(NEVLib.Util.guard("serverKick", kickAll))
end
NEVLib.ServerKick = kickAll   -- tests

-- Armour (PARTS-DESIGN 6.3, #174): the armoured cars are checked every Armor.SWEEP_MS of real time; it runs on the
-- server and in single player (Armor.serverSide), never on a multiplayer client - so not registered there (#327; a
-- client loads server/ after it knows it is one, GameLoadingState reads GameClient.client before LoadDirBase("server")).
if not isClient() then
    Events.OnTick.Add(NEVLib.Util.guardKeep("armorSweep", NEVLib.Armor.sweep))
end

-- Vehicle-to-load (#180, v2l-design 3.3 / 3.10), server and single player: every tick the powering cars' buildings are
-- kept clear of vanilla's generator toxicity, and a generator tile loaded without its car is removed a few ticks later.
-- MapObjects is the Java class vanilla's server/Map/MapObjects files use; its callback gets the loaded object. It
-- matches the sprite's name, or the spriteName field when the sprite has none (loadGridSquare:176 in 42.21 and 42.22): our tile while
-- the mod is loaded, V2L.SHELL for a generator saved without the mod (3.10.1 (7)). An object matches one of the two.
if not isClient() then
    Events.OnTick.Add(NEVLib.Util.guardKeep("v2lTick", NEVLib.V2L.onTick))
    if MapObjects and MapObjects.OnLoadWithSprite then
        local onLoad = NEVLib.Util.guardKeep("v2lLoad", NEVLib.V2L.onLoadGenerator)
        MapObjects.OnLoadWithSprite(NEVLib.V2L.SPRITE, onLoad, 5)
        MapObjects.OnLoadWithSprite(NEVLib.V2L.SHELL, onLoad, 5)
    end
end

-- DC fast chargers at the gas stations (#316, dc-fast-charger-design.md 5), server and single player: a vanilla pump
-- loading queues its station, OnTick places the chargers once their squares are loaded. Vanilla's MapObjects Lua
-- files register on the server only (isClient() returns there); so do the pump callback and OnTick here. The shell
-- callback below is the exception. The sledgehammer cursor refuses them on every side.
if not isClient() then
    Events.OnTick.Add(NEVLib.Util.guardKeep("fastChargerTick", NEVLib.FastChargers.onTick))
    if MapObjects and MapObjects.OnLoadWithSprite then
        MapObjects.OnLoadWithSprite(NEVLib.FastChargers.PUMP_SPRITES,
            NEVLib.Util.guardKeep("fastChargerPump", NEVLib.FastChargers.onLoadPump), 5)
    end
end
-- #402 (charge-gun-design.md 7.4): a home charger saved in single player while it looked "charging" loads as its
-- standby tile again. Server side only: a server and its saves only ever hold the standby tile (the look is each
-- client's own, ChargeLook), so a multiplayer client gets standby tiles from it and the callback would never fire there.
if not isClient() and MapObjects and MapObjects.OnLoadWithSprite then
    MapObjects.OnLoadWithSprite(NEVLib.ChargeGun.CHARGING_NAMES,
        NEVLib.Util.guardKeep("chargerChargingLoad", NEVLib.ChargeGun.onLoadCharging), 5)
end
-- A charger saved without the mod: its tile back by the shell name in its spriteName field (design 13.6 (3)) - on
-- every side, a multiplayer client too (design 13.6 ②', live 11-16). A server sends a chunk it has not loaded yet
-- straight from its file (42.22 PlayerDownloadServer.sendArray: SafeRead), and a client may read its own cached copy
-- (NotRequired), so the first client at a station gets the shell while the server puts the tile back in memory only
-- and never sends it again. MapObjects.loadGridSquare itself runs on a client's chunk loads as well (IsoChunk
-- doLoadGridsquare, no client check; vanilla's MapObjects Lua files return on a client by their own choice). The
-- callback changes only the local object (no packet, same index); a charger loaded with its tile is keyed by the
-- tile's name and never reaches it.
if MapObjects and MapObjects.OnLoadWithSprite then
    MapObjects.OnLoadWithSprite(NEVLib.FastChargers.SHELLS,
        NEVLib.Util.guardKeep("fastChargerShell", NEVLib.FastChargers.onLoadShell), 5)
end
NEVLib.FastChargers.wrapDestroyCursor()

-- #263: a dedicated server reads the translations before it loads the mods (GameServer.java:639 Translator.loadFiles,
-- :1355 loadMods) and never again, so a mod key's getText returns the key itself there. A vehicle key is named on
-- the side that makes it (BaseVehicle.keyNamerVehicle:9704: getText("IGUI_VehicleName" .. car)), in multiplayer the
-- server, and clients get the finished string: "Vehicle Key - IGUI_VehicleNameNEV_LiL6" for every car pack. Reload
-- them once the mods are in: OnGameBoot (GameServer.java:1428, after the Lua files, before any player joins). Vanilla's
-- debug menu reloads them the same way (ISDebugMenu.lua:283). Single player reads them after the mods already.
local function loadModTranslations()
    if not (isServer and isServer()) then return end
    Translator.loadFiles()
    NEVLib.Util.log("SERVER", { event = "translationsReloaded", check = getText("IGUI_NEV_PowerOn") })
end
Events.OnGameBoot.Add(NEVLib.Util.guard("serverTranslations", loadModTranslations))
NEVLib.ServerTranslations = loadModTranslations   -- tests

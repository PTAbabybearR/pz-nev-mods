-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: menus.
--  * in-vehicle radial menu (V): energy-mode submenu (EV / hybrid / fuel
--    priority, each greyed with the reason when the charge does not allow
--    it), fridge and camping slices, settings (exit: all
--    off). Power is instant on getting in / out, no slice.
--  * right-click outside a vehicle: start / stop charging; vehicle-to-load
--    (unlock once, start / stop)
--  * right-click a DC fast charger or a placed home charger: charge the
--    NEV next to it (a gas pump only refuels)
--  * portable power station: right-click the station itself (in
--    the inventory, or placed on the ground) -> charge it / give its energy to
--    the nearby NEV (like the home charger, not on the car)
-- Vanilla functions are wrapped, never replaced wholesale, so other mods that
-- wrap them too keep working.
require "NEVLib/Util"
require "Vehicles/ISUI/ISVehicleMenu"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Battery"
require "NEVLib/Charging"
require "NEVLib/Camping"
require "NEVLib/Fridge"
require "NEVLib/Net"
require "NEVLib/EnergyMode"
require "NEVLib/ChargeAction"
require "NEVLib/PowerStation"
require "NEVLib/PowerStationActions"
require "NEVLib/V2L"
require "NEVLib/DashInfo"
require "NEVLib/Screen"
require "NEVLib/ZeroGravity"
require "NEVLib/Socket"
require "NEVLib/Welcome"
require "NEVLib/Choices"
require "ISUI/ISModalDialog"

local Util, Registry, State, Battery, Charging, Camping, Fridge, Net =
    NEVLib.Util, NEVLib.Registry, NEVLib.State, NEVLib.Battery, NEVLib.Charging, NEVLib.Camping, NEVLib.Fridge, NEVLib.Net
local EnergyMode = NEVLib.EnergyMode
local PowerStation = NEVLib.PowerStation
local V2L = NEVLib.V2L
local DashInfo = NEVLib.DashInfo
local Menu = {}
NEVLib.Menu = Menu

local T = Util.text

local function tellBad(player, text)
    if text and HaloTextHelper then HaloTextHelper.addBadText(player, text) end
end

local REASON = {
    moving = "IGUI_NEV_Reason_Moving", lowCharge = "IGUI_NEV_Reason_LowCharge",
    noBattery = "IGUI_NEV_NoBattery", notSupported = "IGUI_NEV_Reason_NotSupported",
    noSource = "IGUI_NEV_Reason_NoSource", noPower = "IGUI_NEV_Reason_NoPower",
    full = "IGUI_NEV_Reason_Full", carOff = "IGUI_NEV_Reason_CarOff",
    motorBroken = "IGUI_NEV_MotorBroken", noCharge = "IGUI_NEV_NoCharge",
    needSoc20 = "IGUI_NEV_Reason_NeedSoc20", needSoc3 = "IGUI_NEV_Reason_NeedSoc3",
    stationEmpty = "IGUI_NEV_Reason_StationEmpty", noVehicle = "IGUI_NEV_Reason_NoVehicleNear",
    needPlaced = "IGUI_NEV_Reason_NeedPlaced", stationNoPower = "IGUI_NEV_Reason_StationNoPower",
    v2lSkill = "IGUI_NEV_Reason_V2LSkill", v2lNoItem = "IGUI_NEV_Reason_V2LNoItem",
    v2lLocked = "IGUI_NEV_Reason_V2LLocked", v2lUnlocked = "IGUI_NEV_Reason_V2LUnlocked",
    v2lCharging = "IGUI_NEV_Reason_V2LCharging", v2lOn = "IGUI_NEV_Reason_V2LOn", v2lOff = "IGUI_NEV_Reason_V2LOff",
    v2lNoSquare = "IGUI_NEV_Reason_V2LNoSquare", v2lPower = "IGUI_NEV_Reason_V2LPower", powerUnseen = "IGUI_NEV_Reason_PowerUnseen",
    sourceBusy = "IGUI_NEV_Reason_SourceBusy",
    cableBlocked = "IGUI_NEV_Reason_CableBlocked",   -- the menu checks the port with the same reach as the gun
    burnt = "IGUI_NEV_Reason_Burnt",
}
Menu.REASON = REASON

-- Text for a refusal reason; "portFar" names the side of the port. `station`: the source is a power station
-- ("sourceBusy" then names the station, not a charger).
function Menu.reasonText(vehicle, reason, station)
    if reason == "sourceBusy" and station then return T("IGUI_NEV_Reason_StationBusy") end
    if reason == "portFar" then
        local cfg = vehicle and Registry.get(vehicle)
        local side = cfg and cfg.chargePortSide
        if side then return T("IGUI_NEV_Reason_PortFar", T("IGUI_NEV_Side_" .. side)) end
        return T("IGUI_NEV_Reason_PortFarNoSide")
    end
    if reason == "v2lLowCharge" then
        return T("IGUI_NEV_Reason_V2LLowCharge", tostring(math.floor(V2L.cutoff() * 100 + 0.5)))
    end
    return REASON[reason] and T(REASON[reason]) or nil
end

function Menu.run(player, name, vehicle, args)
    local ok, reason = Net.run(name, vehicle, args, player)
    if ok == false and reason then tellBad(player, Menu.reasonText(vehicle, reason)) end
    return ok, reason
end

-- take the key out of the ignition - the dashboard badge and the radial slice. As vanilla's
-- dashboard click (ISVehicleDashboard:onClickKeys:556): nothing while paused, back to normal speed when fast-forwarding,
-- then vanilla's client call setKeysInIgnition(false) (BaseVehicle:7808: the key back into the driver's inventory or
-- key ring; in MP it also sends vanilla's "removeKeyFromIgnition", VehicleCommands:186). Not the server command alone:
-- BaseVehicle.removeKeyFromIgnition does nothing outside a server, so in SP the key would stay. No engine check:
-- vanilla's taking the key out is switching off, ours is not - the key is on the driver then and the car stays on.
-- Sound: vanilla's DashPanel:keySound (:200) plays the take-out sound only when "key in or engine running" changes;
-- a powered NEV has its engine running, so there nothing changes and nothing plays - we play it here then. Not when
-- the engine is off: keySound plays it itself (no double sound).
function Menu.takeKey(player, vehicle)
    if not DashInfo.canTakeKey(vehicle, player) then return false end
    if getGameSpeed() == 0 then return false end
    if getGameSpeed() > 1 then setGameSpeed(1) end
    vehicle:setKeysInIgnition(false)
    if vehicle:isEngineRunning() or vehicle:isStarting() then player:playSound("VehicleRemoveIgnitionKey") end
    return true
end

---------------------------------------------------------------------------
-- In-vehicle radial menu
---------------------------------------------------------------------------

local MODE_TEXT = { ev = "IGUI_NEV_Mode_EV", hybrid = "IGUI_NEV_Mode_Hybrid", fuel = "IGUI_NEV_Mode_Fuel" }

local function icon(path) return getTexture(path) end
-- the fridge modes: vanilla's temperature icons for cool / heat, our own frozen F for freeze (same style)
local FRIDGE_MODE_ICON = { cool = "media/ui/vehicles/vehicle_temperatureCOLD.png",
                           freeze = "media/ui/vehicles/nev_temperatureFREEZE.png",   -- own icon
                           heat = "media/ui/vehicles/vehicle_temperatureHOT.png" }

function Menu.addRadialSlices(menu, player, vehicle)
    local cfg = Registry.get(vehicle)
    local st = State.get(vehicle)
    -- drop vanilla start / stop engine (no ignition on an NEV: getting in
    -- powers on, the last one out powers off), and
    -- call hotwiring "hack the car computer" ("hotwire" is out of character for an EV)
    local keep = {}
    local changed = false
    local hotwireSkill = getText("ContextMenu_VehicleHotwireSkill")
    for _, slice in ipairs(menu.slices) do
        local cmd = slice.command and slice.command[1]
        -- 原版给前排列出车上所有的屏；后排那块由后排的人自己开
        local otherScreen = cmd == ISVehicleMenu.onSignalDevice
            and slice.command[3] and slice.command[3]:getId() == NEVLib.Screen.REAR_PART_ID
        if cmd == ISVehicleMenu.onShutOff or cmd == ISVehicleMenu.onStartEngine or otherScreen then
            changed = true
        else
            if ISVehicleMenu.onHotwire and cmd == ISVehicleMenu.onHotwire then
                slice.text = T("IGUI_NEV_Hack")
                changed = true
            elseif slice.text == hotwireSkill then
                slice.text = T("IGUI_NEV_HackSkill")
                changed = true
            end
            keep[#keep + 1] = slice
        end
    end
    if changed then
        menu:clear()
        for _, slice in ipairs(keep) do
            local c = slice.command
            menu:addSlice(slice.text, slice.texture, c[1], c[2], c[3], c[4], c[5], c[6], c[7])
        end
    end
    -- The driver takes the key out of the ignition (the badge does the same; the only way
    -- for a gamepad, which cannot click the dashboard)
    if DashInfo.canTakeKey(vehicle, player) then
        menu:addSlice(T("IGUI_NEV_TakeKey"), icon("media/ui/NEVLib/key_ignition.png"), Menu.takeKey, player, vehicle)
    end
    if cfg.powertrain == "EREV" then
        -- opens the energy-mode submenu (a menu, not a slice that cycles)
        menu:addSlice(T("IGUI_NEV_ModeSlice", T(MODE_TEXT[st.mode] or MODE_TEXT.ev)),
            icon("media/ui/NEVLib/rex.png"), Menu.showModeMenu, player, vehicle)
    end
    if Fridge.part(vehicle) then
        local on = Fridge.isOn(Fridge.part(vehicle))
        menu:addSlice(T(on and "IGUI_NEV_FridgeOff" or "IGUI_NEV_FridgeOn"),
            icon("media/ui/vehicles/vehicle_temperatureCOLD.png"), Menu.run, player, "toggleFridge", vehicle)
        -- cool / freeze / heat: a submenu, as the energy modes
        menu:addSlice(T("IGUI_NEV_FridgeModeSlice", T("IGUI_NEV_FridgeMode_" .. Fridge.mode(Fridge.part(vehicle)))),
            icon(FRIDGE_MODE_ICON[Fridge.mode(Fridge.part(vehicle))]), Menu.showFridgeModeMenu, player, vehicle)
    end
    if cfg.camping then
        local blocker = (not st.camping) and Camping.cannotStart(vehicle) or nil
        local text = T(st.camping and "IGUI_NEV_CampingOff" or "IGUI_NEV_CampingOn")
        if blocker then text = text .. "\n(" .. T(REASON[blocker] or "IGUI_NEV_Reason_NotSupported") .. ")" end
        -- The slice names the mode to switch to, with that mode's icon
        menu:addSlice(text, icon(st.camping and "media/ui/NEVLib/driving.png" or "media/ui/NEVLib/camping.png"),
            Menu.run, player, "toggleCamping", vehicle)
    end
    Menu.addRearScreenSlice(menu, player, vehicle)
    Menu.addZeroGravitySlice(menu, player, vehicle)
    -- vehicle settings submenu
    menu:addSlice(T("IGUI_NEV_Settings"), icon("media/ui/NEVLib/settings.png"), Menu.showSettingsMenu, player, vehicle)
end

-- 零重力座椅：只对自己坐的这个座位
function Menu.addZeroGravitySlice(menu, player, vehicle)
    local ZeroGravity = NEVLib.ZeroGravity
    if not ZeroGravity.seatOf(vehicle, player) then return end
    local on = ZeroGravity.isOn(vehicle, player)
    local text = T(on and "IGUI_NEV_ZeroGravityOn" or "IGUI_NEV_ZeroGravityOff")
    local tex = icon("media/ui/vehicles/vehicle_changeseats.png")
    local why = not on and ZeroGravity.blocker(vehicle)
    if why then
        menu:addSlice(text .. "\n(" .. Menu.reasonText(vehicle, why) .. ")", tex)
    else
        menu:addSlice(text, tex, Menu.run, player, "toggleZeroGravity", vehicle)
    end
end

-- 窗口标题原版取屏幕物品的名字，前后两块是同一种物品，分不清开的是哪块
function Menu.openRearScreen(player, part)
    ISRadioWindow.activate(player, part).title = T("IGUI_NEV_RearScreen")
end

-- 后排娱乐屏：原版只让前排操作车上的屏，后排三个座位的这一项由我们加
function Menu.addRearScreenSlice(menu, player, vehicle)
    local seat = vehicle:getSeat(player)
    if seat <= 1 then return end
    local id = NEVLib.Screen.partIdFor(vehicle, seat)
    local part = id and vehicle:getPartById(id)
    if not part or not part:getInventoryItem() or not part:getDeviceData() then return end
    local text, tex = T("IGUI_NEV_RearScreen"), icon("media/ui/vehicles/vehicle_speakersON.png")
    if Battery.isPowered(vehicle) then
        menu:addSlice(text, tex, Menu.openRearScreen, player, part)
    else
        menu:addSlice(text .. "\n(" .. T("IGUI_NEV_Reason_CarOff") .. ")", tex)
    end
end

-- Submenus: the same radial menu refilled. The vanilla menu closes before it
-- runs a slice command (ISRadialMenu:onMouseDown), so it is shown again here
-- the way ISVehicleMenu.showRadialMenu shows it.
local MODE_ICON = { ev = "media/ui/NEVLib/mode_ev.png", hybrid = "media/ui/NEVLib/mode_hybrid.png", fuel = "media/ui/NEVLib/mode_fuel.png" }

local function showAgain(player, fill)
    local num = player:getPlayerNum()
    local menu = getPlayerRadialMenu(num)
    fill(menu)
    menu:setX(getPlayerScreenLeft(num) + getPlayerScreenWidth(num) / 2 - menu:getWidth() / 2)
    menu:setY(getPlayerScreenTop(num) + getPlayerScreenHeight(num) / 2 - menu:getHeight() / 2)
    menu:addToUIManager()
    if JoypadState and JoypadState.players[num + 1] then
        menu:setHideWhenButtonReleased(Joypad.DPadUp)
        setJoypadFocus(num, menu)
    end
end

-- "Back": vanilla showRadialMenu is a toggle and, within the click that
-- closed the menu, still sees it as visible -> it would just close it.
-- Rebuild the main menu with the toggle check bypassed.
Menu.backToMain = Util.guard("radialBack", function(player)
    local menu = getPlayerRadialMenu(player:getPlayerNum())
    local own = rawget(menu, "isReallyVisible")
    menu.isReallyVisible = function() return false end
    local ok, err = pcall(ISVehicleMenu.showRadialMenu, player)
    menu.isReallyVisible = own
    if not ok then error(err) end
end)

-- Energy modes: the three modes; the ones the charge does not allow are
-- listed but inert, with the reason.
function Menu.fillModeMenu(menu, player, vehicle)
    local st = State.get(vehicle)
    local soc = Battery.getSoc(vehicle)
    menu:clear()
    for _, mode in ipairs(EnergyMode.ORDER) do
        local label = T(MODE_TEXT[mode])
        if st.mode == mode then label = T("IGUI_NEV_ModeCurrent", label) end
        local ok, why = EnergyMode.allowed(mode, soc)
        if ok then
            menu:addSlice(label, icon(MODE_ICON[mode]), Menu.run, player, "setMode", vehicle, { mode = mode })
        else
            menu:addSlice(label .. "\n(" .. T(REASON[why] or "IGUI_NEV_Reason_NotSupported") .. ")", icon(MODE_ICON[mode]))
        end
    end
    menu:addSlice(T("IGUI_NEV_Back"), icon("media/ui/NEVLib/arrow_left.png"), Menu.backToMain, player)
end

Menu.showModeMenu = Util.guard("modeMenu", function(player, vehicle)
    if not vehicle or player:getVehicle() ~= vehicle then return end
    showAgain(player, function(menu) Menu.fillModeMenu(menu, player, vehicle) end)
end)

-- Fridge modes: one slice per mode, the current one marked, back.
function Menu.fillFridgeModeMenu(menu, player, vehicle)
    local current = Fridge.mode(Fridge.part(vehicle))
    menu:clear()
    for _, mode in ipairs(Fridge.MODES) do
        local label = T("IGUI_NEV_FridgeMode_" .. mode)
        if mode == current then label = T("IGUI_NEV_ModeCurrent", label) end
        menu:addSlice(label, icon(FRIDGE_MODE_ICON[mode]), Menu.run, player, "setFridgeMode", vehicle, { mode = mode })
    end
    menu:addSlice(T("IGUI_NEV_Back"), icon("media/ui/NEVLib/arrow_left.png"), Menu.backToMain, player)
end

Menu.showFridgeModeMenu = Util.guard("fridgeModeMenu", function(player, vehicle)
    if not vehicle or player:getVehicle() ~= vehicle then return end
    showAgain(player, function(menu) Menu.fillFridgeModeMenu(menu, player, vehicle) end)
end)

-- The settings with more than two choices (NEVLib/Choices) open the same list as the dashboard's buttons
-- (NEVLib/ChoiceList needs this file, so looked up when run)
Menu.openChoice = Util.guard("choiceList", function(player, vehicle, id)
    NEVLib.ChoiceList.open(player, vehicle, id, function() Menu.showSettingsMenu(player, vehicle) end)
end)

-- Vehicle settings: per-vehicle switches.
function Menu.fillSettingsMenu(menu, player, vehicle)
    local st = State.get(vehicle)
    menu:clear()
    menu:addSlice(T(st.exitAllOff and "IGUI_NEV_SettingExitAllOffOn" or "IGUI_NEV_SettingExitAllOffOff"),
        icon("media/ui/NEVLib/fridge.png"), Menu.runAndReopen, player, "toggleExitAllOff", vehicle)
    -- vanilla's headlight icons, on / off as the setting is
    menu:addSlice(T(st.keepLights and "IGUI_NEV_SettingKeepLightsOn" or "IGUI_NEV_SettingKeepLightsOff"),
        icon(st.keepLights and "media/ui/vehicles/vehicle_lightsON.png" or "media/ui/vehicles/vehicle_lightsOFF.png"),
        Menu.runAndReopen, player, "toggleKeepLights", vehicle)
    for _, c in ipairs(NEVLib.Choices.list) do
        local current = c.current(vehicle)
        menu:addSlice(T(c.title) .. "\n" .. NEVLib.Choices.label(c, current), icon(c.wheel[current == c.off and 2 or 1]), Menu.openChoice, player, vehicle, c.id)
    end
    if Registry.get(vehicle).welcome then
        menu:addSlice(T(NEVLib.Welcome.enabled(vehicle) and "IGUI_NEV_SettingWelcomeOn" or "IGUI_NEV_SettingWelcomeOff"),
            icon("media/ui/NEVLib/key.png"), Menu.runAndReopen, player, "toggleWelcome", vehicle)
    end
    menu:addSlice(T("IGUI_NEV_Back"), icon("media/ui/NEVLib/arrow_left.png"), Menu.backToMain, player)
end

Menu.showSettingsMenu = Util.guard("settingsMenu", function(player, vehicle)
    if not vehicle or player:getVehicle() ~= vehicle then return end
    showAgain(player, function(menu) Menu.fillSettingsMenu(menu, player, vehicle) end)
end)

-- A switch in the settings menu: toggle, then show the settings again so
-- the new value is visible.
function Menu.runAndReopen(player, name, vehicle)
    Menu.run(player, name, vehicle)
    Menu.showSettingsMenu(player, vehicle)
end

local origRadial = ISVehicleMenu.showRadialMenu
local radialGuarded = Util.guard("radialMenu", function(player)
    local vehicle = player:getVehicle()
    if not vehicle or not Registry.isNEV(vehicle) then return end
    local menu = getPlayerRadialMenu(player:getPlayerNum())
    -- the vanilla function closes the menu (and leaves it empty) when it was open
    if #menu.slices == 0 then return end
    Menu.addRadialSlices(menu, player, vehicle)
end)
function ISVehicleMenu.showRadialMenu(player)
    origRadial(player)
    radialGuarded(player)
end

-- Key bindings and other mods (e.g. AutoDrive) call these. NEVs have no
-- ignition: "start" just runs the normal automatic power-on
-- (getting in already did it), "shut off" does nothing - there is no manual power-off.
local origStart, origShutOff = ISVehicleMenu.onStartEngine, ISVehicleMenu.onShutOff
function ISVehicleMenu.onStartEngine(player)
    local vehicle = player:getVehicle()
    if vehicle and Registry.isNEV(vehicle) then
        Menu.run(player, "powerOn", vehicle)
        return
    end
    return origStart(player)
end
function ISVehicleMenu.onShutOff(player)
    local vehicle = player:getVehicle()
    if vehicle and Registry.isNEV(vehicle) then return end
    return origShutOff(player)
end

---------------------------------------------------------------------------
-- Charging options
---------------------------------------------------------------------------

-- Finds a charging source near the vehicle: { kind, obj }.
function Menu.sourcesNear(vehicle)
    local list = {}
    local fast = Charging.findSourceFor(vehicle, "fast")
    if fast then list[#list + 1] = { kind = "fast", obj = fast } end
    local charger = Charging.findSourceFor(vehicle, "slow")
    if charger then list[#list + 1] = { kind = "slow", obj = charger } end
    return list
end

-- Walk to a vehicle area the way vanilla refuelling does. Standing in it
-- already -> no walk: the vanilla path-find to the area one stands in fails
-- and clears the whole queue, so nothing would happen at all. A
-- walk that fails says so, like vanilla's "no way to the fuel tank inlet"
-- (ISVehiclePartMenu.onPumpGasolinePathFail).
function Menu.walkToArea(player, vehicle, area)
    if vehicle:isInArea(area, player) then return false end
    local action = ISPathFindAction:pathToVehicleArea(player, vehicle, area)
    if action.setOnFail then action:setOnFail(Menu.onWalkToAreaFail, player) end
    ISTimedActionQueue.add(action)
    return true
end

function Menu.onWalkToAreaFail(player)
    if HaloTextHelper and HaloTextHelper.addBadText then
        HaloTextHelper.addBadText(player, T("IGUI_NEV_NoWayToPort"))
    end
end

-- Start charging: get out, walk to the charger, take the
-- gun (a short action), walk to the charging port area, plug in (NEVConnectChargerAction), then start. Whether each
-- walk is needed is decided when its turn comes (NEVApproachAction), not now: the character may still be in
-- the car, or stand at the port now and at the charger later. Models without a port area start right away.
function Menu.beginCharge(player, vehicle, args)
    local cfg = Registry.get(vehicle)
    local area = cfg and cfg.chargePortArea
    if not area or not vehicle:getAreaCenter(area) or not ISPathFindAction then
        return Menu.run(player, "startCharge", vehicle, args)
    end
    if player:getVehicle() then ISVehicleMenu.onExit(player) end
    ISTimedActionQueue.add(NEVApproachAction:new(player, "charger", vehicle, area, args.x, args.y, args.z))
    ISTimedActionQueue.add(NEVTakeGunAction:new(player, args.kind, args.x, args.y, args.z))
    ISTimedActionQueue.add(NEVApproachAction:new(player, "port", vehicle, area))
    -- a network timed action: it starts the charge itself (complete(), on the
    -- server in multiplayer), so it carries the source square, not a callback
    ISTimedActionQueue.add(NEVConnectChargerAction:new(player, vehicle, area, args.kind, args.x, args.y, args.z))
    return true
end

function Menu.addChargeOptions(context, player, vehicle, sources)
    if Charging.isCharging(vehicle) then
        context:addOption(T("ContextMenu_NEV_StopCharge"), player, Menu.run, "stopCharge", vehicle)
        return
    end
    for _, src in ipairs(sources) do
        local sq = src.obj:getSquare()
        local label = T(src.kind == "fast" and "ContextMenu_NEV_FastCharge" or "ContextMenu_NEV_SlowCharge")
        local option = context:addOption(label, player, Menu.beginCharge, vehicle,
            { kind = src.kind, x = sq:getX(), y = sq:getY(), z = sq:getZ() })
        local why = Charging.cannotStart(vehicle, src.kind, src.obj)
        if why then
            option.notAvailable = true
            local tip = ISToolTip:new()
            tip:initialise()
            tip.description = Menu.reasonText(vehicle, why) or T("IGUI_NEV_Reason_NotSupported")
            option.toolTip = tip
        end
    end
end

local function greyOut(option, vehicle, why, station)
    option.notAvailable = true
    local tip = ISToolTip:new()
    tip:initialise()
    tip.description = Menu.reasonText(vehicle, why, station) or T("IGUI_NEV_Reason_NotSupported")
    option.toolTip = tip
end

-- Portable power station -> car: walk to the charging port like
-- plugging in a charger, then empty the station into the battery. worldObj:
-- the station placed on the ground (nil when carried).
function Menu.giveFromStation(player, vehicle, item, worldObj)
    local cfg = Registry.get(vehicle)
    local area = cfg and cfg.chargePortArea
    if not area or not vehicle:getAreaCenter(area) or not ISPathFindAction then area = nil end
    if player:getVehicle() then ISVehicleMenu.onExit(player) end
    if area then Menu.walkToArea(player, vehicle, area) end
    ISTimedActionQueue.add(NEVPowerStationToCarAction:new(player, vehicle, area, item, worldObj))
    return true
end

-- "Charge the nearby NEV from it": the nearest NEV around the station (carried:
-- around the player); a placed station must be within its reach of the car's
-- charging port (STATION_PORT_RANGE).
function Menu.addStationGiveOption(context, player, item, worldObj)
    local sq = worldObj and worldObj:getSquare() or player:getCurrentSquare()
    local vehicle = Menu.nearestNEV(sq:getX(), sq:getY(), sq:getZ(), Charging.START_RANGE, worldObj and sq or nil, "station")
    local option = context:addOption(T("ContextMenu_NEV_PowerStationToCar", string.format("%.1f", PowerStation.kwh(item))),
        player, Menu.giveFromStation, vehicle, item, worldObj)
    local why
    if not vehicle then
        why = "noVehicle"
    else
        why = PowerStation.cannotGive(item, vehicle)
        if not why and worldObj and not Charging.portReaches(vehicle, sq, "station") then why = "portFar" end
        -- one station, one car
        if not why and PowerStation.busyFor(item, vehicle, sq) then why = "sourceBusy" end
    end
    if why then greyOut(option, vehicle, why, true) end
end

-- The car's own menus offer the station too, not only the station's. The station used: the fullest one the player
-- carries (bags included) or one placed where the car's charging port reaches (a station's reach).
function Menu.stationFor(player, vehicle)
    local best, bestKwh, bestObj = nil, -1, nil
    local inv = player and player:getInventory()
    local list = inv and inv.getAllTypeRecurse and inv:getAllTypeRecurse(PowerStation.ITEM)
    for i = 0, (list and list:size() or 0) - 1 do
        local it = list:get(i)
        local k = PowerStation.kwh(it)
        if k > bestKwh then best, bestKwh, bestObj = it, k, nil end
    end
    local cell = getCell()
    local x, y, z = math.floor(vehicle:getX()), math.floor(vehicle:getY()), math.floor(vehicle:getZ())
    local r = Charging.START_RANGE
    for dy = -r, r do
        for dx = -r, r do
            local sq = cell and cell:getGridSquare(x + dx, y + dy, z)
            local objs = sq and sq.getWorldObjects and sq:getWorldObjects()
            for i = 0, (objs and objs:size() or 0) - 1 do
                local o = objs:get(i)
                local it = o:getItem()
                if PowerStation.isStation(it) and Charging.portReaches(vehicle, sq, "station") then
                    local k = PowerStation.kwh(it)
                    if k > bestKwh then best, bestKwh, bestObj = it, k, o end
                end
            end
        end
    end
    return best, bestObj
end

-- "Charge from the power station (x kWh)" on the car; nothing when there is no station at all.
function Menu.addCarStationOption(context, player, vehicle)
    local item, worldObj = Menu.stationFor(player, vehicle)
    if not item then return nil end
    local option = context:addOption(T("ContextMenu_NEV_CarFromStation", string.format("%.1f", PowerStation.kwh(item))),
        player, Menu.giveFromStation, vehicle, item, worldObj)
    local why = PowerStation.cannotGive(item, vehicle)
    -- one station, one car
    if not why and PowerStation.busyFor(item, vehicle, worldObj and worldObj:getSquare() or player:getCurrentSquare()) then
        why = "sourceBusy"
    end
    if why then greyOut(option, vehicle, why, true) end
    return option
end

-- Charge a placed station (only on the ground, like the
-- vanilla car battery charger): walk next to it, then the charge action.
function Menu.chargeStation(player, item, worldObj)
    if luautils.walkAdj(player, worldObj:getSquare(), false) then
        ISTimedActionQueue.add(NEVPowerStationChargeAction:new(player, item, worldObj))
    end
end

local function chargeLabel(item)
    return T("ContextMenu_NEV_PowerStationCharge", string.format("%.1f", PowerStation.kwh(item)),
        tostring(PowerStation.CAPACITY_KWH))
end

-- Carried: charging is shown greyed ("place it on the ground first"), giving works.
function Menu.addStationInventoryOption(context, player, item)
    local option = context:addOption(chargeLabel(item), player, nil)
    greyOut(option, nil, "needPlaced")
    Menu.addStationGiveOption(context, player, item, nil)
end

-- Placed on the ground: charge it here, or give its energy to the nearby NEV.
function Menu.addStationWorldOptions(context, player, worldObj)
    local item = worldObj:getItem()
    local option = context:addOption(chargeLabel(item), player, Menu.chargeStation, item, worldObj)
    local why = PowerStation.cannotCharge(item, worldObj:getSquare())
    if why then greyOut(option, nil, why) end
    Menu.addStationGiveOption(context, player, item, worldObj)
end

-- 车内插座：坐在带插座的车里，给身上的干电池和普通车电瓶充电
function Menu.chargeFromSocket(player, vehicle, item)
    ISTimedActionQueue.add(NEVSocketChargeAction:new(player, vehicle, item))
end

function Menu.addSocketOption(context, player, item)
    local Socket = NEVLib.Socket
    local vehicle = player:getVehicle()
    local cfg = vehicle and Registry.get(vehicle)
    if not cfg or not cfg.socket or not Socket.kind(item) or not PowerStation.carriedBy(player, item) then return end
    local option = context:addOption(T("ContextMenu_NEV_SocketCharge", tostring(math.floor(Socket.reach(vehicle, item) * 100 + 0.5))),
        player, Menu.chargeFromSocket, vehicle, item)
    local why = Socket.blocker(player, vehicle, item)
    if why then greyOut(option, vehicle, why) end
end

local function onInventoryMenu(playerNum, context, items)
    local player = getSpecificPlayer(playerNum)
    local first = items[1]
    if type(first) == "table" and first.items then first = first.items[1] end
    if first then Menu.addSocketOption(context, player, first) end
    for _, v in ipairs(items) do
        local item = v
        if type(v) == "table" and v.items then item = v.items[1] end
        if PowerStation.isStation(item) and PowerStation.carriedBy(player, item) then
            Menu.addStationInventoryOption(context, player, item)
            return
        end
    end
end
Events.OnFillInventoryObjectContextMenu.Add(Util.guard("inventoryMenu", onInventoryMenu))

---------------------------------------------------------------------------
-- Vehicle-to-load on the car's outside menu: "unlock" until it is unlocked, shown only
-- with a generator in the car (a yes / no dialog: that generator is used up), then "start" or "stop (x % left, about y hours)". Greyed with the
-- reason; the last automatic stop is named under "start". The server checks everything again (Net).
---------------------------------------------------------------------------

local function tipOption(option, text)
    local tip = ISToolTip:new()
    tip:initialise()
    tip.description = text
    option.toolTip = tip
end

function Menu.onV2LUnlockConfirm(target, button, player, vehicle)
    if button and button.internal == "YES" then Menu.run(player, "v2lUnlock", vehicle) end
end

function Menu.askV2LUnlock(player, vehicle)
    local item = V2L.findGenerator(vehicle)
    local name = item and item:getDisplayName() or "?"
    -- two lines. Vanilla's CalcSize grows the box to the lines (one per newline)
    -- and the widest of them, so this is a floor.
    local w, h = 380, 150
    local sw, sh = getCore():getScreenWidth(), getCore():getScreenHeight()
    local dlg = ISModalDialog:new(sw / 2 - w / 2, sh / 2 - h / 2, w, h, T("IGUI_NEV_V2LUnlockConfirm", name), true, nil,
        Menu.onV2LUnlockConfirm, player:getPlayerNum(), player, vehicle)
    dlg:initialise()
    -- centre the size it really has (grown for its text it can be twice as wide and run off a small window)
    dlg:setX(math.max(0, sw / 2 - dlg:getWidth() / 2))
    dlg:setY(math.max(0, sh / 2 - dlg:getHeight() / 2))
    dlg:addToUIManager()
end

function Menu.addV2LOptions(context, player, vehicle)
    local st = State.get(vehicle)
    local d = st.v2l
    if not (d and d.unlocked) then
        -- nothing to unlock with: no menu at all
        local item = V2L.findGenerator(vehicle)
        if not item then return end
        local option = context:addOption(T("ContextMenu_NEV_V2LUnlock"), player, Menu.askV2LUnlock, vehicle)
        local why = V2L.cannotUnlock(vehicle, player)
        if why then
            greyOut(option, vehicle, why)
        else
            tipOption(option, T("IGUI_NEV_V2LUnlockTip", item:getDisplayName()))
        end
        return
    end
    local soc = Battery.getSoc(vehicle)
    local pct = tostring(math.floor(soc * 100 + 0.5))
    if d.on then
        local hours = V2L.hoursLeft(soc, Battery.capacityKWh(vehicle), V2L.cutoff(), d.kw)
        local label = hours and T("ContextMenu_NEV_V2LStop", pct, string.format("%.1f", hours))
            or T("ContextMenu_NEV_V2LStopShort", pct)
        context:addOption(label, player, Menu.run, "v2lStop", vehicle)
        return
    end
    local option = context:addOption(T("ContextMenu_NEV_V2LStart"), player, Menu.run, "v2lStart", vehicle)
    local why = V2L.cannotStart(vehicle)
    if why then
        greyOut(option, vehicle, why)
    else
        local text = T("IGUI_NEV_V2LStartTip", tostring(math.floor(V2L.cutoff() * 100 + 0.5)))
        if d.stop and d.stop ~= "manual" then
            text = text .. " <LINE> " .. T("IGUI_NEV_V2LLastStop", T("IGUI_NEV_V2LStop_" .. d.stop))
        end
        tipOption(option, text)
    end
end

local origOutside = ISVehicleMenu.FillMenuOutsideVehicle
-- Vanilla hands this the player NUMBER and looks the player up itself (ISVehicleMenu.lua:594-595);
-- our options need the player object (with the number, "start charging" from the car's menu throws in beginCharge and
-- the stop / failure messages break too).
local outsideGuarded = Util.guard("outsideMenu", function(playerNum, context, vehicle, test)
    if test or not vehicle or not Registry.isNEV(vehicle) then return end
    local player = type(playerNum) == "number" and getSpecificPlayer(playerNum) or playerNum
    if not player then return end
    Menu.addChargeOptions(context, player, vehicle, Menu.sourcesNear(vehicle))
    Menu.addCarStationOption(context, player, vehicle)
    Menu.addV2LOptions(context, player, vehicle)
end)
function ISVehicleMenu.FillMenuOutsideVehicle(player, context, vehicle, test)
    local r = origOutside(player, context, vehicle, test)
    outsideGuarded(player, context, vehicle, test)
    return r
end

-- Right-click a DC fast charger or a placed home charger: charge the nearest NEV.
-- With `sourceSq`, an NEV whose charging port reaches it wins over a nearer
-- one that does not (same rule as Charging.cannotStart). `kind`: Charging.portReaches' (a power station passes
-- "station": its reach is 2).
function Menu.nearestNEV(x, y, z, radius, sourceSq, kind)
    local cell = getCell()
    local best, bestD, bestReach = nil, 1e9, false
    for dy = -radius, radius do
        for dx = -radius, radius do
            local sq = cell:getGridSquare(math.floor(x) + dx, math.floor(y) + dy, z)
            local v = sq and sq:getVehicleContainer()
            if v and Registry.isNEV(v) then
                local d = Util.dist(x, y, v:getX(), v:getY())
                local reach = sourceSq ~= nil and Charging.portReaches(v, sourceSq, kind)
                if (reach and not bestReach) or (reach == bestReach and d < bestD) then
                    best, bestD, bestReach = v, d, reach
                end
            end
        end
    end
    return best
end

local function onWorldMenu(playerNum, context, worldObjects, test)
    if test then return end
    local player = getSpecificPlayer(playerNum)
    if not player or player:getVehicle() then return end
    local squares, seen = {}, {}
    for _, obj in ipairs(worldObjects) do
        local sq = obj:getSquare()
        if sq and not seen[sq] then
            seen[sq] = true
            squares[#squares + 1] = sq
        end
    end
    -- the car's invisible generator: vanilla's generator submenu goes, unless a vanilla generator
    -- stands in the clicked squares as well (vanilla shows one generator; the server refuses ours anyway)
    local ours, theirs = false, false
    for _, sq in ipairs(squares) do
        local g = sq:getGenerator()
        if g then
            if V2L.isOurs(g) then ours = true else theirs = true end
        end
    end
    if ours and not theirs then context:removeOptionByName(T("ContextMenu_Generator")) end
    local station = PowerStation.worldAt(squares)
    if station then Menu.addStationWorldOptions(context, player, station) end
    local source = Charging.sourceAt(squares)
    if not source then
        -- a burned-out charger (st16): one greyed "Start fast charging", found over the same
        -- clicked squares and neighbours; asked only when no working charger is there
        if Charging.burntAt(squares) then
            greyOut(context:addOption(T("ContextMenu_NEV_FastCharge"), nil, nil), nil, "burnt")
        end
        return
    end
    local sq = source.obj:getSquare()
    local vehicle = Menu.nearestNEV(sq:getX(), sq:getY(), sq:getZ(), Charging.START_RANGE, sq)
    if vehicle then
        Menu.addChargeOptions(context, player, vehicle, { source })
    elseif source.kind == "slow" then
        local option = context:addOption(T("ContextMenu_NEV_SlowCharge"), nil, nil)
        option.notAvailable = true
        local tip = ISToolTip:new()
        tip:initialise()
        tip.description = T("IGUI_NEV_Reason_NoVehicle")
        option.toolTip = tip
    end
end

Events.OnFillWorldObjectContextMenu.Add(Util.guard("worldMenu", onWorldMenu))

return Menu

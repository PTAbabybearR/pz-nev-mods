-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: charging indicator above charging vehicles near the player:
-- the dashboard's battery bar in small - plug icon, bar
-- with the flowing charge animation, percent and minutes left. Drawn above
-- the charge port when the model has one, else above the car. Hidden while
-- the player drives that car (the dashboard shows it there), and while the
-- 3D view mod Viewpoint is on. The same bar in blue for a car being refuelled (NEVLib/Refuel), below the charging one
-- when both show.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/State"
require "NEVLib/Battery"
require "NEVLib/DashInfo"
require "NEVLib/DashSkin"
require "NEVLib/Nearby"
require "NEVLib/Refuel"

local Util, Registry, State, Battery, DashInfo, Nearby, Refuel =
    NEVLib.Util, NEVLib.Registry, NEVLib.State, NEVLib.Battery, NEVLib.DashInfo, NEVLib.Nearby, NEVLib.Refuel
local ChargeUI = {}
NEVLib.ChargeUI = ChargeUI

ChargeUI.RADIUS = 20
ChargeUI.HEIGHT = 1.2       -- world z above the car
-- Size: clearly bigger than the vanilla action progress bar. Vanilla draws BuildBar_Bkg (32 x 8 px) times the "action
-- progress bar size" option 1..4 (zombie.ui.ActionProgressBar); ours follows the same
-- option at 3x the width and 1.75x the height, with a larger icon and font.
ChargeUI.VANILLA_W, ChargeUI.VANILLA_H = 32, 8
ChargeUI.WIDTH_FACTOR = 3
ChargeUI.HEIGHT_FACTOR = 1.75

function ChargeUI.optionScale()
    local core = getCore and getCore()
    local v = core and core:getOptionActionProgressBarSize() or 1
    return Util.clamp(tonumber(v) or 1, 1, 4)
end

-- { barW, barH, icon, pad, font } for an option scale
function ChargeUI.sizes(scale)
    local bh = math.floor(ChargeUI.VANILLA_H * ChargeUI.HEIGHT_FACTOR * scale + 0.5)
    return {
        barW = ChargeUI.VANILLA_W * ChargeUI.WIDTH_FACTOR * scale,
        barH = bh,
        icon = bh + 8 * scale,
        pad = 5 * scale,
        font = scale >= 2 and UIFont.Large or UIFont.Medium,
    }
end

local C = DashInfo.COLORS

-- Text after the bar: "72%  12 min" (minutes from DashInfo.charging), 充满后由桩供电时写「已充满·桩供电」; then whether it is held.
function ChargeUI.label(vehicle)
    local info = DashInfo.charging(vehicle)
    if not info then return nil end
    local soc = Battery.getSoc(vehicle)
    return string.format("%d%%  %s", math.floor(soc * 100 + 0.5),
        info.held and Util.text("IGUI_NEV_Held") or Util.text("IGUI_NEV_MinutesLeft", tostring(info.minutes))), info.held
end

-- World position to draw at: the charge port area's centre when the model
-- defines one (Registry chargePortArea, set by model packs), else the car.
function ChargeUI.anchor(vehicle)
    local cfg = Registry.get(vehicle)
    local area = cfg and cfg.chargePortArea
    if area then
        local c = vehicle:getAreaCenter(area)
        if c then return c:getX(), c:getY(), vehicle:getZ() end
    end
    return vehicle:getX(), vehicle:getY(), vehicle:getZ()
end

local tracked = {}

-- 3D view mod Viewpoint: its camera is not the isometric one isoToScreenX/Y projects with,
-- so the bar would sit at the top of the screen; it is not drawn while Viewpoint's view is on (first or third
-- person). Viewpoint's own Lua asks Viewpoint.Loot.viewOn() (a Java method). Only exactly true counts: no
-- Viewpoint, a missing field or any other value draws as before. An error is caught here - inside the
-- "chargeUI" guard it would switch the bar off for good, isometric view included - and logged as a WARN at
-- most once per WARN_EVERY_MS with a count, so an interface change in Viewpoint leaves a trace.
ChargeUI.WARN_EVERY_MS = 60000
ChargeUI.viewWarn = { count = 0, nextLog = 0 }
local function viewOn() return Viewpoint.Loot.viewOn() end
function ChargeUI.view3D()
    if Viewpoint == nil then return false end
    local ok, on = pcall(viewOn)
    if ok then return on == true end
    local w = ChargeUI.viewWarn
    w.count = w.count + 1
    local now = getTimestampMs and getTimestampMs() or 0
    if now >= w.nextLog then
        w.nextLog = now + ChargeUI.WARN_EVERY_MS
        Util.log("WARN", { where = "chargeUI.view3D", msg = tostring(on), count = w.count })
    end
    return false
end

local whiteTex, plugTex, fuelTex = nil, nil, nil
local function textures()
    if whiteTex == nil then whiteTex = getTexture("media/ui/NEVLib/white.png") or false end
    if plugTex == nil then plugTex = getTexture("media/ui/NEVLib/plug.png") or false end
    if fuelTex == nil then fuelTex = getTexture("media/ui/NEVLib/fuel.png") or false end
    return whiteTex or nil, plugTex or nil, fuelTex or nil
end

-- SpriteRenderer.render(Texture, x, y, w, h, r, g, b, a, Consumer): the
-- Consumer argument is required - there is no 9-argument overload ("No implementation found for function: render").
local function box(tex, x, y, w, h, c, a)
    getRenderer():render(tex, x, y, w, h, c.r, c.g, c.b, a or 1, nil)
end

-- The charging indicator centred on screen point (sx, sy); the refuelling one. Both return the height drawn, or nil.
function ChargeUI.drawAt(vehicle, sx, sy)
    local label, held = ChargeUI.label(vehicle)
    if not label then return end
    local soc = Util.clamp(Battery.getSoc(vehicle), 0, 1)
    local level = DashInfo.socLevel(soc)
    local _, plug = textures()
    return ChargeUI.drawBar(plug, soc, level == "ok" and C.ok or C[level], label, held and C.ok or C.charge, sx, sy, not held)
end

function ChargeUI.drawFuelAt(vehicle, sx, sy)
    local r = Refuel.of(vehicle)
    if not r or r.cap <= 0 then return end
    local frac = Util.clamp(r.litres / r.cap, 0, 1)
    local label = string.format("%d%%  %s", math.floor(frac * 100 + 0.5),
        Util.text("IGUI_NEV_Cockpit_Litres", string.format("%.1f", r.litres), string.format("%.0f", r.cap)))
    local _, _, fuel = textures()
    return ChargeUI.drawBar(fuel, frac, C.fuelBlue, label, C.fuelText, sx, sy, false)
end

-- One bar: icon, level, label; flowing = the light that walks the empty part.
function ChargeUI.drawBar(iconTex, soc, color, label, labelColor, sx, sy, flowing)
    local white = textures()
    if not white then return end
    local tm = getTextManager()
    local z = ChargeUI.sizes(ChargeUI.optionScale())
    local font = z.font
    local tw = tm:MeasureStringX(font, label)
    local th = tm:getFontHeight(font)
    local isz, bw, bh = z.icon, z.barW, z.barH
    local pad, gap = z.pad, z.pad
    local total = pad + isz + gap + bw + gap + tw + pad
    local h = math.max(isz, th) + pad * 2
    local x0, y0 = math.floor(sx - total / 2), math.floor(sy - h / 2)
    box(white, x0, y0, total, h, C.panel, 0.8)
    local x = x0 + pad
    if iconTex then box(iconTex, x, y0 + (h - isz) / 2, isz, isz, C.text) end
    x = x + isz + gap
    local by = y0 + (h - bh) / 2
    box(white, x, by, bw, bh, C.track)
    box(white, x, by, bw * soc, bh, color)
    if flowing and soc < 1 then
        local span = bw * (1 - soc)
        local blockW = math.max(3, math.min(span, bw * 0.15))
        local phase = (ChargeUI.clock % 1500) / 1500 -- kahlua-mod-ok: operands never negative
        box(white, x + bw * soc + (span - blockW) * phase, by, blockW, bh, C.charge, 0.75)
    end
    x = x + bw + gap
    tm:DrawString(font, x, y0 + (h - th) / 2, label, labelColor.r, labelColor.g, labelColor.b, 1)
    return h
end

-- animation clock (ms), advanced per drawn frame like vanilla UI animation
ChargeUI.clock = 0

local function draw()
    -- nothing charging around (the usual case): no Java call at all; the clock only moves the drawn animation
    local fuelling = Refuel.list()
    if tracked[1] == nil and fuelling[1] == nil then return end
    local player = getPlayer()
    if not player then return end
    -- before the clock: in 3D nothing is drawn and the animation does not move
    if ChargeUI.view3D() then return end
    local dt = UIManager and UIManager.getMillisSinceLastRender and UIManager.getMillisSinceLastRender() or 16
    if type(dt) ~= "number" or dt < 0 or dt > 1000 then dt = 16 end
    ChargeUI.clock = ChargeUI.clock + dt
    local num = player:getPlayerNum()
    local inside = player:getVehicle()
    local below = {}   -- vehicle -> the height of its charging bar
    for _, v in ipairs(tracked) do
        -- the driver sees the dashboard instead; passengers have no dashboard
        -- (vanilla shows it to the driver only), so they keep this bar
        local driving = v == inside and v:isDriver(player)
        if not driving and State.get(v).charge then
            local wx, wy, wz = ChargeUI.anchor(v)
            local sx = isoToScreenX(num, wx, wy, wz + ChargeUI.HEIGHT)
            local sy = isoToScreenY(num, wx, wy, wz + ChargeUI.HEIGHT)
            below[v] = ChargeUI.drawAt(v, sx, sy)
        end
    end
    local px, py, r = player:getX(), player:getY(), ChargeUI.RADIUS
    for _, v in ipairs(fuelling) do
        -- as above: the driver sees it on the screen, if the car's look shows it there
        local driving = v == inside and v:isDriver(player) and NEVLib.DashSkin.of(v).showsRefuel
        if not driving and math.abs(v:getX() - px) <= r and math.abs(v:getY() - py) <= r then
            local wx, wy, wz = ChargeUI.anchor(v)
            local sx = isoToScreenX(num, wx, wy, wz + ChargeUI.HEIGHT)
            local sy = isoToScreenY(num, wx, wy, wz + ChargeUI.HEIGHT)
            ChargeUI.drawFuelAt(v, sx, sy + (below[v] and below[v] + 4 or 0))
        end
    end
end

-- A charge started from the menu shows up immediately.
function ChargeUI.rescan() Nearby.rescan() end

local drawFn = Util.guard("chargeUI", draw)
local drawing = false

-- When neither kind of bar has anything to draw, there is no work for OnPostUIDraw.
-- Both scans notify this function; a menu-triggered charge rescan still shows its bar immediately.
local function syncDraw()
    local wanted = tracked[1] ~= nil or Refuel.list()[1] ~= nil
    if wanted == drawing then return end
    if wanted then Events.OnPostUIDraw.Add(drawFn) else Events.OnPostUIDraw.Remove(drawFn) end
    drawing = wanted
end

Refuel.onActivityChanged = syncDraw
syncDraw()

-- After every shared scan (NEVLib.Nearby): the charging NEVs
-- within RADIUS of the player.
Nearby.onScan(Util.guard("chargeUIScan", function(found, player, cfgOf, stateOf)  -- the draw is "chargeUI"
    local px, py = player:getX(), player:getY()
    local r = ChargeUI.RADIUS
    local list = {}
    for i = 1, #found do
        local v = found[i]
        -- charging first: most cars around are not, and their position costs two Java calls
        if stateOf(v).charge and math.abs(v:getX() - px) <= r and math.abs(v:getY() - py) <= r then
            list[#list + 1] = v
        end
    end
    tracked = list
    syncDraw()
end))

return ChargeUI

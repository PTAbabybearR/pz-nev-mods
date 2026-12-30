-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- Tesla Cybertruck: the centre screen, in the vanilla dashboard's place. Looks
-- only: what is shown and what a click does come from NEVLib/Cockpit and NEVLib/DashInfo. No head-up display (the
-- real car has none). Narrower at the top; beside its slanted edges the mouse is the game's (Screen.contains).
-- Two sizes (sandbox option DashSize): Screen, and Screen.small as large as the vanilla dashboard. One set of functions
-- draws both; what differs is in the table of each (g below, the panel's nevSkin): sizes are pixels, times L.s; pictures
-- and what goes with them are drawn K times their size. Art: ScreenArt.lua.
require "NEVLib/Util"
require "NEVLib/DashInfo"
require "NEVLib/Dashboard"
require "NEVLib/DashSkin"
require "NEVLib/Cockpit"
require "NEVLib/SkinDraw"
require "NEVLib/ChoiceList"

-- an older NEV Lib has no looks: the library's dashboard is shown
if not (NEVLib and NEVLib.DashSkin and NEVLib.Cockpit and NEVLib.Cockpit.chargeText and NEVLib.SkinDraw and NEVLib.ChoiceList) then return end

local Util, DashInfo, Dashboard, Cockpit, SkinDraw = NEVLib.Util, NEVLib.DashInfo, NEVLib.Dashboard, NEVLib.Cockpit, NEVLib.SkinDraw
local ART = require "NEV_Cybertruck/ScreenArt"
local D = SkinDraw.new("NEV_Cybertruck/screen", ART)
local round, width, text, pill, hit, blink, rgb = SkinDraw.round, SkinDraw.width, SkinDraw.text, SkinDraw.pill, SkinDraw.hit,
    SkinDraw.blink, SkinDraw.rgb
local image, icon, placed, digits, digitsWidth = D.image, D.icon, D.placed, D.digits, D.digitsWidth
local T = Util.text

local Screen = { trip = true }

Screen.MAX_SHARE = 0.4          -- of the player's screen height
Screen.PAINTS = { "stainless", "stealth_black", "dark_grey", "abyss_blue", "forest_green", "tactical_green", "crimson_red",
                  "copper_tint", "rose_gold", "ceramic_white", "slip_grey" }

-- The default size. The scene (road, car, zombies) counts from SX, SY.
Screen.W, Screen.H, Screen.K = 920, 240, 1
Screen.SLANT = 62               -- how much further in the top corners are
Screen.fit = SkinDraw.scaleDefault
Screen.SX, Screen.SY = 90, -5
Screen.GEARS = { x = 20, y = 32, step = 25, h = 19 }
Screen.HEAD = { x = 128, y = 28, size = 16, vy = 63, vh = 38, uy = 75, usize = 17, gap = 7, hit = { 40, 150, 46 },
                charging = "IGUI_NEV_Cockpit_Charging", camping = "IGUI_NEV_Cockpit_Camping",
                sy = 45, sh = 50, ky = 63, ksize = 17, cy = 37, ch = 24, csize = 15 }
Screen.BAT = { rear = 83, side = 95, tw = 8, th = 10, x = 15.5, step = 5.6, w = 10, h = 15, px = 87, ph = 17, hw = 116,
               rx = 16, ry = 36.5, rh = 21, rsize = 15, unit = "IGUI_NEV_Cockpit_KmRange", rmax = 94 }
Screen.TYRES = { h = 16.5, { 364, 94 }, { 559, 94 }, { 278, 152 }, { 644, 152 } }     -- driving, Cockpit.TYRES order
Screen.WHEELS = { y = 178, h = 14.5, w = 36 }                                         -- standing: below the wheels
-- Standing: the car's place and size, and its labels { x, y, height, widest } each; smaller and lower below a tip
Screen.SIDE = { x = 266, y = 53, k = 1, labels = { { 316, 29, 50, 148 }, { 484, 9, 58, 80 }, { 574, 25, 54, 108 } } }
Screen.SIDE_TIP = { x = 306, y = 81, k = 86 / 114, labels = { { 344, 55, 42, 112 }, { 470, 41, 46, 60 }, { 538, 51, 46, 108 } } }
Screen.LABEL = { x = 7, name = 6, nsize = 14.5, state = 24, ssize = 17 }
Screen.TIP = { y = 8, h = 32, size = 18, pad = 53, icon = 23, isize = 18, text = 39, max = 260, left = 346 }
Screen.CHECK = { k = 1, y = 96, left = 84, right = 640, w = 196, size = 18 }
Screen.RIGHT = { x = 694, r = 842, y = 24, key = 19, clock = 17, temp = 15, snow = 13, top = 43, step = 29, size = 16,
                 ah = 14, asize = 14.5, km = 116, kwh = 139 }
Screen.DOCK = { x = 16, y = 190, k = 1.15 }

-- The small size: as wide as the vanilla dashboard. Left out for room, and where it still is: the buttons' names (their
-- tooltips), the temperature when it snows or the clock is long (the clock's tooltip).
local Small = setmetatable({}, { __index = Screen })
Screen.small = Small
Small.W, Small.H, Small.K = SkinDraw.SMALL_W, 150, 0.6
Small.SLANT = 37
Small.fit = SkinDraw.scaleSmall
Small.GEARS = { x = 11, y = 20, step = 23, h = 14 }
Small.HEAD = { x = 78, y = 17, size = 15, vy = 41, vh = 28, uy = 47, usize = 15, gap = 5, hit = { 27, 104, 30 },
               charging = "IGUI_NEV_Cockpit_ChargingShort", camping = "IGUI_NEV_Cockpit_CampingShort",
               sy = 30, sh = 36, ky = 40, ksize = 15, cy = 19, ch = 20, csize = 13, above = true }
Small.BAT = { rear = 58, side = 68, tw = 7, th = 9, x = 11, step = 4.6, w = 9, h = 13, px = 64, ph = 14, hw = 88,
              rx = 11, ry = 29, rh = 16, rsize = 15, unit = "IGUI_NEV_Cockpit_Km", rmax = 40 }
Small.TYRES = { h = 14, { 218, 56 }, { 335, 56 }, { 174, 94 }, { 379, 94 } }
Small.WHEELS = { y = 105, h = 13, w = 29 }
Small.SIDE = { x = 196, y = 40, k = 0.5, labels = { { 186, 6, 32, 64 }, { 258, 6, 32, 64 }, { 330, 6, 32, 64 } } }
Small.SIDE_TIP = { x = 218, y = 57, k = 0.36, labels = { { 186, 28, 28, 64 }, { 258, 28, 28, 64 }, { 330, 28, 28, 64 } } }
Small.LABEL = { x = 5, name = 8, nsize = 14, state = 23, ssize = 15 }
Small.TIP = { y = 3, h = 23, size = 15, pad = 40, icon = 16, isize = 15, text = 27, max = 176, left = 184 }
Small.CHECK = { k = 0.5, y = 56, left = 42, right = 360, w = 150, size = 15, rows = 4, title = 17, top = 40, step = 20, plain = true }
Small.RIGHT = { x = 404, r = 510, y = 18, key = 16, clock = 14, temp = 13, snow = 12, top = 35, step = 20, size = 13,
                ah = 13, asize = 13, km = 85, kwh = 103, short = true }
Small.DOCK = { x = 12, y = 116, k = 0 }

local C = {
    text = rgb("ffffff"), dim = rgb("969ca3"), soft = rgb("c5cad0"), button = rgb("a9afb5"), faint = rgb("6d747b"),
    off = rgb("4d5359"), ok = rgb("3ddc84"), warn = rgb("ffb02e"), crit = rgb("ff4b45"), blue = rgb("6ea0ff"),
    strip = rgb("5b7dff"), tail = rgb("ff3b30"), track = rgb("33373b"), black = rgb("030405"),
    regen = DashInfo.COLORS.regen, charge = DashInfo.COLORS.charge, hacked = DashInfo.COLORS.orange,
    tip = rgb("231a06"), tipEdge = rgb("8c641f"), tipCrit = rgb("2a0a0a"), tipCritEdge = rgb("8f2c2c"), edge = rgb("33373b"), line = rgb("1e2125"),
}
Screen.colors, Screen.radius = C, 0           -- for the panels that open beside it (NEVLib/ChoiceList)
local LEVEL = { ok = C.ok, warn = C.warn, crit = C.crit, none = C.crit }

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

function Screen.applyLayout(self)
    local g = self.nevSkin
    SkinDraw.place(self, g.fit(self.playerNum or 0, g.W, g.H, Screen.MAX_SHARE), g.W, g.H)
end

-- Where a panel of w x h pixels opens: above the screen's right end, where the slanted edge meets the top.
function Screen.popup(self, w, h)
    local L, num = self.nevLayout, self.playerNum or 0
    return L.x + L.W - self.nevSkin.SLANT * L.s - w, math.max(getPlayerScreenTop(num), L.y - 16 * L.s - h)
end

-- How far in from the panel's side the screen begins at height y.
local function edge(g, y) return g.SLANT * (1 - y / g.H) end

function Screen.contains(self, x, y)
    local L = self.nevLayout
    if not L then return true end
    local e = edge(self.nevSkin, y / L.s) * L.s
    return x >= e and x < L.W - e
end

-- A number in the screen's own digits, h high with its middle at cy (style "b" 50 high, "m" 24, "s" 16); in the game's
-- font when it holds a letter there is no picture of. align "center" / "right" about x. Returns the width.
local HEIGHT = { b = 50, m = 24, s = 16 }
local function number(self, s, str, x, cy, h, style, c, align)
    if not D.hasDigits(str, style) then return text(self, s, str, x, cy, h * 0.95, c, align) end
    local k = h / HEIGHT[style]
    local w = digitsWidth(str, style, k)
    if align == "center" then x = x - w / 2 elseif align == "right" then x = x - w end
    return digits(self, s, str, x, cy - h / 2, style, c, 1, false, k)
end

---------------------------------------------------------------------------
-- Left: gear, power, speed (or range / charging / camping), battery
---------------------------------------------------------------------------

function Screen.drawGears(self, s, r)
    local gear = DashInfo.gear(r.vehicle)
    local g, k = self.nevSkin, self.nevSkin.K
    for i, l in ipairs({ "P", "R", "N", "D" }) do
        local cy = g.GEARS.y + g.GEARS.step * (i - 1)
        number(self, s, l, edge(g, cy - g.GEARS.h / 2) + g.GEARS.x, cy, g.GEARS.h, "s", l == gear and C.text or C.faint)
    end
    local a = ART.rail
    image(self, s, "rail", 54.7 * k, 16 * k, a[3] * k, a[4] * k)
end

-- The power line: slanted like the screen's side, zero two thirds down. Moves every frame.
-- In the rail's units: drawn K times.
local RX, RY, ZERO, UP, DOWN, LEAN = 84.2, 98, 122.3, 100.3, 51.7, 0.2586
function Screen.drawPower(self, s, frac, a)
    local beam = D.tex("beam")
    if not beam or math.abs(frac) < 0.01 then return end
    local y1, y2 = ZERO, ZERO - frac * (frac > 0 and UP or DOWN)
    if y2 < y1 then y1, y2 = y2, y1 end
    local x1, x2 = RX - (y1 - RY) * LEAN, RX - (y2 - RY) * LEAN
    SkinDraw.quad(self, s * self.nevSkin.K, beam, frac > 0 and C.text or C.ok, a, x1 - 6, y1, x2 - 6, y2, x2 + 6, y2, x1 + 6, y1)
end

local function rangeTip(r)
    return function() return T("IGUI_NEV_Dash_RangeTipBEV", tostring(r.evKm), string.format("%.1f", r.per100)) end
end

-- room: where the car's first label begins
function Screen.drawHead(self, s, r, room)
    local g = self.nevSkin.HEAD
    if self.nevRear then
        local x = g.x + number(self, s, tostring(r.kmh), g.x, g.sy, g.sh, "b", C.text) + g.gap
        local w = text(self, s, "km/h", x, g.ky, g.ksize, C.dim)
        local v = r.vehicle
        if v:isRegulator() then
            if not g.above then x = x + w + 9 end       -- beside "km/h", or above it
            local str = tostring(v:getRegulatorSpeed())
            w = digitsWidth(str, "s", g.csize / 16) + 12
            pill(self, s, x, g.cy - g.ch / 2, w, g.ch, 0, C.blue)
            pill(self, s, x + 1.5, g.cy - g.ch / 2 + 1.5, w - 3, g.ch - 3, 0, C.black)
            number(self, s, str, x + w / 2, g.cy, g.csize, "s", C.text, "center")
        end
        return
    end
    local label, value, unit, color, big, tip = T("IGUI_NEV_Cockpit_Range"), tostring(r.rangeKm), "km", C.dim, C.text, rangeTip(r)
    if r.charge then
        label, tip = Cockpit.chargeText(r.charge, g.charging, r.rangeKm)
        color = C.ok
        value, unit = tostring(round(r.soc * 100)), "%"
    elseif r.campHours then
        label, color, tip = T(g.camping), C.blue, nil
        value, unit = Cockpit.hoursText(r.campHours), T("IGUI_NEV_Cockpit_Hours")
    elseif r.rangeLevel ~= "ok" then
        big = LEVEL[r.rangeLevel]
        if r.rangeLevel == "crit" and not blink() then value = nil end
    end
    text(self, s, label, g.x, g.y, g.size, color, nil, { max = room - g.x })
    if value then
        local x = g.x + number(self, s, value, g.x, g.vy, g.vh, "b", big) + g.gap
        text(self, s, unit, x, g.uy, g.usize, C.dim, nil, { max = room - x })
    end
    hit(self, s, g.x, g.hit[1], g.hit[2], g.hit[3], nil, tip)
end

function Screen.drawBattery(self, s, r)
    local g, HX = self.nevSkin.BAT, self.nevSkin.HEAD.x
    local y = self.nevRear and g.rear or g.side
    local cy, soc, level = y + g.h / 2, Util.clamp(r.soc, 0, 1), DashInfo.socLevel(r.soc)
    local side = DashInfo.chargePortSide(r.vehicle)
    if side then
        image(self, s, "tri_" .. side, HX, cy - g.th / 2, g.tw, g.th, C.warn)
        hit(self, s, HX - 4, y - 5, g.x + 3, g.h + 10, nil, T("IGUI_NEV_Cockpit_ChargePort", T(side == "right" and "IGUI_NEV_Cockpit_PortRight" or "IGUI_NEV_Cockpit_PortLeft")))
    end
    local lit = 0
    for i = 0, 9 do
        local k = Util.clamp(soc * 10 - i, 0, 1)
        if k > 0.05 then lit = i + 1 end
    end
    local flow = r.charge and not r.charge.held and lit < 10 and lit + math.floor(Dashboard.clock / 180) % (10 - lit) or nil -- kahlua-mod-ok: operands never negative
    local regen = self.nevRegen and blink(250)
    for i = 0, 9 do
        local c, a = C.text, 0.19
        if i < lit then
            c, a = LEVEL[level], soc * 10 - i >= 1 and 1 or 0.6
            if regen and i == lit - 1 then c, a = C.regen, 1 end
        elseif i == flow then
            c, a = C.charge, 0.85
        end
        image(self, s, "slant", HX + g.x + g.step * i, y, g.w, g.h, c, a)
    end
    if not r.charge then
        number(self, s, string.format("%d%%", round(soc * 100)), HX + g.px, cy, g.ph, "s", level == "ok" and C.text or LEVEL[level])
    end
    hit(self, s, HX + g.x - 1, y - 5, g.hw, g.h + 10, nil, function()
        return T("IGUI_NEV_Dash_BatteryTip", string.format("%.1f", r.soc * r.cap), string.format("%.1f", r.cap), tostring(round(r.soc * 100)))
    end)
    if not (self.nevRear or r.charge) then return end
    local c = r.rangeLevel == "ok" and C.text or LEVEL[r.rangeLevel]
    if r.rangeLevel ~= "crit" or blink() then
        local x = HX + g.rx + number(self, s, tostring(r.rangeKm), HX + g.rx, y + g.ry, g.rh, "m", c) + 5
        text(self, s, T(g.unit), x, y + g.ry + 2, g.rsize, C.dim, nil, { max = g.rmax })
    end
    hit(self, s, HX + g.x - 1, y + g.ry - g.rh / 2 - 2, g.hw, g.rh + 5, nil, rangeTip(r))
end

---------------------------------------------------------------------------
-- Middle: the car, from behind or from its left side
---------------------------------------------------------------------------

function Screen.scene(self, s, name)
    local a, g = ART[name], self.nevSkin
    image(self, s, name, (g.SX + a[1]) * g.K, a[2] * g.K, a[3] * g.K, a[4] * g.K)
end

-- Zombies near, x, y from the scene's left top. The pictures sit round the car at x0, y0 of it; the car stands at x, y of
-- the screen, k times its size.
function Screen.drawNear(self, s, r, view, x0, y0, x, y, k)
    if not r.near then return end
    for _, side in ipairs({ "f", "b", "l", "r" }) do
        local a = r.near[side]
        if a then placed(self, s, "near_" .. view .. "_" .. side, x - x0 * k, y - y0 * k, k, C.crit, a) end
    end
end

local function tyreTip(r, t)
    return function()
        local name = Cockpit.partName(r.vehicle, t.id)
        if t.level == "none" then return T("IGUI_NEV_Cockpit_TyreTipNone", name) end
        return T("IGUI_NEV_Cockpit_TyreTip", name, tostring(round(t.psi)))
    end
end
local function tyreText(t) return t.level == "none" and "--" or string.format("%.1f", t.bar) end
local function tyreColor(t, ok) return (t.level == "none" or t.flat) and C.crit or (t.level == "low" and C.warn or ok) end

function Screen.drawRear(self, s, r)
    Screen.scene(self, s, "scene_rear")
    local g, k = self.nevSkin, self.nevSkin.K
    local x0, y0 = g.SX * k, g.SY * k
    image(self, s, "shadow", x0 + 283 * k, y0 + 158 * k, 174 * k, 30 * k)
    local open = r.open.TrunkDoor
    placed(self, s, "car_" .. r.paint .. (open and "_rear_trunk" or "_rear"), x0 + 316 * k, y0 + 60 * k, k)
    if not open then image(self, s, "tail", x0 + 310 * k, y0 + 123 * k, 120 * k, 18 * k, C.tail) end
    for i, t in ipairs(r.tyres) do
        local p = g.TYRES[i]
        number(self, s, tyreText(t), p[1], p[2], g.TYRES.h, "s", tyreColor(t, C.text), "center")
        hit(self, s, p[1] - 20, p[2] - 12, 40, 24, nil, tyreTip(r, t))
    end
    Screen.drawNear(self, s, r, "rear", 0, 0, x0, y0, k)
end

-- Below a wheel: left / right.
local function wheelText(self, s, r, a, b, x)
    local g = self.nevSkin.WHEELS
    local cy, h, w = g.y, g.h, g.w
    local slash = digitsWidth(" / ", "s", h / 16)
    number(self, s, " / ", x - slash / 2, cy, h, "s", C.soft)
    number(self, s, tyreText(a), x - slash / 2, cy, h, "s", tyreColor(a, C.soft), "right")
    number(self, s, tyreText(b), x + slash / 2, cy, h, "s", tyreColor(b, C.soft))
    hit(self, s, x - w, cy - 10, w, 20, nil, tyreTip(r, a))
    hit(self, s, x, cy - 10, w, 20, nil, tyreTip(r, b))
end

function Screen.side(self, tips) return tips[1] and self.nevSkin.SIDE_TIP or self.nevSkin.SIDE end

local DOOR = { open = { "IGUI_NEV_Cockpit_DoorOpen", C.warn }, closed = { "IGUI_NEV_Cockpit_DoorClosed", C.text },
               locked = { "IGUI_NEV_Cockpit_Locked", C.text }, none = { "IGUI_NEV_Cockpit_NotFitted", C.dim } }

local function label(self, s, at, name, key, c)
    local x, y, g = at[1], at[2], self.nevSkin.LABEL
    pill(self, s, x, y, math.max(1, 1 / s), at[3], 0, C.text, 0.5)
    text(self, s, T(key), x + g.x, y + g.name, g.nsize, C.dim, nil, { max = at[4] })
    text(self, s, T(name), x + g.x, y + g.state, g.ssize, c, nil, { max = at[4] })
end

function Screen.drawSide(self, s, r, tips)
    local g, o = self.nevSkin, Screen.side(self, tips)
    local x, y, k = o.x, o.y, o.k
    Screen.scene(self, s, "scene_side")
    image(self, s, "shadow", x - 10 * k, y + 96 * k, 344 * k, 24 * g.K)
    local car = "car_" .. r.paint
    placed(self, s, car .. "_side", x, y, k)
    local x1, x2 = 0, 321           -- a click anywhere on it, what stands open included
    local function open(part)
        local a = ART[car .. part]
        placed(self, s, car .. part, x, y, k)
        x1, x2 = math.min(x1, a[1]), math.max(x2, a[1] + a[3])
    end
    if r.frunk == "open" then open("_hood") end
    if r.open.TrunkDoor then open("_trunk") end
    if r.open.DoorRearLeft then open("_rl") end
    if r.open.DoorFrontLeft then open("_fl") end
    local L = o.labels
    label(self, s, L[1], "IGUI_VehiclePartNEVFrunk", DOOR[r.frunk][1], DOOR[r.frunk][2])
    -- the cover has no switch of its own: it slides away as the tailgate opens, and comes with it
    local trunk = r.trunk
    label(self, s, L[2], "IGUI_NEV_Cockpit_BedCover", trunk == "none" and "IGUI_NEV_Cockpit_NotFitted"
        or (trunk == "open" and "IGUI_NEV_Cockpit_CoverOpen" or "IGUI_NEV_Cockpit_CoverClosed"), trunk == "none" and C.dim or C.text)
    local d = DOOR[trunk == "closed" and r.vehicle:isTrunkLocked() and "locked" or trunk]
    label(self, s, L[3], "IGUI_NEV_Cockpit_Trunk", d[1], d[2])
    if r.charge then
        local px, py = x + 254 * k, y + 50 * k      -- the charge port
        local z = g.K
        image(self, s, "cable", px - 20 * z, py - 20 * z, 140 * z, 70 * z, C.ok)
        image(self, s, "cable_v", px + 92 * z, py + 32 * z, 28 * z, g.DOCK.y - py - 32 * z, C.ok)
    end
    hit(self, s, x + x1 * k, y, (x2 - x1) * k, 114 * k, function() self.nevCheck = true end, T("IGUI_NEV_Cockpit_CheckOpen"))
    local t = r.tyres
    wheelText(self, s, r, t[1], t[2], x + 41 * k)
    wheelText(self, s, r, t[3], t[4], x + 248 * k)
    Screen.drawNear(self, s, r, "side", 176, 58, x, y, k)
end

-- The tips this screen shows: the open tailgate has its own label while the car stands. tips.crit: 第一条用红色画。
function Screen.tips(self, r)
    local out = {}
    for i, str in ipairs(r.tips) do
        local about = r.tipAbout[i]
        if self.nevRear or not (about.key == "Open" and about.part == "TrunkDoor") then
            out[#out + 1] = str
            if #out == 1 then out.crit = about.crit == true end
        end
    end
    return out
end

function Screen.drawTip(self, s, tips)
    local first = tips[1]
    if not first then return end
    local str = #tips > 1 and (first .. "  " .. T("IGUI_NEV_Cockpit_MoreTips", tostring(#tips))) or first
    local g = self.nevSkin.TIP
    local w, cy = math.min(width(str, g.size, s), g.max) + g.pad, g.y + g.h / 2
    local x = math.max((self.nevSkin.W - w) / 2, g.left)      -- clear of what is on the left
    pill(self, s, x, g.y, w, g.h, 0, tips.crit and C.tipCritEdge or C.tipEdge)
    pill(self, s, x + 1, g.y + 1, w - 2, g.h - 2, 0, tips.crit and C.tipCrit or C.tip)
    local c = tips.crit and C.crit or C.warn
    icon(self, s, "warn", x + g.icon, cy, g.isize, c)
    text(self, s, str, x + g.text, cy, g.size, c, nil, { max = g.max })
    hit(self, s, x, g.y, w, g.h, nil, function() return table.concat(tips, "\n") end)
end

---------------------------------------------------------------------------
-- The check view: the car from above, its front to the left
---------------------------------------------------------------------------

local CHECK = { title = C.dim, text = C.text, track = C.track, ok = C.ok, warn = C.warn, crit = C.crit, none = C.crit }
-- the parts drawn as plain blocks: x, y from the car's middle, w, h
local BLOCKS = {
    TireFrontRight = { -119, -67, 34, 8 }, TireFrontLeft = { -119, 59, 34, 8 },
    TireRearRight = { 67, -67, 34, 8 }, TireRearLeft = { 67, 59, 34, 8 },
    HeadlightRight = { -152, -44, 5, 16 }, HeadlightLeft = { -152, 28, 5, 16 },
    HeadlightRearRight = { 147, -44, 5, 16 }, HeadlightRearLeft = { 147, 28, 5, 16 },
}

-- What answers to the mouse, from the picture's place: doors and side windows are thin strips from above, so a door's
-- goes outwards and a window's inwards.
local function area(id, a)
    local y, h = a[2], a[4]
    if string.find(id, "^Door") then
        y, h = y < 0 and -64 or 46, 18
    elseif string.find(id, "^Window[FR]") then
        y, h = y < 0 and -46 or 28, 18
    end
    return a[1], y, a[3], h
end

function Screen.drawCheck(self, s, r)
    local function back() self.nevCheck = nil end
    local g, o, k = self.nevSkin, self.nevSkin.CHECK, self.nevSkin.CHECK.k
    local CX, CY = g.W / 2, o.y
    hit(self, s, CX - 160 * k, 0, 320 * k, g.DOCK.y, back, T("IGUI_NEV_Cockpit_CheckClose"))
    placed(self, s, "check_body", CX, CY, k)
    local function part(id, e)
        local c = LEVEL[Cockpit.partLevel(e.cond)]
        local art, b = ART["check_" .. id], BLOCKS[id]
        if art then
            placed(self, s, e.cond and "check_" .. id or "check_" .. id .. "_o", CX, CY, k, c)
        elseif b then
            pill(self, s, CX + b[1] * k, CY + b[2] * k, b[3] * k, b[4] * k, 0, c)
            if not e.cond then pill(self, s, CX + b[1] * k + 1, CY + b[2] * k + 1, b[3] * k - 2, b[4] * k - 2, 0, C.black) end
        else
            return
        end
        local x, y, w, h = area(id, art or b)
        local hh = math.max(8, h * k)       -- never too thin to point at
        hit(self, s, CX + x * k, CY + (y + h / 2) * k - hh / 2, w * k, hh, back, function()
            local name = Cockpit.partName(r.vehicle, id)
            if not e.cond then return T("IGUI_NEV_Cockpit_PartNone", name) end
            return T("IGUI_NEV_Cockpit_PartTip", name, tostring(round(e.cond)))
        end)
    end
    -- the side windows last: their places are part of the windscreens'
    for id, e in pairs(r.parts.byId) do if not string.find(id, "^Window[FR]") then part(id, e) end end
    for id, e in pairs(r.parts.byId) do if string.find(id, "^Window[FR]") then part(id, e) end end
    SkinDraw.checkList(self, s, r, o.left, o.w, T("IGUI_NEV_Cockpit_CheckOuter"), r.parts.outer, CHECK, o)
    SkinDraw.checkList(self, s, r, o.right, o.w, T("IGUI_NEV_Cockpit_CheckHidden"), r.parts.hidden, CHECK, o)
end

---------------------------------------------------------------------------
-- Right: key, temperature, clock; air filter, power output, this trip
---------------------------------------------------------------------------

local FIT = 0.8                  -- a text that would have to shrink below this is left out
local KEY = { hacked = C.hacked, warn = C.warn, on = C.ok, off = C.text }
local AIR = { on = C.ok, unsealed = C.warn, off = C.dim }

-- a line of its own above, name left, value right; taken: the width of a value drawn already
local function row(self, s, i, key, value, c, tip, taken)
    local g = self.nevSkin.RIGHT
    local x, r, y, cy = g.x, g.r, g.top + g.step * i, g.top + g.step * (i + 0.5)
    pill(self, s, x, y, r - x, math.max(1, 1 / s), 0, C.text, 0.1)
    local free = r - x - 6          -- the name shrinks first, to half of it at most
    local w = text(self, s, T(key), x, cy, g.size, C.dim, nil,
        { max = value and math.max(free / 2, free - width(value, g.size, s)) or free - (taken or 0) })
    if value then text(self, s, value, r, cy, g.size, c, "right", { max = r - x - w - 6 }) end
    hit(self, s, x, y, r - x, g.step, nil, tip)
end

-- number and unit, ending at the right edge; returns their width
local function amount(self, s, value, unit, cy)
    local g = self.nevSkin.RIGHT
    local w = text(self, s, unit, g.r, cy, g.asize, C.dim, "right")
    return w + 4 + number(self, s, value, g.r - w - 4, cy, g.ah, "s", C.text, "right")
end

local function v2lText(self, hours)
    local str = Cockpit.hoursText(hours)
    return self.nevSkin.RIGHT.short and str .. " " .. T("IGUI_NEV_Cockpit_Hours") or T("IGUI_NEV_Cockpit_V2LHours", str)
end

function Screen.drawRight(self, s, r)
    local g = self.nevSkin.RIGHT
    local RL, RR, cy = g.x, g.r, g.y
    local k = Cockpit.key(self, r)
    icon(self, s, k.icon, RL + g.key / 2, cy, g.key, KEY[k.state])
    hit(self, s, RL - 4, cy - 13, g.key + 7, 26, k.action, k.tip)
    if r.clock then
        local x = RR - number(self, s, r.clock, RR, cy, g.clock, "s", C.text, "right")
        local room = x - 7 - (RL + g.key + 4) - (r.snowing and g.snow + 2 or 0)
        -- no room beside a long clock: then only in the clock's tooltip
        local tw = D.hasDigits(r.temp, "s") and digitsWidth(r.temp, "s", g.temp / 16) or width(r.temp, g.temp, s)
        if tw <= room then x = x - 7 - number(self, s, r.temp, x - 7, cy, g.temp, "s", C.button, "right") end
        if r.snowing then
            icon(self, s, "snow", x - 2 - g.snow / 2, cy, g.snow, C.text)
            x = x - g.snow - 2
        end
        hit(self, s, x, cy - 12, RR - x, 24, nil, r.daily.tip)
    end
    local air = NEVLib.AirFilter.state(r.vehicle)
    row(self, s, 0, "IGUI_NEV_Cockpit_Air", T(air == "unsealed" and "IGUI_NEV_Cockpit_AirUnsealedShort" or "IGUI_NEV_Cockpit_Air_" .. air), AIR[air],
        T("IGUI_NEV_Cockpit_Air_" .. air))
    row(self, s, 1, "IGUI_NEV_Cockpit_V2L", not r.v2l and T("IGUI_NEV_Cockpit_V2LOff")
        or (r.v2lHours and v2lText(self, r.v2lHours) or T("IGUI_NEV_Cockpit_V2LOn")), r.v2l and C.ok or C.dim)
    local t, taken = self.nevTrip, 0
    if t then
        taken = amount(self, s, string.format(g.short and t.km >= 100 and "%.0f" or "%.1f", t.km), "km", g.km)
        amount(self, s, string.format("%.1f", t.kwh), T("IGUI_NEV_Cockpit_KWh"), g.kwh)
    else
        text(self, s, T("IGUI_NEV_Cockpit_TripNone"), RR, g.kwh, g.size, C.dim, "right", { max = RR - RL })
    end
    row(self, s, 2, "IGUI_NEV_Cockpit_Trip", nil, nil, nil, taken)
end

---------------------------------------------------------------------------
-- Bottom row
---------------------------------------------------------------------------

local DOCK = { "lock", "light", "heat", "trunk", "screen", "camp", "settings" }
local STATE = { on = C.ok, off = C.button, warn = C.warn, bad = C.crit, camp = C.blue, open = C.text }

function Screen.drawDock(self, s)
    local list = {}
    for _, name in ipairs(DOCK) do
        local b = Cockpit.button(self, name)
        b.icon, b.color, b.label = name, STATE[b.state], T(b.text)
        if name == "screen" then
            b.tip = b.none and "IGUI_NEV_Cockpit_NotFitted" or (b.state == "on" and "IGUI_NEV_Cockpit_On" or "IGUI_NEV_Cockpit_Off")
            if b.none then b.color, b.action = C.off, nil end
        end
        list[#list + 1] = b
    end
    local g = self.nevSkin
    local w = (g.W - 2 * g.DOCK.x) / #list
    local line = math.max(1, 1 / s)
    for i = 1, #list - 1 do pill(self, s, g.DOCK.x + i * w - line / 2, g.DOCK.y, line, g.H - g.DOCK.y, 0, C.line) end
    D.dock(self, s, list, g.DOCK.x, w, g.DOCK.y, g.H, g.DOCK.k)
end

---------------------------------------------------------------------------
-- The look (NEVLib/DashSkin)
---------------------------------------------------------------------------

function Screen.read(self)
    local r = Cockpit.read(self)
    if not r.paint then
        r.paint = SkinDraw.paint(r.vehicle, Screen.PAINTS)
        r.frunk, r.trunk = Cockpit.door(r.vehicle, "EngineDoor"), Cockpit.door(r.vehicle, "TrunkDoor")
    end
    return r
end

function Screen.drawFrame(self)
    Dashboard.tick(self.playerNum)
    if not self.nevLayout or self.nevLayout.key ~= SkinDraw.layoutKey(self.playerNum or 0) then Screen.applyLayout(self) end
    image(self, self.nevLayout.s, "panel", 0, 0, self.nevSkin.W, self.nevSkin.H)
end

-- Everything but the power line and the tooltip, with the hit areas.
function Screen.drawPicture(self, s, r, flick)
    self.nevHits = {}
    local tips = Screen.tips(self, r)
    if self.nevCheck then
        Screen.drawCheck(self, s, r)
    else
        if self.nevRear then Screen.drawRear(self, s, r) else Screen.drawSide(self, s, r, tips) end
        Screen.drawGears(self, s, r)
        Screen.drawHead(self, s, r, Screen.side(self, tips).labels[1][1] - 5)
        Screen.drawBattery(self, s, r)
        Screen.drawRight(self, s, r)
    end
    Screen.drawDock(self, s)
    -- off: the whole screen darker; a crash: it flickers
    local on = r.powered or r.charge
    local dark = math.max(on and 0 or 0.3, (1 - flick) * 0.6)
    if dark > 0 then image(self, s, "panel_mask", 0, 0, self.nevSkin.W, self.nevSkin.H, C.black, dark) end
    if not self.nevCheck then Screen.drawTip(self, s, tips) end
    local a, k = ART.strip, self.nevSkin.K
    image(self, s, "strip", self.nevSkin.SLANT - 28 * k, -28 * k, a[3] * k, a[4] * k, r.charge and C.ok or (tips.crit and C.crit or (tips[1] and C.warn or C.strip)), (on and 1 or 0.35) * flick)
end

function Screen.drawContents(self)
    local L = self.nevLayout
    local r = Screen.read(self)
    self.nevRear = Cockpit.behind(self, r)
    self.nevRegen = Dashboard.regen(self)
    local flick = self:nevFlickAlpha(1)
    local view = (self.nevRear and 1 or 0) + (self.nevCheck and 2 or 0)
    SkinDraw.show(self, L.s, r, flick, view, self.nevRegen or (r.charge and not r.charge.held) or r.rangeLevel == "crit", Cockpit.changed(self), Screen.drawPicture)
    if r.running and not self.nevCheck then Screen.drawPower(self, L.s, Cockpit.power(self), flick) end
    Dashboard.drawTooltip(self, L)
end

-- A click may have changed what a button shows.
function Screen.click(self, x, y)
    self.nevPicture = nil
    return Dashboard.click(self, x, y)
end

function Screen.close(self) Cockpit.close(self) end

NEVLib.DashSkin.register("NEV_Cybertruck", Screen)

return Screen

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- Li Auto L6: the centre screen (in the vanilla dashboard's place, always there for the driver) and the head-up
-- display above it (powered on only) - docs/design/ui/l6-screen-hud-design.md, #438. Looks only: what is shown and what
-- a click does come from NEVLib/Cockpit and NEVLib/DashInfo. Both are drawn by the driver's panel (NEVLib/DashPanel):
-- the panel is the screen's size, the head-up display is drawn above its top edge, where the mouse is not the
-- panel's, so clicks there reach the game. "More" is a small panel of its own.
-- All sizes below are the design's pixels (screen 800 x 246), times L.s. Art: ScreenArt.lua (art/ui/l6_screen/build.py).
require "ISUI/ISPanel"
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/DashInfo"
require "NEVLib/Dashboard"
require "NEVLib/DashSkin"
require "NEVLib/Cockpit"

-- an older NEV Lib has no looks: the library's dashboard is shown
if not (NEVLib and NEVLib.DashSkin and NEVLib.Cockpit) then return end

local Util, DashInfo, Dashboard, Cockpit = NEVLib.Util, NEVLib.DashInfo, NEVLib.Dashboard, NEVLib.Cockpit
local ART = require "NEV_LiL6/ScreenArt"
local T = Util.text

local Screen = { showsRefuel = true, trip = true }

Screen.W, Screen.H = 800, 246
Screen.HUD_W, Screen.HUD_H, Screen.HUD_GAP = 560, 122, 6
Screen.MAX_SHARE = 0.4          -- of the player's screen height, both together
Screen.FONT_BASE = 19           -- the Small font's height at scale 1
Screen.LINE = 1.36              -- a line's height over the design's font size
Screen.MOVE_KMH, Screen.STOP_MS = 2, 2000   -- view from behind: from this speed, until this long after stopping
Screen.PAINTS = { "purple", "sand", "silver", "elephant", "white", "black", "grey" }

local function rgb(hex)
    return { r = tonumber(string.sub(hex, 1, 2), 16) / 255, g = tonumber(string.sub(hex, 3, 4), 16) / 255,
             b = tonumber(string.sub(hex, 5, 6), 16) / 255 }
end
local C = {
    text = rgb("f2f4f6"), dim = rgb("8b9199"), icon = rgb("c5cad0"), button = rgb("a5abb2"), faint = rgb("5b6067"),
    off = rgb("43474c"), mode = rgb("7d838a"), ok = rgb("3fe08a"), warn = rgb("ffb02e"), crit = rgb("ff4d4d"),
    blue = rgb("4c8bff"), blueText = rgb("6ea0ff"), ring = rgb("3d7dff"), red = rgb("ff3b30"), snow = rgb("ff9a2e"),
    white = rgb("ffffff"), black = rgb("030405"), track = rgb("26292d"), edge = rgb("2b2f34"), line = rgb("1e2125"),
    regen = DashInfo.COLORS.regen, charge = DashInfo.COLORS.charge, hacked = DashInfo.COLORS.orange,
    pill = rgb("2b2007"), pillEdge = rgb("7a5a20"),
}
local LEVEL = { ok = C.ok, warn = C.warn, crit = C.crit, none = C.crit }

---------------------------------------------------------------------------
-- Drawing helpers; coordinates in design pixels from the panel's top left
---------------------------------------------------------------------------

local TEX = {}
local function tex(name)
    if TEX[name] == nil then TEX[name] = getTexture("media/ui/NEV_LiL6/screen/" .. name .. ".png") or false end
    return TEX[name] or nil
end

local function round(v) return math.floor(v + 0.5) end

-- The readings change every Cockpit.READ_MS, so most frames repeat the last one: what the helpers below draw is taken
-- down once (REC) and drawn again from the list, without working out texts, buttons and hit areas anew. What is live
-- (Cockpit.changed) is looked at every frame.
local REC = nil
local Pen = {}
Pen.__index = Pen
function Pen:drawTextureScaled(...) self[#self + 1] = { ... } end
function Pen:drawTextZoomed(...) self[#self + 1] = { text = true, ... } end
function Pen:drawRect(...) self[#self + 1] = { rect = true, ... } end

local function replay(self, list)
    for i = 1, #list do
        local o = list[i]
        if o.text then
            self:drawTextZoomed(o[1], o[2], o[3], o[4], o[5], o[6], o[7], o[8], o[9])
        elseif o.rect then
            self:drawRect(o[1], o[2], o[3], o[4], o[5], o[6], o[7], o[8])
        else
            self:drawTextureScaled(o[1], o[2], o[3], o[4], o[5], o[6], o[7], o[8], o[9])
        end
    end
end

local function image(self, s, name, x, y, w, h, c, a)
    local t = tex(name)
    c = c or C.white
    if t then (REC or self):drawTextureScaled(t, round(x * s), round(y * s), round(w * s), round(h * s), a or 1, c.r, c.g, c.b) end
end

local function icon(self, s, name, cx, cy, size, c, a)
    image(self, s, "i_" .. name, cx - size / 2, cy - size / 2, size, size, c, a)
end

local FONTS = nil
-- Fonts and widths already worked out: most of what is drawn is the same as on the last frame. Emptied when the
-- layout changes (another font size) and when it has grown long.
local fontMemo, widthMemo, widthCount = {}, {}, 0
local function forget() fontMemo, widthMemo, widthCount = {}, {}, 0 end

-- The game font and zoom for a design font size: the smallest font that is tall enough, scaled down to the size.
local function fontFor(size, s)
    local px = size * s
    local m = fontMemo[px]
    if m then return m[1], m[2], m[3] end
    local tm = getTextManager()
    FONTS = FONTS or { UIFont.Small, UIFont.Medium, UIFont.Large }
    local want = size * Screen.LINE * s
    for i, f in ipairs(FONTS) do
        local h = tm:getFontHeight(f)
        if h >= want * 0.94 or i == #FONTS then
            local zoom = want / h
            if zoom > 0.94 and zoom < 1.06 then zoom = 1 end
            fontMemo[px] = { f, zoom, h }
            return f, zoom, h
        end
    end
end

-- Width of str at a design size, in design pixels.
local function width(str, size, s)
    local f, zoom = fontFor(size, s)
    local memo = widthMemo[f]
    if not memo then
        memo = {}
        widthMemo[f] = memo
    end
    local w = memo[str]
    if not w then
        if widthCount > 600 then
            forget()
            memo = {}
            widthMemo[f] = memo
        end
        w = getTextManager():MeasureStringX(f, str)
        memo[str], widthCount = w, widthCount + 1
    end
    return w * zoom / s
end

-- str with its middle line at cy; align "center" / "right" about x. opts: max = widest allowed (the text shrinks to
-- fit), a, shadow. Returns its width in design pixels.
local function text(self, s, str, x, cy, size, c, align, opts)
    local w = width(str, size, s)
    local max = opts and opts.max
    if max and w > max then
        size = size * math.max(0.5, max / w)
        w = width(str, size, s)
    end
    local f, zoom, h = fontFor(size, s)
    if align == "center" then x = x - w / 2 elseif align == "right" then x = x - w end
    local px, py = round(x * s), round(cy * s - h * zoom / 2)
    local a = opts and opts.a or 1
    local out = REC or self
    if opts and opts.shadow then out:drawTextZoomed(str, px + 1, py + 1, zoom, 0, 0, 0, 0.7 * a, f) end
    out:drawTextZoomed(str, px, py, zoom, c.r, c.g, c.b, a, f)
    return w
end

local function digitsWidth(str, style)
    local w = 0
    for i = 1, #str do
        local ch = string.sub(str, i, i)
        w = w + ART["d" .. style .. "_" .. (ch == "." and "dot" or ch)][3]
    end
    return w
end

-- A number in the big digits (style "r" range, "v" speed), its left edge at x, top at y. Returns the width.
local function digits(self, s, str, x, y, style, c, a, shadow)
    local x0 = x
    for i = 1, #str do
        local ch = string.sub(str, i, i)
        local name = "d" .. style .. "_" .. (ch == "." and "dot" or ch)
        local r = ART[name]
        if shadow then image(self, s, name, x + 1, y + 1.5, r[3], r[4], C.black, 0.7 * (a or 1)) end
        image(self, s, name, x, y, r[3], r[4], c, a)
        x = x + r[3]
    end
    return x - x0
end

local function pill(self, s, x, y, w, h, r, c, a)
    Dashboard.rrect(REC or self, x * s, y * s, w * s, h * s, r * s, c, a or 1)
end

local function hit(self, s, x, y, w, h, action, tip)
    self.nevHits[#self.nevHits + 1] = { x = x * s, y = y * s, w = w * s, h = h * s, action = action, tip = tip }
end

local function blink(ms)
    return (math.floor(Dashboard.clock / (ms or 400)) % 2) == 0 -- kahlua-mod-ok: operands never negative
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

-- Follows the game's font size like the rest of its UI, but never wider than the player's screen, nor both parts
-- higher than MAX_SHARE of it.
function Screen.scale(num)
    local s = getTextManager():getFontHeight(UIFont.Small) / Screen.FONT_BASE
    local high = Screen.H + Screen.HUD_GAP + Screen.HUD_H
    return math.min(s, getPlayerScreenWidth(num) / Screen.W, getPlayerScreenHeight(num) * Screen.MAX_SHARE / high)
end

function Screen.applyLayout(self)
    local num = self.playerNum or 0
    forget()
    local s = Screen.scale(num)
    local L = { s = s, hS = getTextManager():getFontHeight(UIFont.Small), W = Screen.W * s, H = Screen.H * s }
    L.x = getPlayerScreenLeft(num) + (getPlayerScreenWidth(num) - L.W) / 2
    L.y = getPlayerScreenTop(num) + getPlayerScreenHeight(num) - L.H
    L.key = Screen.layoutKey(num)
    self:setWidth(L.W)
    self:setHeight(L.H)
    self:setX(L.x)
    self:setY(L.y)
    self.nevLayout, self.nevOuter = L, nil
    if self.nevMore then Screen.placeMore(self.nevMore) end
end

function Screen.layoutKey(num)
    return tostring(getTextManager():getFontHeight(UIFont.Small)) .. "|" .. tostring(getPlayerScreenWidth(num))
        .. "|" .. tostring(getPlayerScreenHeight(num))
end

-- What other mods read as the dashboard's frame: with the head-up display when it shows (DashPanel.getX ...).
function Screen.setOuter(self, L, hud)
    if not hud then
        self.nevOuter = nil
    elseif not self.nevOuter then
        local up = (Screen.HUD_H + Screen.HUD_GAP) * L.s
        self.nevOuter = { x = L.x, y = L.y - up, w = L.W, h = L.H + up }
    end
end

---------------------------------------------------------------------------
-- Left: range (or charging / refuelling / camping), battery, fuel, key
---------------------------------------------------------------------------

local function rangeTip(r)
    return function()
        local ev, per100 = tostring(r.evKm), string.format("%.1f", r.per100)
        if r.unlimited then return T("IGUI_NEV_Dash_RangeTipFreeFuel", ev, per100) end
        return T("IGUI_NEV_Dash_RangeTip", ev, tostring(r.fuelKm), per100)
    end
end

function Screen.drawHead(self, s, r)
    local label, number, unit, color, tip = T("IGUI_NEV_Cockpit_Range"), tostring(r.rangeKm), "km", C.dim, rangeTip(r)
    local big = C.text
    if r.charge then
        label = T("IGUI_NEV_Cockpit_Charging", Cockpit.minutesText(r.charge.minutes))
        number, unit, color = tostring(round(r.soc * 100)), "%", C.ok
        tip = T(r.charge.kind == "fast" and "IGUI_NEV_Cockpit_ChargingTipFast" or "IGUI_NEV_Cockpit_ChargingTipSlow",
            tostring(r.rangeKm))
    elseif r.refuel then
        label, color = T("IGUI_NEV_Cockpit_Refuelling"), C.blueText
        number, unit = string.format("%.1f", r.refuel.litres), T("IGUI_NEV_Cockpit_OfLitres", string.format("%.0f", r.refuel.cap))
        tip = nil
    elseif r.campHours then
        label, color = T("IGUI_NEV_Cockpit_Camping"), C.blueText
        number, unit = Cockpit.hoursText(r.campHours), T("IGUI_NEV_Cockpit_Hours")
        tip = r.campRex and T("IGUI_NEV_Cockpit_CampNoRex") or nil
    elseif r.unlimited then
        number, unit = nil, T("IGUI_NEV_Dash_RangeUnlimited")
    else
        big = r.rangeLevel == "ok" and C.text or LEVEL[r.rangeLevel]
        if r.rangeLevel == "crit" and not blink() then number, unit = "", "" end
    end
    text(self, s, label, 28, 31, 14, color, nil, { max = 200 })
    if number then
        local w = digits(self, s, number, 27, 45, "r", big)
        if unit ~= "" then text(self, s, unit, 27 + w + 8, 82, 18, C.dim, nil, { max = 220 - w }) end
    else
        text(self, s, unit, 28, 71, 30, C.text, nil, { max = 220 })
    end
    if tip then hit(self, s, 28, 42, 205, 56, nil, tip) end
end

local KEYS = {
    hacked = { "hacked", "hacked", "IGUI_NEV_Dash_Hacked" }, ignition = { "key_in", nil, "IGUI_NEV_Dash_AccessIgnition" },
    key = { "key", nil, "IGUI_NEV_Dash_AccessKey" }, none = { "key_none", "warn", "IGUI_NEV_Dash_AccessNone" },
}
function Screen.drawKey(self, s, r)
    local k = KEYS[r.access]
    local v, player = r.vehicle, self.character
    icon(self, s, k[1], 251, 31, 18, k[2] and C[k[2]] or (r.running and C.ok or C.text))
    local action = nil
    if r.access == "ignition" and DashInfo.canTakeKey(v, player) then
        action = function() NEVLib.Menu.takeKey(player, v) end
    end
    hit(self, s, 238, 18, 26, 26, action, T(k[3]))
end

-- o: icon, side, sideTip, frac, color, ring, regen, charging, tip, percent colour
function Screen.drawBar(self, s, cy, o)
    icon(self, s, o.icon, 38, cy, 20, C.icon)
    if o.side then
        image(self, s, "tri_" .. o.side, 53, cy - 6, 10, 12, C.warn)
        hit(self, s, 26, cy - 14, 40, 28, nil, T(o.sideKey, T(o.side == "right" and "IGUI_NEV_Cockpit_PortRight" or "IGUI_NEV_Cockpit_PortLeft")))
    end
    local x, w, h = 69, 140, 4
    if o.ring then
        pill(self, s, x - 5, cy - 7, w + 10, 14, 7, C.ring)
        pill(self, s, x - 3.5, cy - 5.5, w + 7, 11, 5.5, C.black)
    end
    pill(self, s, x, cy - h / 2, w, h, h / 2, C.track)
    local fw = w * Util.clamp(o.frac, 0, 1)
    if fw > 0 then
        local g = getTexture("media/ui/NEVLib/glow.png")
        if g then (REC or self):drawTextureScaled(g, (x - 5) * s, (cy - 8) * s, (fw + 10) * s, 16 * s, 0.35, o.color.r, o.color.g, o.color.b) end
        pill(self, s, x, cy - h / 2, fw, h, h / 2, o.color)
    end
    if o.regen and fw > 0 and blink(250) then
        local sw = math.min(fw, 12)
        pill(self, s, x + fw - sw, cy - h / 2, sw, h, h / 2, C.regen)
    end
    if o.charging and o.frac < 1 then
        local pw = math.min(20, w - fw)
        local k = (Dashboard.clock % 1500) / 1500 -- kahlua-mod-ok: operands never negative
        pill(self, s, x + fw + (w - fw - pw) * k, cy - h / 2, pw, h, h / 2, C.charge, 0.85)
    end
    text(self, s, string.format("%d%%", round(Util.clamp(o.frac, 0, 1) * 100)), 260, cy, 15, o.percent, "right")
    hit(self, s, x, cy - 14, 194, 28, nil, o.tip)
end

function Screen.drawBars(self, s, r)
    local v = r.vehicle
    local level = DashInfo.socLevel(r.soc)
    Screen.drawBar(self, s, 130, {
        icon = "bat", side = DashInfo.chargePortSide(v), sideKey = "IGUI_NEV_Cockpit_ChargePort", frac = r.soc,
        color = LEVEL[level], percent = level == "ok" and C.text or LEVEL[level],
        regen = self.nevRegen, charging = r.charge ~= nil,
        tip = function() return T("IGUI_NEV_Dash_BatteryTip", string.format("%.1f", r.soc * r.cap), string.format("%.1f", r.cap), tostring(round(r.soc * 100))) end,
    })
    local flevel = DashInfo.fuelLevel(r.fuel)
    local frac = r.refuel and r.refuel.cap > 0 and r.refuel.litres / r.refuel.cap or r.fuel
    Screen.drawBar(self, s, 163, {
        icon = "fuel", side = DashInfo.fuelPortSide(v), sideKey = "IGUI_NEV_Cockpit_FuelPort", frac = frac, ring = r.rex == "on",
        color = flevel == "ok" and C.blue or LEVEL[flevel], percent = flevel == "ok" and C.text or LEVEL[flevel],
        tip = function() return T("IGUI_NEV_Dash_FuelTip", string.format("%.1f", r.fuelL), string.format("%.0f", r.fuelCap), tostring(round(r.fuel * 100))) end,
    })
end

---------------------------------------------------------------------------
-- Middle: the car
---------------------------------------------------------------------------

local MX, MW = 250, 300                     -- the middle part's left edge and width
local CX = MX + MW / 2
local PATCHES = { DoorFrontLeft = "fl", DoorFrontRight = "fr", DoorRearLeft = "rl", DoorRearRight = "rr", TrunkDoor = "trunk" }
local PATCH_ORDER = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "TrunkDoor" }

-- The car's paint, by the name of its skin's texture; silver when it is none of ours.
function Screen.paint(vehicle)
    local name = tostring(vehicle:getSkin())
    for _, p in ipairs(Screen.PAINTS) do
        if string.find(name, "_shell_" .. p, 1, true) then return p end
    end
    return "silver"
end

-- A picture whose place is relative to the car's centre.
local function carImage(self, s, name, cy, k, c, a)
    local r = ART[name]
    if r then image(self, s, name, CX + r[1] * k, cy + r[2] * k, r[3] * k, r[4] * k, c, a) end
end

local TYRE_AT = {
    rear = { { 303, 86 }, { 497, 86 }, { 330, 160 }, { 470, 160 } },
    top = { { 312, 50 }, { 488, 50 }, { 312, 150 }, { 488, 150 } },
}
-- rearY: another height for the rear ones (the charging cable runs through their place)
function Screen.drawTyres(self, s, r, where, rearY)
    for i, t in ipairs(r.tyres) do
        local p = TYRE_AT[where][i]
        local py = i > 2 and rearY or p[2]
        local none = t.level == "none"
        text(self, s, none and "--" or string.format("%.1f", t.bar), p[1], py, 15,
            none and C.crit or (t.level == "low" and C.warn or C.text), "center")
        hit(self, s, p[1] - 20, py - 12, 40, 24, nil, function()
            local name = Cockpit.partName(r.vehicle, t.id)
            if none then return T("IGUI_NEV_Cockpit_TyreTipNone", name) end
            return T("IGUI_NEV_Cockpit_TyreTip", name, tostring(round(t.psi)))
        end)
    end
end

function Screen.drawNear(self, s, r, top, tip)
    if not r.near then return end
    for _, side in ipairs({ "f", "b", "l", "r" }) do
        local a = r.near[side]
        if a then image(self, s, "near_" .. side, MX, (side == "f" and top and not tip) and -40 or 0, MW, 194, C.red, a) end
    end
end

function Screen.drawCar(self, s, r)
    local tip = r.tips[1] ~= nil
    local paint = r.paint
    if self.nevRear then
        image(self, s, "road", MX, 0, MW, 194)
        image(self, s, "shadow", CX - 65, 171, 130, 26)
        carImage(self, s, "car_" .. paint .. "_rear", 71, 1)
        Screen.drawTyres(self, s, r, "rear")
    else
        local k, cy = tip and 0.72 or 1, tip and 117 or 105
        image(self, s, "floor", CX - 95, 5, 190, 190)
        carImage(self, s, "car_" .. paint, cy, k)
        for _, id in ipairs(PATCH_ORDER) do
            if r.open[id] then carImage(self, s, "car_" .. paint .. "_" .. PATCHES[id], cy, k) end
        end
        local side = r.charge and DashInfo.chargePortSide(r.vehicle) or (r.refuel and DashInfo.fuelPortSide(r.vehicle))
        if side then
            local dx = (side == "right" and -1 or 1) * (9 + 30 * (1 - k))
            image(self, s, "cable_" .. side, MX + dx, 0, MW, 194, r.charge and C.ok or C.blue)
        end
        hit(self, s, CX - 50, 20, 100, 170, function() self.nevCheck = true end, T("IGUI_NEV_Cockpit_CheckOpen"))
        Screen.drawTyres(self, s, r, "top", side and 124 or nil)
    end
    Screen.drawNear(self, s, r, not self.nevRear, tip)
end

function Screen.drawTip(self, s, r)
    local first = r.tips[1]
    if not first then return end
    local str = #r.tips > 1 and (first .. "  " .. T("IGUI_NEV_Cockpit_MoreTips", tostring(#r.tips))) or first
    local w = math.min(width(str, 15, s), 216)   -- between the key and the gear
    local x = CX - (w + 24 + 28) / 2
    pill(self, s, x, 12, w + 52, 32, 16, C.pillEdge)
    pill(self, s, x + 1, 13, w + 50, 30, 15, C.pill)
    icon(self, s, "warn", x + 24, 28, 18, C.warn)
    text(self, s, str, x + 38, 28, 15, C.warn, nil, { max = 216 })
    local tips = r.tips
    hit(self, s, x, 12, w + 52, 32, nil, function() return table.concat(tips, "\n") end)
end

---------------------------------------------------------------------------
-- The check view (3.6): in the place of the left, middle and right parts
---------------------------------------------------------------------------

local function condText(e) return e.cond and string.format("%d%%", round(e.cond)) or "--" end

function Screen.drawCheckList(self, s, r, x, title, list)
    text(self, s, title, x, 31, 14, C.dim, nil, { max = 232 })
    local n, names, nameW = math.min(5, #list), {}, 88
    for i = 1, n do
        names[i] = Cockpit.partName(r.vehicle, list[i].id)
        nameW = math.max(nameW, width(names[i], 15, s))
    end
    nameW = math.min(nameW, 140)     -- long names ("Front Right Window Grille") take room from the bars
    local bx, bw = x + nameW + 7, 176 - nameW
    for i = 1, n do
        local e = list[i]
        local cy = 60 + (i - 1) * 28
        local c = LEVEL[Cockpit.partLevel(e.cond)]
        text(self, s, names[i], x, cy, 15, C.text, nil, { max = nameW })
        pill(self, s, bx, cy - 2, bw, 4, 2, C.track)
        if e.cond and e.cond > 0 then pill(self, s, bx, cy - 2, bw * Util.clamp(e.cond / 100, 0, 1), 4, 2, c) end
        text(self, s, condText(e), x + 232, cy, 15, c, "right")
    end
end

-- the parts drawn as plain blocks: x, y (from the middle part's left, top), w, h, corner
local BLOCKS = {
    TireFrontLeft = { 103, 42, 9, 27, 3 }, TireFrontRight = { 188, 42, 9, 27, 3 },
    TireRearLeft = { 103, 128, 9, 27, 3 }, TireRearRight = { 188, 128, 9, 27, 3 },
    HeadlightLeft = { 124, 30, 12, 5, 2 }, HeadlightRight = { 164, 30, 12, 5, 2 },
    HeadlightRearLeft = { 124, 177, 12, 5, 2 }, HeadlightRearRight = { 164, 177, 12, 5, 2 },
}

function Screen.drawCheck(self, s, r)
    local cy = 105
    local function back() self.nevCheck = nil end
    hit(self, s, MX, 0, MW, 194, back, T("IGUI_NEV_Cockpit_CheckClose"))
    image(self, s, "floor", CX - 95, 5, 190, 190)
    carImage(self, s, "check_body", cy, 1)
    local function partHit(id, e, x, y, w, h)
        hit(self, s, x, y, w, h, back, function()
            local name = Cockpit.partName(r.vehicle, id)
            if not e.cond then return T("IGUI_NEV_Cockpit_PartNone", name) end
            return T("IGUI_NEV_Cockpit_PartTip", name, tostring(round(e.cond)))
        end)
    end
    for id, e in pairs(r.parts.byId) do
        local c = LEVEL[Cockpit.partLevel(e.cond)]
        local art, b = ART["check_" .. id], BLOCKS[id]
        if art then
            carImage(self, s, e.cond and "check_" .. id or "check_" .. id .. "_o", cy, 1, c)
            partHit(id, e, CX + art[1], cy + art[2], art[3], art[4])
        elseif b then
            pill(self, s, MX + b[1], b[2], b[3], b[4], b[5], c)
            if not e.cond then pill(self, s, MX + b[1] + 1.5, b[2] + 1.5, b[3] - 3, b[4] - 3, 1, C.black) end
            partHit(id, e, MX + b[1], b[2], b[3], b[4])
        end
    end
    Screen.drawCheckList(self, s, r, 28, T("IGUI_NEV_Cockpit_CheckOuter"), r.parts.outer)
    Screen.drawCheckList(self, s, r, 540, T("IGUI_NEV_Cockpit_CheckHidden"), r.parts.hidden)
end

---------------------------------------------------------------------------
-- Right: gear, clock, energy mode, range extender
---------------------------------------------------------------------------

local REX = { on = C.blueText, idle = C.dim, noFuel = C.warn, broken = C.crit }

local function rexWhy(r)
    if r.rex ~= "idle" then return r.rex end
    if r.charge then return "charging" end
    return r.powered and "enough" or "off"
end

function Screen.drawRight(self, s, r)
    local gear = DashInfo.gear(r.vehicle)
    local x = 540
    for _, g in ipairs({ "P", "R", "N", "D" }) do
        x = x + text(self, s, g, x, 32, 15, g == gear and C.white or C.faint) + 3
    end
    if r.running then x = x + 9 + text(self, s, "READY", x + 9, 32, 13, C.ok) end
    if r.clock then
        local w = text(self, s, r.clock, 772, 32, 16, C.text, "right")
        -- beside a 12-hour clock there may be little room: smaller
        w = w + 8 + text(self, s, r.temp, 772 - w - 8, 32, 14, C.dim, "right", { max = 772 - w - 8 - x - 6 })
        hit(self, s, 772 - w, 20, w, 24, nil, r.daily.tip)
    end
    text(self, s, T("IGUI_NEV_Cockpit_ModeLabel"), 540, 67, 14, C.dim)
    local modes = Cockpit.modes(self)
    for i, m in ipairs(modes) do
        local align = i == 2 and "center" or (i == 3 and "right" or nil)
        local mx = i == 1 and 540 or (i == 2 and 656 or 772)
        local noFuel = m.mode == "fuel" and r.rex == "noFuel"
        local c = m.active and (noFuel and C.warn or C.white) or (m.reason and C.off or C.mode)
        local label = T(m.text)
        local w = text(self, s, label, mx, 99, 19, c, align, { max = 74 })
        if m.active then
            local left = i == 1 and mx or (i == 2 and mx - w / 2 or mx - w)
            pill(self, s, left + 3, 116, w - 6, 3, 1.5, noFuel and C.warn or C.blue)
        end
        hit(self, s, 540 + (i - 1) * 77.3, 82, 77.3, 40, m.action, function()
            local tip = m.active and noFuel and T("IGUI_NEV_Dash_FuelModeNoFuel") or label
            return m.reason and (tip .. " - " .. T(m.reason)) or tip
        end)
    end
    if r.rex then
        local c = REX[r.rex]
        icon(self, s, "gen", 552, 148, 24, c)
        local lx = 573
        lx = lx + text(self, s, T("IGUI_NEV_Cockpit_Rex"), lx, 148, 15, C.text) + 5
        lx = lx + text(self, s, T("IGUI_NEV_Cockpit_Rex_" .. r.rex), lx, 148, 15, c) + 5
        local why = T("IGUI_NEV_Cockpit_RexWhy_" .. rexWhy(r))
        if lx + width(why, 13, s) <= 774 then text(self, s, why, lx, 148, 13, C.dim) end
        hit(self, s, 540, 134, 232, 28, nil, T("IGUI_NEV_Dash_Rex_" .. r.rex))
    end
end

---------------------------------------------------------------------------
-- Bottom row
---------------------------------------------------------------------------

local DOCK = { "lock", "light", "heat", "trunk", "fridge", "camp" }
local STATE = { on = C.ok, off = C.button, warn = C.warn, bad = C.crit, camp = C.blueText }

function Screen.drawDock(self, s)
    local list = {}
    for _, name in ipairs(DOCK) do
        local b = Cockpit.button(self, name)
        if b then
            b.icon, b.color, b.label = name, STATE[b.state], T(b.text)
            list[#list + 1] = b
        end
    end
    list[#list + 1] = { icon = "more", color = self.nevMore and C.white or C.button, label = T("IGUI_NEV_Cockpit_More"),
                        tip = "IGUI_NEV_Cockpit_MoreTip", action = function() Screen.toggleMore(self) end }
    local w = 744 / #list
    local labels = true         -- all or none: the icons stay on one line
    for _, b in ipairs(list) do
        if width(b.label, 12.5, s) > w - 6 then labels = false end
    end
    for i, b in ipairs(list) do
        local cx = 28 + (i - 0.5) * w
        icon(self, s, b.icon, cx, labels and 212 or 220, 21, b.color)
        if labels then text(self, s, b.label, cx, 233, 12.5, b.color, "center") end
        local tip, label = b.tip, b.label
        hit(self, s, cx - w / 2, 195, w, 51, b.action, function()
            local t = string.sub(tip, 1, 8) == "Tooltip_" and getText(tip) or T(tip)
            return labels and t or (label .. " - " .. t)
        end)
    end
end

---------------------------------------------------------------------------
-- Head-up display (4)
---------------------------------------------------------------------------

-- Four corners on the screen: unlike the other draw calls this one does not add the panel's place
-- (UIElement.DrawTexture with 8 coordinates).
local function quad(self, s, t, c, a, x1, y1, x2, y2, x3, y3, x4, y4)
    local ox, oy = self:getAbsoluteX(), self:getAbsoluteY()
    self:drawTextureAllPoint(t, ox + x1 * s, oy + y1 * s, ox + x2 * s, oy + y2 * s, ox + x3 * s, oy + y3 * s,
        ox + x4 * s, oy + y4 * s, c.r, c.g, c.b, a)
end

local HX, HY = (Screen.W - Screen.HUD_W) / 2, -(Screen.HUD_H + Screen.HUD_GAP)
-- the arc: circle centre, radius, half its opening; ZERO = where neither using nor winning back is (hud_zero is drawn there)
local AX, AY, AR, AH, ZERO = HX + 280, HY + 194.6, 190, math.asin(150 / 190), 0.33

local function onArc(t, radius)
    local th = -AH + 2 * AH * t
    return AX + radius * math.sin(th), AY - radius * math.cos(th)
end

function Screen.drawArc(self, s, frac, c, a)
    local ax = ART.hud_arc
    image(self, s, "hud_arc", HX, HY, ax[3], ax[4], c, 0.24 * a)
    local t0, t1 = ZERO, frac >= 0 and ZERO + (1 - ZERO) * frac or ZERO + ZERO * frac
    if t1 < t0 then t0, t1 = t1, t0 end
    local beam = tex("beam")
    local n = math.ceil((t1 - t0) * 32)
    if beam and t1 - t0 > 0.004 then
        for i = 0, n - 1 do
            local u, w = t0 + (t1 - t0) * i / n, t0 + (t1 - t0) * (i + 1) / n
            local x1, y1 = onArc(u, AR + 12)
            local x2, y2 = onArc(w, AR + 12)
            local x3, y3 = onArc(w, AR - 12)
            local x4, y4 = onArc(u, AR - 12)
            quad(self, s, beam, c, a, x1, y1, x2, y2, x3, y3, x4, y4)
        end
    end
    local zero = ART.hud_zero
    image(self, s, "hud_zero", HX + zero[1], HY + zero[2], zero[3], zero[4], c, a)
end

-- icon, number, km: from x rightwards, or ending at x
local function hudRange(self, s, name, number, x, right, c, a)
    local cy = HY + 101
    local unit = number and "km" or ""
    local str = number or T("IGUI_NEV_Dash_RangeUnlimited")
    local w = 23 + 7 + width(str, 21, s) + (number and 6 + width(unit, 16, s) or 0)
    if right then x = x - w end
    icon(self, s, name, x + 11.5, cy, 23, c, a)
    x = x + 30
    x = x + text(self, s, str, x, cy, 21, c, nil, { shadow = true, a = a }) + 6
    if number then text(self, s, unit, x, cy + 1, 16, c, nil, { shadow = true, a = a }) end
end

function Screen.hudColor(r) return r.snowing and C.snow or C.white end

-- everything but the arc, which moves every frame
function Screen.drawHud(self, s, r, a)
    local base = Screen.hudColor(r)
    local shadow = ART.hud_shadow
    image(self, s, "hud_shadow", CX - shadow[3] / 2, HY - 12, shadow[3], shadow[4], C.white, a)
    local kmh = tostring(r.kmh)
    digits(self, s, kmh, CX - digitsWidth(kmh, "v") / 2, HY + 19, "v", base, a, true)
    -- gear, snowflake, km/h, clock: one centred line
    local cy = HY + 98
    local gear = DashInfo.gear(r.vehicle)
    local opts = { shadow = true, a = a }
    local w = width(gear, 20, s) + (r.snowing and 22 or 0) + 10 + width("km/h", 16, s) + 10 + width(r.clock, 16, s)
    local x = CX - w / 2
    x = x + text(self, s, gear, x, cy, 20, base, nil, opts)
    if r.snowing then
        icon(self, s, "snow", x + 13, cy, 18, base, a)
        x = x + 22
    end
    x = x + 10
    x = x + text(self, s, "km/h", x, cy, 16, base, nil, opts) + 10
    text(self, s, r.clock, x, cy, 16, base, nil, opts)
    local v = r.vehicle
    if v:isRegulator() then
        local ring = ART.ring
        image(self, s, "ring", HX + 346, HY + 35, ring[3], ring[4], C.ring, a)
        text(self, s, tostring(v:getRegulatorSpeed()), HX + 374, HY + 63, 18, base, "center", { shadow = true, a = a, max = 36 })
    end
    if r.tips[1] then icon(self, s, "warn", HX + 191, HY + 55, 30, C.warn, a) end
    local soc, fuel = DashInfo.socLevel(r.soc), DashInfo.fuelLevel(r.fuel)
    hudRange(self, s, "bat", tostring(r.evKm), HX + 170, true, soc == "ok" and base or LEVEL[soc], a)
    hudRange(self, s, "fuel", not r.unlimited and tostring(r.fuelKm) or nil, HX + 390, false, fuel == "ok" and base or LEVEL[fuel], a)
end

---------------------------------------------------------------------------
-- "More" (3.5)
---------------------------------------------------------------------------

local More = ISPanel:derive("NEVLiL6MorePanel")
Screen.More = More
More.W, More.ROW, More.TRIP = 270, 58, 76

function Screen.toggleMore(self)
    if self.nevMore then return Screen.closeMore(self) end
    local m = More:new(0, 0, 10, 10)
    m:initialise()
    m:instantiate()
    m:noBackground()
    m.owner = self
    self.nevMore = m
    Screen.placeMore(m)
    m:addToUIManager()
end

function Screen.closeMore(self)
    if not self.nevMore then return end
    self.nevMore:removeFromUIManager()
    self.nevMore = nil
end

-- Above the screen's right end, clear of the head-up display: beside it, or above it where the player's screen has
-- no room beside it.
function Screen.placeMore(m)
    local self = m.owner
    local L, num = self.nevLayout, self.playerNum or 0
    local s = L.s
    local w, h = More.W * s, (More.ROW * 4 + More.TRIP + 12) * s
    local right = getPlayerScreenLeft(num) + getPlayerScreenWidth(num)
    local x, y = math.min(L.x + 690 * s, right - w), L.y - 12 * s - h
    if x < L.x + (HX + Screen.HUD_W) * s then y = y - (Screen.HUD_H + Screen.HUD_GAP) * s end
    m:setX(x)
    m:setY(math.max(getPlayerScreenTop(num), y))
    m:setWidth(w)
    m:setHeight(h)
end

-- never thinner than a pixel of the screen: a thinner one is rounded away
local function rule(m, s, y) pill(m, s, 1, y, More.W - 2, math.max(1, 1 / s), 0, C.line) end

local AIR = { on = C.ok, unsealed = C.warn, off = C.dim }

function Screen.moreRows(self, r)
    local rows = {}
    local function add(name, key, value, color, action)
        rows[#rows + 1] = { icon = name, label = T(key), value = value, color = color, action = action }
    end
    local rex = r.rex or "broken"
    add("gen", "IGUI_NEV_Cockpit_Rex", T("IGUI_NEV_Cockpit_Rex_" .. rex) .. "  " .. T("IGUI_NEV_Cockpit_RexWhy_" .. rexWhy(r)), REX[rex])
    local air = NEVLib.AirFilter.state(r.vehicle)
    add("air", "IGUI_NEV_Cockpit_Air", T("IGUI_NEV_Cockpit_Air_" .. air), AIR[air])
    add("plug", "IGUI_NEV_Cockpit_V2L", not r.v2l and T("IGUI_NEV_Cockpit_V2LOff")
        or (r.v2lHours and T("IGUI_NEV_Cockpit_V2LHours", Cockpit.hoursText(r.v2lHours)) or T("IGUI_NEV_Cockpit_V2LOn")), r.v2l and C.ok or C.dim)
    local b = Cockpit.button(self, "screen")
    add("screen", b.text, T(b.none and "IGUI_NEV_Cockpit_NotFitted" or (b.state == "on" and "IGUI_NEV_Cockpit_On" or "IGUI_NEV_Cockpit_Off")),
        b.state == "on" and C.ok or C.dim, not b.none and b.action or nil)
    return rows
end

function Screen.drawMore(m)
    local self = m.owner
    if not (self.vehicle and self.nevLayout and ISUIHandler.allUIVisible) then return end
    local s = self.nevLayout.s
    local r = Screen.read(self)
    m.nevHits = {}
    local W, H = More.W, More.ROW * 4 + More.TRIP + 12
    pill(m, s, 0, 0, W, H, 22, C.edge)
    pill(m, s, 1, 1, W - 2, H - 2, 21, C.black)
    for i, row in ipairs(Screen.moreRows(self, r)) do
        local cy = 6 + (i - 0.5) * More.ROW
        if i > 1 then rule(m, s, cy - More.ROW / 2) end
        icon(m, s, row.icon, 28, cy, 25, row.color == C.dim and C.button or row.color)
        local w = text(m, s, row.label, 54, cy, 16, C.text, nil, { max = 100 })
        text(m, s, row.value, W - 16, cy, 14, row.color, "right", { max = W - 54 - w - 28 })
        if row.action then hit(m, s, 0, cy - More.ROW / 2, W, More.ROW, row.action) end
    end
    local y = 6 + More.ROW * 4
    rule(m, s, y)
    text(m, s, T("IGUI_NEV_Cockpit_Trip"), 16, y + 21, 14, C.dim)
    local t = self.nevTrip
    if not t then
        text(m, s, T("IGUI_NEV_Cockpit_TripNone"), 16, y + 47, 15, C.dim, nil, { max = W - 32 })
        return
    end
    text(m, s, T("IGUI_NEV_Cockpit_TripKm", string.format("%.1f", t.km)), 16, y + 47, 15, C.text, nil, { max = 78 })
    text(m, s, T("IGUI_NEV_Cockpit_TripKWh", string.format("%.1f", t.kwh)), W / 2, y + 47, 15, C.ok, "center", { max = 78 })
    text(m, s, T("IGUI_NEV_Cockpit_TripFuel", string.format("%.1f", t.fuelL)), W - 16, y + 47, 15, C.blueText, "right", { max = 78 })
end

local drawMore = Util.guardKeep("l6ScreenMore", Screen.drawMore)
function More:render() drawMore(self) end
function More:onMouseDown(x, y)
    local h = Dashboard.hitAt(self, x, y)
    if h and h.action then Dashboard.runAction(h.action) end
    return true
end

---------------------------------------------------------------------------
-- The look (NEVLib/DashSkin)
---------------------------------------------------------------------------

function Screen.read(self)
    local r = Cockpit.read(self)
    if not r.paint then r.paint = Screen.paint(r.vehicle) end
    return r
end

-- From behind while driving, until STOP_MS after it stopped; from above otherwise. The check view ends when it moves.
function Screen.updateView(self, r)
    local now = Dashboard.clock
    local kmh = math.abs(r.vehicle:getCurrentSpeedKmHour())
    if kmh > Screen.MOVE_KMH then self.nevMovedAt = now end
    if kmh > DashInfo.MOVING_KMH then self.nevCheck = nil end
    self.nevRear = r.running and not r.charge and self.nevMovedAt ~= nil and now - self.nevMovedAt < Screen.STOP_MS
end

function Screen.drawFrame(self)
    Dashboard.tick(self.playerNum)
    local num = self.playerNum or 0
    if not self.nevLayout or self.nevLayout.key ~= Screen.layoutKey(num) then Screen.applyLayout(self) end
    local L = self.nevLayout
    Screen.setOuter(self, L, self.vehicle:isEngineRunning())
    image(self, L.s, "panel", 0, 0, Screen.W, Screen.H, C.white, 1)
end

-- Everything but the arc and the tooltip, with the hit areas.
function Screen.drawPicture(self, s, r, flick)
    self.nevHits = {}
    if self.nevCheck then
        Screen.drawCheck(self, s, r)
    else
        Screen.drawCar(self, s, r)
        Screen.drawHead(self, s, r)
        Screen.drawKey(self, s, r)
        Screen.drawBars(self, s, r)
        Screen.drawRight(self, s, r)
    end
    Screen.drawDock(self, s)
    -- off: the whole screen darker; a crash: it flickers
    local dark = (r.powered or r.charge or r.refuel) and 0 or 0.3
    dark = math.max(dark, (1 - flick) * 0.6)
    if dark > 0 then image(self, s, "panel_mask", 0, 0, Screen.W, Screen.H, C.black, dark) end
    if not self.nevCheck then Screen.drawTip(self, s, r) end
    if r.running then Screen.drawHud(self, s, r, flick) end
end

-- The picture as a list. An error on the way leaves nothing behind: not the pen, and no
-- hit areas, as nothing is seen of them.
local function record(self, s, r)
    local list = setmetatable({}, Pen)
    self.nevPicture = nil
    REC = list
    local ok, err = pcall(Screen.drawPicture, self, s, r, 1)
    REC = nil
    if not ok then
        self.nevHits = {}
        error(err, 0)
    end
    return list
end

function Screen.drawContents(self)
    local L = self.nevLayout
    local s = L.s
    local r = Screen.read(self)
    Screen.updateView(self, r)
    self.nevRegen = Dashboard.regen(self)
    local flick = self:nevFlickAlpha(1)
    local changed = Cockpit.changed(self)
    if flick ~= 1 or self.nevRegen or r.charge or r.rangeLevel == "crit" then   -- something blinks or moves
        self.nevPicture = nil
        Screen.drawPicture(self, s, r, flick)
    else
        local p = self.nevPicture
        if not (p and not changed and p.r == r and p.L == L and p.rear == self.nevRear and p.check == self.nevCheck and p.more == self.nevMore) then
            local list = record(self, s, r)
            p = { r = r, L = L, rear = self.nevRear, check = self.nevCheck, more = self.nevMore, list = list }
            self.nevPicture = p
        end
        replay(self, p.list)
    end
    if r.running then Screen.drawArc(self, s, Cockpit.power(self), Screen.hudColor(r), flick) end
    Dashboard.drawTooltip(self, L)
end

-- A click may have changed what a button shows.
function Screen.click(self, x, y)
    self.nevPicture = nil
    return Dashboard.click(self, x, y)
end

function Screen.close(self)
    Screen.closeMore(self)
    Cockpit.close(self)
    self.nevCheck, self.nevRear, self.nevMovedAt, self.nevPicture = nil, nil, nil, nil
end

NEVLib.DashSkin.register("NEV_LiL6", Screen)

return Screen

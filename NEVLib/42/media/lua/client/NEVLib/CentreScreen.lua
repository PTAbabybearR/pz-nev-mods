-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib：没有传统仪表屏的车用的一套外观（NEVLib/DashSkin）：中控屏在原版仪表盘的位置，驾驶时常驻；抬头显示在它上方，
-- 通电才有。车型包只给自己的东西：车的图片、车漆名单、车轮和车灯的位置。
--   NEVLib.CentreScreen.new({
--       name = "NEV_LiL6",             登记里 dashSkin 写的名字
--       folder = "NEV_LiL6/screen",    车的图片：media/ui/<folder>/car_*.png、check_*.png
--       art = { 图名 = { x, y, 宽, 高 } },   图片位置，从车的中心算
--       paints = { "silver", ... },    皮肤贴图名里的漆名；认不出时用第一个
--       blocks = { TireFrontLeft = { x, y, 宽, 高, 圆角 }, ... },   体检图里画成色块的零件
--       以下都可省，不写就和核心库默认的一样：
--       colors = { text = "f2f4f6", ... },  只写要换的颜色（6 位十六进制、{ r = 0.1, g = 0.2, b = 0.3 } 或 { 0.1, 0.2, 0.3 }，0–1），键名见下面的 DEFAULT。
--                                       hud 是抬头显示的字，没写跟 white；modeLine 是选中的能源模式下面那道线，没写跟 blue
--       panel = { big = "NEV_X/screen/panel", small = "NEV_X/screen/panel_small" },   底板，media/ui/ 下的路径，不带 .png，可以带子目录也可以不带；
--                                       关机压暗用同名加 _mask 的遮罩。两种大小各给各的，没给的那种用默认
--       digits = { folder = "NEV_X/screen", art = { dr_0 = { 0, 0, 宽, 高 }, ... } },   续航大数字的字形：dr_0–dr_9 和 dr_dot；
--                                       folder 不写时字形直接放在 media/ui/ 下
--       floor = { image = "NEV_X/screen/floor", a = 0.5 },   俯视图和体检图车下的光斑：换图、调浓度，两项都可省
--   })
-- 颜色表只给字、色块和图标着色；底板和抬头显示的阴影是有颜色的图，一律按原色画。车外的充电条（NEVLib/ChargeUI）不跟着换。
-- 旁边打开的「更多」和选项列表（NEVLib/ChoiceList）取同一份颜色。
-- 只管外观：显示什么、点了做什么由 NEVLib/Cockpit 和 NEVLib/DashInfo 定。两部分都由驾驶位的面板（NEVLib/DashPanel）画：
-- 面板和中控屏一样大，抬头显示画在它的上沿以外，那里的鼠标不归面板，点击照常落到游戏里。「更多」是单独的小面板。
-- 两种大小（沙盒选项 DashSize）：默认，以及和原版仪表盘一样大的 small。画法只有一份，不同的数写在各自的表里（下面的 g，
-- 也就是面板的 nevSkin）：单位是像素，乘 L.s。车和抬头显示各有自己的单位，再乘 K 和 HUD_K。公用图片的位置在 CentreScreenArt。
require "ISUI/ISPanel"
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/DashInfo"
require "NEVLib/Dashboard"
require "NEVLib/DashSkin"
require "NEVLib/Cockpit"
require "NEVLib/SkinDraw"
require "NEVLib/ChoiceList"

local Util, DashInfo, Dashboard, Cockpit = NEVLib.Util, NEVLib.DashInfo, NEVLib.Dashboard, NEVLib.Cockpit
local Choices = NEVLib.Choices
local ART = require "NEVLib/CentreScreenArt"
local SkinDraw = NEVLib.SkinDraw
local D = SkinDraw.new("NEVLib/screen", ART)
local round, width, text, pill, hit, quad, blink, rgb = SkinDraw.round, SkinDraw.width, SkinDraw.text, SkinDraw.pill,
    SkinDraw.hit, SkinDraw.quad, SkinDraw.blink, SkinDraw.rgb
local tex, image, icon, digits, digitsWidth = D.tex, D.image, D.icon, D.digits, D.digitsWidth
local T = Util.text

-- 所有车共用的部分，每台车的外观都从这里继承
local Screen = { showsRefuel = true, trip = true }
NEVLib.CentreScreen = Screen

Screen.HUD_W, Screen.HUD_H, Screen.HUD_GAP = 560, 122, 6
Screen.MAX_SHARE = 0.4          -- of the player's screen height, both together

-- The default size
Screen.W, Screen.H, Screen.K, Screen.HUD_K = 800, 246, 1, 1
Screen.fit = SkinDraw.scaleDefault
Screen.HEAD = { x = 28, y = 31, size = 17.5, max = 200, charging = "IGUI_NEV_Cockpit_Charging", camping = "IGUI_NEV_Cockpit_Camping",
                nx = 27, ny = 45, nk = 1, gap = 8, uy = 82, usize = 22.5, umax = 220, fy = 71, fsize = 37.5, hit = { 28, 42, 205, 56 } }
Screen.KEY = { x = 251, y = 31, size = 18, area = 26 }
Screen.BAR = { bat = 130, fuel = 163, icon = 38, isize = 20, tri = 53, tw = 10, th = 12, px = 26, pw = 40, half = 14,
               x = 69, w = 133, right = 260, size = 18.75, hw = 194 }
Screen.TYRES = { size = 18.75, hw = 20, hh = 12, tipY = 62,     -- x from the middle, y; tipY: the front ones' height below a tip
                 rear = { { -97, 86 }, { 97, 86 }, { -70, 160 }, { 70, 160 } },
                 top = { { -88, 50 }, { 88, 50 }, { -88, 150 }, { 88, 150 } } }
-- gap: between the key and the gear; a wider tip is up to `wide` from `left` on and takes the gear's and clock's place
Screen.TIP = { y = 12, h = 32, size = 18.75, pad = 52, icon = 24, isize = 18, text = 38, gap = 268, wide = 268, left = 266 }
Screen.LIST = { left = 28, right = 540, w = 232, size = 18.75 }
Screen.RIGHT = { x = 540, r = 772, y = 32, gear = 17.5, ggap = 2, ready = 13.75, clock = 18.75, temp = 15, ch = 24,
                 label = 67, my = 99, msize = 23.75, mmax = 74, line = 116, inset = 3, mhit = 82, mh = 40,
                 ry = 148, ricon = 12, risize = 24, rx = 33, rsize = 18.75, rgap = 5, why = 15, rh = 28 }
Screen.DOCK = { x = 28, y = 195, k = 1.25 }
Screen.MORE = { W = 310, ROW = 58, TRIP = 76, icon = 28, isize = 25, x = 54, size = 20, value = 17.5, title = 21,
                tsize = 17.5, line = 47, lsize = 18.75 }

-- The small size: as wide as the vanilla dashboard. Left out for room, and where it still is: READY (the head-up display
-- shows only then), the word "energy mode", why the range extender rests ("More"), the buttons' names (their tooltips).
local Small = {}
Small.W, Small.H, Small.K, Small.HUD_K = SkinDraw.SMALL_W, 150, 0.6, 0.85
Small.fit = SkinDraw.scaleSmall
Small.HEAD = { x = 18, y = 19, size = 16, max = 154, charging = "IGUI_NEV_Cockpit_ChargingShort", camping = "IGUI_NEV_Cockpit_CampingShort",
               nx = 17, ny = 29, nk = 0.65, gap = 6, uy = 51, usize = 17, umax = 170, fy = 46, fsize = 24, hit = { 18, 30, 172, 32 } }
Small.KEY = { x = 184, y = 19, size = 17, area = 24 }
Small.BAR = { bat = 76, fuel = 100, icon = 27, isize = 18, tri = 39, tw = 8, th = 10, px = 17, pw = 32, half = 11,
              x = 53, w = 86, right = 192, size = 17, hw = 142 }
Small.TYRES = { size = 16 / Small.K, hw = 25, hh = 18, tipY = 76,
                rear = { { -92, 82 }, { 92, 82 }, { -76, 156 }, { 76, 156 } },
                top = { { -72, 50 }, { 72, 50 }, { -72, 150 }, { 72, 150 } } }
Small.TIP = { y = 6, h = 27, size = 16, pad = 44, icon = 19, isize = 17, text = 32, gap = 150, wide = 334, left = 200, short = true }
Small.LIST = { left = 18, right = 354, w = 180, size = 16, rows = 4, title = 18, top = 42, step = 22, plain = true }
Small.RIGHT = { x = 356, r = 534, y = 19, gear = 17, ggap = 1, clock = 17, temp = 15, ch = 22,
                my = 52, msize = 19, mmax = 54, line = 66, inset = 2, mhit = 37, mh = 34,
                ry = 93, ricon = 10, risize = 21, rx = 27, rsize = 17, rgap = 6, rmax = 84, rh = 24 }
Small.DOCK = { x = 18, y = 119, k = 0 }
Small.MORE = { W = 300, ROW = 44, TRIP = 66, icon = 24, isize = 21, x = 44, size = 17, value = 16, title = 18,
               tsize = 16, line = 44, lsize = 16 }

local MW = 300                  -- the middle part's width
for _, g in ipairs({ Screen, Small }) do
    g.CX = g.W / 2 / g.K        -- the middle, and the middle part's left edge, in the car's units
    g.MX = g.CX - MW / 2
    g.HX = g.W / 2 / g.HUD_K - Screen.HUD_W / 2     -- the head-up display's left edge, in its own
end

local FIT = 0.8                  -- a text that would have to shrink below this is left out

-- 底板、抬头显示的阴影这种自带颜色的图按原色画，不拿颜色表去乘：换了 white 也不会把底板染色
local WHITE = { r = 1, g = 1, b = 1 }

local DEFAULT = {
    text = rgb("f2f4f6"), dim = rgb("8b9199"), icon = rgb("c5cad0"), button = rgb("a5abb2"), faint = rgb("5b6067"),
    off = rgb("43474c"), mode = rgb("7d838a"), ok = rgb("3fe08a"), warn = rgb("ffb02e"), crit = rgb("ff4d4d"),
    blue = rgb("4c8bff"), blueText = rgb("6ea0ff"), ring = rgb("3d7dff"), red = rgb("ff3b30"), snow = rgb("ff9a2e"),
    white = rgb("ffffff"), black = rgb("030405"), track = rgb("26292d"), edge = rgb("2b2f34"), line = rgb("1e2125"),
    regen = DashInfo.COLORS.regen, charge = DashInfo.COLORS.charge, hacked = DashInfo.COLORS.orange,
    pill = rgb("2b2007"), pillEdge = rgb("7a5a20"), pillCrit = rgb("2b0a0a"), pillCritEdge = rgb("8a2a2a"),
}
DEFAULT.hud, DEFAULT.modeLine = DEFAULT.white, DEFAULT.blue
Screen.DEFAULT_COLORS = DEFAULT

-- 颜色表和按状态取色的几张表，跟着这台车的外观走（面板的 nevSkin.palette），画的时候现取
local function palette(C)
    return {
        C = C,
        LEVEL = { ok = C.ok, warn = C.warn, crit = C.crit, none = C.crit },
        KEY = { hacked = C.hacked, warn = C.warn, on = C.ok, off = C.text },
        CHECK = { title = C.dim, text = C.text, track = C.track, ok = C.ok, warn = C.warn, crit = C.crit, none = C.crit },
        REX = { on = C.blueText, idle = C.dim, noFuel = C.warn, broken = C.crit },
        STATE = { on = C.ok, off = C.button, warn = C.warn, bad = C.crit, camp = C.blueText },
        AIR = { on = C.ok, unsealed = C.warn, off = C.dim },
    }
end
Screen.palette = palette(DEFAULT)
Screen.colors, Screen.radius = DEFAULT, 22    -- for the panels that open beside it (NEVLib/ChoiceList)

-- 一张图：media/ui/<路径>.png，路径可以带子目录，也可以只是 media/ui/ 下的文件名
local function picture(path)
    local folder, name = string.match(path, "^(.*)/([^/]+)$")
    if not name then folder, name = nil, path end
    return { draw = SkinDraw.new(folder, {}), name = name }
end
-- 默认的底板（关机压暗的遮罩是同名加 _mask）、车下的光斑、续航大数字
Screen.PANEL = { draw = D, name = "panel" }
Screen.FLOOR = { draw = D, name = "floor" }
Screen.DIGITS = D
Small.PANEL = Screen.PANEL      -- 小尺寸的底板单独给：车只换了大的，小的还是默认

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

-- how far the head-up display reaches above the screen
local function above(g) return (Screen.HUD_H + Screen.HUD_GAP) * g.HUD_K end

function Screen.scale(num, g)   -- both parts together: at most MAX_SHARE of the player's screen height
    return g.fit(num, g.W, g.H + above(g), Screen.MAX_SHARE)
end

function Screen.applyLayout(self)
    local g = self.nevSkin
    SkinDraw.place(self, Screen.scale(self.playerNum or 0, g), g.W, g.H)
    if self.nevMore then Screen.placeMore(self.nevMore) end
end

-- What other mods read as the dashboard's frame: with the head-up display when it shows (DashPanel.getX ...).
function Screen.setOuter(self, L, hud)
    if not hud then
        self.nevOuter = nil
    elseif not self.nevOuter then
        local up = above(self.nevSkin) * L.s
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
    local g, P = self.nevSkin.HEAD, self.nevSkin.palette
    local C, LEVEL = P.C, P.LEVEL
    local label, number, unit, color, tip = T("IGUI_NEV_Cockpit_Range"), tostring(r.rangeKm), "km", C.dim, rangeTip(r)
    local big = C.text
    if r.charge then
        label, tip = Cockpit.chargeText(r.charge, g.charging, r.rangeKm)
        number, unit, color = tostring(round(r.soc * 100)), "%", C.ok
    elseif r.refuel then
        label, color = T("IGUI_NEV_Cockpit_Refuelling"), C.blueText
        number, unit = string.format("%.1f", r.refuel.litres), T("IGUI_NEV_Cockpit_OfLitres", string.format("%.0f", r.refuel.cap))
        tip = nil
    elseif r.campHours then
        label, color = T(g.camping), C.blueText
        number, unit = Cockpit.hoursText(r.campHours), T("IGUI_NEV_Cockpit_Hours")
        tip = r.campRex and T("IGUI_NEV_Cockpit_CampNoRex") or nil
    elseif r.unlimited then
        number, unit = nil, T("IGUI_NEV_Dash_RangeUnlimited")
    else
        big = r.rangeLevel == "ok" and C.text or LEVEL[r.rangeLevel]
        if r.rangeLevel == "crit" and not blink() then number, unit = "", "" end
    end
    text(self, s, label, g.x, g.y, g.size, color, nil, { max = g.max })
    if number then
        local w = self.nevSkin.DIGITS.digits(self, s, number, g.nx, g.ny, "r", big, nil, nil, g.nk)
        if unit ~= "" then text(self, s, unit, g.nx + w + g.gap, g.uy, g.usize, C.dim, nil, { max = g.umax - w }) end
    else
        text(self, s, unit, g.x, g.fy, g.fsize, C.text, nil, { max = g.umax })
    end
    if tip then hit(self, s, g.hit[1], g.hit[2], g.hit[3], g.hit[4], nil, tip) end
end

function Screen.drawKey(self, s, r)
    local k = Cockpit.key(self, r)
    local g = self.nevSkin.KEY
    icon(self, s, k.icon, g.x, g.y, g.size, self.nevSkin.palette.KEY[k.state])
    hit(self, s, g.x - g.area / 2, g.y - g.area / 2, g.area, g.area, k.action, k.tip)
end

-- o: icon, side, sideTip, frac, color, ring, regen, charging, tip, percent colour
function Screen.drawBar(self, s, cy, o)
    local g, C = self.nevSkin.BAR, self.nevSkin.palette.C
    icon(self, s, o.icon, g.icon, cy, g.isize, C.icon)
    if o.side then
        image(self, s, "tri_" .. o.side, g.tri, cy - g.th / 2, g.tw, g.th, C.warn)
        hit(self, s, g.px, cy - g.half, g.pw, 2 * g.half, nil, T(o.sideKey, T(o.side == "right" and "IGUI_NEV_Cockpit_PortRight" or "IGUI_NEV_Cockpit_PortLeft")))
    end
    local x, w, h = g.x, g.w, 4
    if o.ring then
        pill(self, s, x - 5, cy - 7, w + 10, 14, 7, C.ring)
        pill(self, s, x - 3.5, cy - 5.5, w + 7, 11, 5.5, C.black)
    end
    pill(self, s, x, cy - h / 2, w, h, h / 2, C.track)
    local fw = w * Util.clamp(o.frac, 0, 1)
    if fw > 0 then
        local g = getTexture("media/ui/NEVLib/glow.png")
        if g then SkinDraw.out(self):drawTextureScaled(g, (x - 5) * s, (cy - 8) * s, (fw + 10) * s, 16 * s, 0.35, o.color.r, o.color.g, o.color.b) end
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
    text(self, s, string.format("%d%%", round(Util.clamp(o.frac, 0, 1) * 100)), g.right, cy, g.size, o.percent, "right")
    hit(self, s, x, cy - g.half, g.hw, 2 * g.half, nil, o.tip)
end

function Screen.drawBars(self, s, r)
    local v, P = r.vehicle, self.nevSkin.palette
    local C, LEVEL = P.C, P.LEVEL
    local level = DashInfo.socLevel(r.soc)
    Screen.drawBar(self, s, self.nevSkin.BAR.bat, {
        icon = "bat", side = DashInfo.chargePortSide(v), sideKey = "IGUI_NEV_Cockpit_ChargePort", frac = r.soc,
        color = LEVEL[level], percent = level == "ok" and C.text or LEVEL[level],
        regen = self.nevRegen, charging = r.charge ~= nil and not r.charge.held,
        tip = function() return T("IGUI_NEV_Dash_BatteryTip", string.format("%.1f", r.soc * r.cap), string.format("%.1f", r.cap), tostring(round(r.soc * 100))) end,
    })
    local flevel = DashInfo.fuelLevel(r.fuel)
    local frac = r.refuel and r.refuel.cap > 0 and r.refuel.litres / r.refuel.cap or r.fuel
    Screen.drawBar(self, s, self.nevSkin.BAR.fuel, {
        icon = "fuel", side = DashInfo.fuelPortSide(v), sideKey = "IGUI_NEV_Cockpit_FuelPort", frac = frac, ring = r.rex == "on",
        color = flevel == "ok" and C.blue or LEVEL[flevel], percent = flevel == "ok" and C.text or LEVEL[flevel],
        tip = function() return T("IGUI_NEV_Dash_FuelTip", string.format("%.1f", r.fuelL), string.format("%.0f", r.fuelCap), tostring(round(r.fuel * 100))) end,
    })
end

---------------------------------------------------------------------------
-- Middle: the car
---------------------------------------------------------------------------

-- in the car's own units: drawn with s * K
local PATCHES = { DoorFrontLeft = "fl", DoorFrontRight = "fr", DoorRearLeft = "rl", DoorRearRight = "rr", TrunkDoor = "trunk" }
local PATCH_ORDER = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "TrunkDoor" }

-- A picture whose place is relative to the car's centre.
local function carImage(self, s, name, cy, k, c, a)
    self.nevSkin.pictures.placed(self, s, name, self.nevSkin.CX, cy, k, c, a)
end

-- frontY, rearY: other heights, where a tip or the charging cable is in their place
function Screen.drawTyres(self, s, r, where, frontY, rearY)
    local g, CX, C = self.nevSkin.TYRES, self.nevSkin.CX, self.nevSkin.palette.C
    for i, t in ipairs(r.tyres) do
        local p = g[where][i]
        local px, py = CX + p[1], (i > 2 and rearY or i <= 2 and frontY) or p[2]
        local none = t.level == "none"
        text(self, s, none and "--" or string.format("%.1f", t.bar), px, py, g.size,
            (none or t.flat) and C.crit or (t.level == "low" and C.warn or C.text), "center")
        hit(self, s, px - g.hw, py - g.hh, 2 * g.hw, 2 * g.hh, nil, function()
            local name = Cockpit.partName(r.vehicle, t.id)
            if none then return T("IGUI_NEV_Cockpit_TyreTipNone", name) end
            return T("IGUI_NEV_Cockpit_TyreTip", name, tostring(round(t.psi)))
        end)
    end
end

function Screen.drawNear(self, s, r, top, tip)
    if not r.near then return end
    local C = self.nevSkin.palette.C
    for _, side in ipairs({ "f", "b", "l", "r" }) do
        local a = r.near[side]
        if a then image(self, s, "near_" .. side, self.nevSkin.MX, (side == "f" and top and not tip) and -40 or 0, MW, 194, C.red, a) end
    end
end

-- 车下的光斑。按黑底画的：放到浅色底板上的车可以换图或调淡（Screen.new 的 floor）
function Screen.drawFloor(self, s, CX)
    local f = self.nevSkin.FLOOR
    f.draw.image(self, s, f.name, CX - 95, 5, 190, 190, nil, f.a)
end

function Screen.drawCar(self, s, r)
    local tip = r.tips[1] ~= nil
    local paint = r.paint
    local CX, MX, C = self.nevSkin.CX, self.nevSkin.MX, self.nevSkin.palette.C
    if self.nevRear then
        image(self, s, "road", MX, 0, MW, 194)
        image(self, s, "shadow", CX - 65, 171, 130, 26)
        carImage(self, s, "car_" .. paint .. "_rear", 71, 1)
        Screen.drawTyres(self, s, r, "rear")
    else
        local k, cy = tip and 0.72 or 1, tip and 117 or 105
        Screen.drawFloor(self, s, CX)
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
        Screen.drawTyres(self, s, r, "top", tip and self.nevSkin.TYRES.tipY or nil, side and 124 or nil)
    end
    Screen.drawNear(self, s, r, not self.nevRear, tip)
end

-- The first tip's text, the tip's width and the room it has: on the small size it may cover the gear and the outside
-- temperature, never the clock (whose tooltip has the temperatures and the date).
local function tipText(self, s, r)
    if not r.tips[1] then return nil, 0, 0 end
    local g, str = self.nevSkin.TIP, r.tips[1]
    if #r.tips > 1 then str = str .. "  " .. (g.short and "+" .. (#r.tips - 1) or T("IGUI_NEV_Cockpit_MoreTips", tostring(#r.tips))) end
    local wide = g.wide - (g.short and r.clock and width(r.clock, self.nevSkin.RIGHT.clock, s) + 8 or 0)
    return str, math.min(width(str, g.size, s), wide - g.pad) + g.pad, wide
end

local function tipCrit(r) return r.tips[1] ~= nil and r.tipAbout[1].crit == true end

function Screen.drawTip(self, s, r)
    local str, w, wide = tipText(self, s, r)
    if not str then return end
    local g, C = self.nevSkin.TIP, self.nevSkin.palette.C
    local crit = tipCrit(r)
    local c = crit and C.crit or C.warn
    local x = w <= g.gap and (self.nevSkin.W - w) / 2 or g.left + (wide - w) / 2
    local cy = g.y + g.h / 2
    pill(self, s, x, g.y, w, g.h, g.h / 2, crit and C.pillCritEdge or C.pillEdge)
    pill(self, s, x + 1, g.y + 1, w - 2, g.h - 2, g.h / 2 - 1, crit and C.pillCrit or C.pill)
    icon(self, s, "warn", x + g.icon, cy, g.isize, c)
    text(self, s, str, x + g.text, cy, g.size, c, nil, { max = wide - g.pad })
    local tips = r.tips
    hit(self, s, x, g.y, w, g.h, nil, function() return table.concat(tips, "\n") end)
end

---------------------------------------------------------------------------
-- The check view: in the place of the left, middle and right parts
---------------------------------------------------------------------------

function Screen.drawCheck(self, s0, r)
    local g = self.nevSkin
    local P = g.palette
    local s, CX, MX, cy = s0 * g.K, g.CX, g.MX, 105
    local function back() self.nevCheck = nil end
    hit(self, s, MX, 0, MW, 194, back, T("IGUI_NEV_Cockpit_CheckClose"))
    Screen.drawFloor(self, s, CX)
    carImage(self, s, "check_body", cy, 1)
    local function partHit(id, e, x, y, w, h)
        hit(self, s, x, y, w, h, back, function()
            local name = Cockpit.partName(r.vehicle, id)
            if not e.cond then return T("IGUI_NEV_Cockpit_PartNone", name) end
            return T("IGUI_NEV_Cockpit_PartTip", name, tostring(round(e.cond)))
        end)
    end
    for id, e in pairs(r.parts.byId) do
        local c = P.LEVEL[Cockpit.partLevel(e.cond)]
        local art, b = g.art["check_" .. id], g.blocks[id]
        if art then
            carImage(self, s, e.cond and "check_" .. id or "check_" .. id .. "_o", cy, 1, c)
            partHit(id, e, CX + art[1], cy + art[2], art[3], art[4])
        elseif b then
            pill(self, s, MX + b[1], b[2], b[3], b[4], b[5], c)
            if not e.cond then pill(self, s, MX + b[1] + 1.5, b[2] + 1.5, b[3] - 3, b[4] - 3, 1, P.C.black) end
            partHit(id, e, MX + b[1], b[2], b[3], b[4])
        end
    end
    local o = g.LIST
    SkinDraw.checkList(self, s0, r, o.left, o.w, T("IGUI_NEV_Cockpit_CheckOuter"), r.parts.outer, P.CHECK, o)
    SkinDraw.checkList(self, s0, r, o.right, o.w, T("IGUI_NEV_Cockpit_CheckHidden"), r.parts.hidden, P.CHECK, o)
end

---------------------------------------------------------------------------
-- Right: gear, clock, energy mode, range extender
---------------------------------------------------------------------------

local function rexWhy(r)
    if r.rex ~= "idle" then return r.rex end
    if r.charge then return "charging" end
    return r.powered and "enough" or "off"
end

function Screen.drawRight(self, s, r)
    local g, P = self.nevSkin.RIGHT, self.nevSkin.palette
    local C = P.C
    local left, right = g.x, g.r
    local _, tipW = tipText(self, s, r)
    local free, x = tipW <= self.nevSkin.TIP.gap, left      -- else the tip lies over the gear and the temperature
    if free then
        local gear = DashInfo.gear(r.vehicle)
        for _, l in ipairs({ "P", "R", "N", "D" }) do
            x = x + text(self, s, l, x, g.y, g.gear, l == gear and C.white or C.faint) + g.ggap
        end
        if g.ready and r.running then x = x + 6 + text(self, s, "READY", x + 6, g.y, g.ready, C.ok) end
    end
    if r.clock then
        local w = text(self, s, r.clock, right, g.y, g.clock, C.text, "right", { max = right - x - 6 })
        -- beside a 12-hour clock there may be no room: then only in the clock's tooltip
        local room = right - w - 8 - x - 6
        if free and room >= width(r.temp, g.temp, s) * FIT then
            w = w + 8 + text(self, s, r.temp, right - w - 8, g.y, g.temp, C.dim, "right", { max = room })
        end
        hit(self, s, right - w, g.y - g.ch / 2, w, g.ch, nil, r.daily.tip)
    end
    if g.label then text(self, s, T("IGUI_NEV_Cockpit_ModeLabel"), left, g.label, g.gear, C.dim) end
    local cell = (right - left) / 3
    for i, m in ipairs(Cockpit.modes(self)) do
        local align = i == 2 and "center" or (i == 3 and "right" or nil)
        local mx = left + (right - left) * (i - 1) / 2
        local noFuel = m.mode == "fuel" and r.rex == "noFuel"
        local c = m.active and (noFuel and C.warn or C.white) or (m.reason and C.off or C.mode)
        local label = T(m.text)
        local w = text(self, s, label, mx, g.my, g.msize, c, align, { max = g.mmax })
        if m.active then
            local lx = i == 1 and mx or (i == 2 and mx - w / 2 or mx - w)
            pill(self, s, lx + g.inset, g.line, w - 2 * g.inset, 3, 1.5, noFuel and C.warn or C.modeLine)
        end
        hit(self, s, left + (i - 1) * cell, g.mhit, cell, g.mh, m.action, function()
            local tip = m.active and noFuel and T("IGUI_NEV_Dash_FuelModeNoFuel") or label
            return m.reason and (tip .. " - " .. T(m.reason)) or tip
        end)
    end
    if r.rex then
        local c = P.REX[r.rex]
        icon(self, s, "gen", left + g.ricon, g.ry, g.risize, c)
        local lx = left + g.rx
        lx = lx + text(self, s, T("IGUI_NEV_Cockpit_Rex"), lx, g.ry, g.rsize, C.text, nil, { max = g.rmax }) + g.rgap
        lx = lx + text(self, s, T("IGUI_NEV_Cockpit_Rex_" .. r.rex), lx, g.ry, g.rsize, c, nil, { max = right - lx }) + g.rgap
        local why, room = T("IGUI_NEV_Cockpit_RexWhy_" .. rexWhy(r)), right + 2 - lx
        if g.why and width(why, g.why, s) * FIT <= room then text(self, s, why, lx, g.ry, g.why, C.dim, nil, { max = room }) end
        hit(self, s, left, g.ry - g.rh / 2, right - left, g.rh, nil, T("IGUI_NEV_Dash_Rex_" .. r.rex))
    end
end

---------------------------------------------------------------------------
-- Bottom row
---------------------------------------------------------------------------

local DOCK = { "lock", "light", "heat", "trunk", "fridge", "camp" }
function Screen.drawDock(self, s)
    local list, P = {}, self.nevSkin.palette
    local C = P.C
    for _, name in ipairs(DOCK) do
        local b = Cockpit.button(self, name)
        if b then
            b.icon, b.color, b.label = name, P.STATE[b.state], T(b.text)
            list[#list + 1] = b
        end
    end
    list[#list + 1] = { icon = "more", color = self.nevMore and C.white or C.button, label = T("IGUI_NEV_Cockpit_More"),
                        tip = "IGUI_NEV_Cockpit_MoreTip", action = function() Screen.toggleMore(self) end }
    local g = self.nevSkin
    D.dock(self, s, list, g.DOCK.x, (g.W - 2 * g.DOCK.x) / #list, g.DOCK.y, g.H, g.DOCK.k)
end

---------------------------------------------------------------------------
-- Head-up display
---------------------------------------------------------------------------

-- in the display's own units: drawn with s * HUD_K
local HY = -(Screen.HUD_H + Screen.HUD_GAP)
-- the arc: circle centre (from the display's left edge), radius, half its opening; ZERO = where neither using nor
-- winning back is (hud_zero is drawn there)
local AX, AY, AR, AH, ZERO = 280, HY + 194.6, 190, math.asin(150 / 190), 0.33

local function onArc(t, radius)
    local th = -AH + 2 * AH * t
    return AX + radius * math.sin(th), AY - radius * math.cos(th)
end

function Screen.drawArc(self, s, frac, c, a)
    local ax, HX = ART.hud_arc, self.nevSkin.HX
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
            quad(self, s, beam, c, a, HX + x1, y1, HX + x2, y2, HX + x3, y3, HX + x4, y4)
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
    local w = 23 + 7 + width(str, 26.25, s) + (number and 6 + width(unit, 20, s) or 0)
    if right then x = x - w end
    icon(self, s, name, x + 11.5, cy, 23, c, a)
    x = x + 30
    x = x + text(self, s, str, x, cy, 26.25, c, nil, { shadow = true, a = a }) + 6
    if number then text(self, s, unit, x, cy + 1, 20, c, nil, { shadow = true, a = a }) end
end

function Screen.hudColor(self, r)
    local C = self.nevSkin.palette.C
    return r.snowing and C.snow or C.hud
end

-- everything but the arc, which moves every frame
function Screen.drawHud(self, s, r, a)
    local base, HX, P = Screen.hudColor(self, r), self.nevSkin.HX, self.nevSkin.palette
    local C, LEVEL = P.C, P.LEVEL
    local HC = HX + Screen.HUD_W / 2
    local shadow = ART.hud_shadow
    image(self, s, "hud_shadow", HC - shadow[3] / 2, HY - 12, shadow[3], shadow[4], WHITE, a)
    local kmh = tostring(r.kmh)
    digits(self, s, kmh, HC - digitsWidth(kmh, "v") / 2, HY + 19, "v", base, a, true)
    -- gear, snowflake, km/h, clock: one centred line
    local cy = HY + 98
    local gear = DashInfo.gear(r.vehicle)
    local opts = { shadow = true, a = a }
    local w = width(gear, 25, s) + (r.snowing and 22 or 0) + 7 + width("km/h", 20, s) + 7 + width(r.clock, 20, s)
    local x = HC - w / 2
    x = x + text(self, s, gear, x, cy, 25, base, nil, opts)
    if r.snowing then
        icon(self, s, "snow", x + 13, cy, 18, base, a)
        x = x + 22
    end
    x = x + 7
    x = x + text(self, s, "km/h", x, cy, 20, base, nil, opts) + 7
    text(self, s, r.clock, x, cy, 20, base, nil, opts)
    local v = r.vehicle
    if v:isRegulator() then
        local ring = ART.ring
        image(self, s, "ring", HX + 346, HY + 35, ring[3], ring[4], C.ring, a)
        text(self, s, tostring(v:getRegulatorSpeed()), HX + 374, HY + 63, 22.5, base, "center", { shadow = true, a = a, max = 36 })
    end
    if r.tips[1] then icon(self, s, "warn", HX + 191, HY + 55, 30, tipCrit(r) and C.crit or C.warn, a) end
    local soc, fuel = DashInfo.socLevel(r.soc), DashInfo.fuelLevel(r.fuel)
    hudRange(self, s, "bat", tostring(r.evKm), HX + 166, true, soc == "ok" and base or LEVEL[soc], a)
    hudRange(self, s, "fuel", not r.unlimited and tostring(r.fuelKm) or nil, HX + 394, false, fuel == "ok" and base or LEVEL[fuel], a)
end

---------------------------------------------------------------------------
-- "More"
---------------------------------------------------------------------------

local More = ISPanel:derive("NEVCentreScreenMorePanel")
Screen.More = More

function Screen.toggleMore(self)
    if self.nevMore then return Screen.closeMore(self) end
    NEVLib.ChoiceList.close(self.playerNum or 0)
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

-- Where a panel of w x h pixels opens: above the screen's right end, clear of the head-up display - beside it, or above it
-- where the player's screen has no room beside it.
function Screen.popup(self, w, h)
    local L, num, g = self.nevLayout, self.playerNum or 0, self.nevSkin
    local s = L.s
    local right = getPlayerScreenLeft(num) + getPlayerScreenWidth(num)
    local x, y = math.min(L.x + (g.W - 110) * s, right - w), L.y - 12 * s - h
    if x < L.x + (g.HX + Screen.HUD_W) * g.HUD_K * s then y = y - above(g) * s end
    return x, math.max(getPlayerScreenTop(num), y)
end

local function moreRows() return 4 + #Choices.list end
local function moreHeight(o) return o.ROW * moreRows() + o.TRIP + 12 end

function Screen.placeMore(m)
    local self = m.owner
    local s, o = self.nevLayout.s, self.nevSkin.MORE
    local w, h = o.W * s, moreHeight(o) * s
    local x, y = Screen.popup(self, w, h)
    m:setX(x)
    m:setY(y)
    m:setWidth(w)
    m:setHeight(h)
end

-- never thinner than a pixel of the screen: a thinner one is rounded away
local function rule(m, s, y, w, C) pill(m, s, 1, y, w - 2, math.max(1, 1 / s), 0, C.line) end

function Screen.moreRows(self, r)
    local rows, P = {}, self.nevSkin.palette
    local C = P.C
    local function add(name, key, value, color, action)
        rows[#rows + 1] = { icon = name, label = T(key), value = value, color = color, action = action }
    end
    local rex = r.rex or "broken"
    add("gen", "IGUI_NEV_Cockpit_Rex", T("IGUI_NEV_Cockpit_Rex_" .. rex) .. "  " .. T("IGUI_NEV_Cockpit_RexWhy_" .. rexWhy(r)), P.REX[rex])
    local air = NEVLib.AirFilter.state(r.vehicle)
    add("air", "IGUI_NEV_Cockpit_Air", T("IGUI_NEV_Cockpit_Air_" .. air), P.AIR[air])
    add("plug", "IGUI_NEV_Cockpit_V2L", not r.v2l and T("IGUI_NEV_Cockpit_V2LOff")
        or (r.v2lHours and T("IGUI_NEV_Cockpit_V2LHours", Cockpit.hoursText(r.v2lHours)) or T("IGUI_NEV_Cockpit_V2LOn")), r.v2l and C.ok or C.dim)
    local b = Cockpit.button(self, "screen")
    add("screen", b.text, T(b.none and "IGUI_NEV_Cockpit_NotFitted" or (b.state == "on" and "IGUI_NEV_Cockpit_On" or "IGUI_NEV_Cockpit_Off")),
        b.state == "on" and C.ok or C.dim, not b.none and b.action or nil)
    for _, c in ipairs(Choices.rows(r.vehicle)) do      -- the list takes this panel's place and leads back to it
        add(c.icon, c.title, c.value, c.on and C.ok or C.dim, function()
            Screen.closeMore(self)
            NEVLib.ChoiceList.open(self.character, self.vehicle, c.id, function() Screen.toggleMore(self) end)
        end)
    end
    return rows
end

function Screen.drawMore(m)
    local self = m.owner
    if not (self.vehicle and self.nevLayout and ISUIHandler.allUIVisible) then return end
    local s = self.nevLayout.s
    local r = Screen.read(self)
    m.nevHits = {}
    local g, C = self.nevSkin.MORE, self.nevSkin.palette.C
    local W, H = g.W, moreHeight(g)
    pill(m, s, 0, 0, W, H, 22, C.edge)
    pill(m, s, 1, 1, W - 2, H - 2, 21, C.black)
    for i, row in ipairs(Screen.moreRows(self, r)) do
        local cy = 6 + (i - 0.5) * g.ROW
        if i > 1 then rule(m, s, cy - g.ROW / 2, W, C) end
        icon(m, s, row.icon, g.icon, cy, g.isize, row.color == C.dim and C.button or row.color)
        local w = text(m, s, row.label, g.x, cy, g.size, C.text, nil, { max = 100 })
        text(m, s, row.value, W - 16, cy, g.value, row.color, "right", { max = W - g.x - w - 28 })
        if row.action then hit(m, s, 0, cy - g.ROW / 2, W, g.ROW, row.action) end
    end
    local y = 6 + g.ROW * moreRows()
    rule(m, s, y, W, C)
    text(m, s, T("IGUI_NEV_Cockpit_Trip"), 16, y + g.title, g.tsize, C.dim)
    local t = self.nevTrip
    if not t then
        text(m, s, T("IGUI_NEV_Cockpit_TripNone"), 16, y + g.line, g.lsize, C.dim, nil, { max = W - 32 })
        return
    end
    text(m, s, T("IGUI_NEV_Cockpit_TripKm", string.format("%.1f", t.km)), 16, y + g.line, g.lsize, C.text, nil, { max = 90 })
    text(m, s, T("IGUI_NEV_Cockpit_TripKWh", string.format("%.1f", t.kwh)), W / 2, y + g.line, g.lsize, C.ok, "center", { max = 90 })
    text(m, s, T("IGUI_NEV_Cockpit_TripFuel", string.format("%.1f", t.fuelL)), W - 16, y + g.line, g.lsize, C.blueText, "right", { max = 90 })
end

local drawMore = Util.guardKeep("centreScreenMore", Screen.drawMore)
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
    if not r.paint then r.paint = self.nevSkin.paint(r.vehicle) end
    return r
end

function Screen.drawFrame(self)
    Dashboard.tick(self.playerNum)
    local num = self.playerNum or 0
    if not self.nevLayout or self.nevLayout.key ~= SkinDraw.layoutKey(num) then Screen.applyLayout(self) end
    local L = self.nevLayout
    Screen.setOuter(self, L, self.vehicle:isEngineRunning())
    local p = self.nevSkin.PANEL
    p.draw.image(self, L.s, p.name, 0, 0, self.nevSkin.W, self.nevSkin.H, WHITE, 1)
end

-- Everything but the arc and the tooltip, with the hit areas.
function Screen.drawPicture(self, s, r, flick)
    self.nevHits = {}
    if self.nevCheck then
        Screen.drawCheck(self, s, r)
    else
        Screen.drawCar(self, s * self.nevSkin.K, r)
        Screen.drawHead(self, s, r)
        Screen.drawKey(self, s, r)
        Screen.drawBars(self, s, r)
        Screen.drawRight(self, s, r)
    end
    Screen.drawDock(self, s)
    -- off: the whole screen darker; a crash: it flickers
    local dark = (r.powered or r.charge or r.refuel) and 0 or 0.3
    dark = math.max(dark, (1 - flick) * 0.6)
    if dark > 0 then
        local p = self.nevSkin.PANEL
        p.draw.image(self, s, p.name .. "_mask", 0, 0, self.nevSkin.W, self.nevSkin.H, self.nevSkin.palette.C.black, dark)
    end
    if not self.nevCheck then Screen.drawTip(self, s, r) end
    if r.running then Screen.drawHud(self, s * self.nevSkin.HUD_K, r, flick) end
end

function Screen.drawContents(self)
    local L = self.nevLayout
    local s = L.s
    local r = Screen.read(self)
    self.nevRear = Cockpit.behind(self, r)
    self.nevRegen = Dashboard.regen(self)
    local flick = self:nevFlickAlpha(1)
    local view = (self.nevRear and 1 or 0) + (self.nevCheck and 2 or 0) + (self.nevMore and 4 or 0)
    SkinDraw.show(self, s, r, flick, view, self.nevRegen or (r.charge and not r.charge.held) or r.rangeLevel == "crit", Cockpit.changed(self), Screen.drawPicture)
    if r.running then Screen.drawArc(self, s * self.nevSkin.HUD_K, Cockpit.power(self), Screen.hudColor(self, r), flick) end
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
end

---------------------------------------------------------------------------
-- 一台车的外观
---------------------------------------------------------------------------

-- 车自己的颜色：默认表上换掉写了的几项
local function colorsOf(own)
    local C = {}
    for k, v in pairs(DEFAULT) do C[k] = v end
    for k, v in pairs(own) do
        if DEFAULT[k] == nil then Util.log("WARN", { where = "CentreScreen.new", problem = "unknown colour " .. tostring(k) }) end
        if type(v) == "string" then v = rgb(v)
        elseif type(v) == "table" and v.r == nil then v = { r = v[1], g = v[2], b = v[3] } end
        C[k] = v
    end
    if not own.hud then C.hud = C.white end
    if not own.modeLine then C.modeLine = C.blue end
    return C
end

function Screen.new(o)
    local car = setmetatable({}, { __index = Screen })
    car.art, car.blocks = o.art, o.blocks
    car.pictures = SkinDraw.new(o.folder, o.art)
    function car.paint(vehicle) return SkinDraw.paint(vehicle, o.paints) end
    if o.colors then
        car.colors = colorsOf(o.colors)
        car.palette = palette(car.colors)
    end
    if o.digits then car.DIGITS = SkinDraw.new(o.digits.folder, o.digits.art) end
    if o.floor then
        local f = o.floor.image and picture(o.floor.image) or Screen.FLOOR
        car.FLOOR = { draw = f.draw, name = f.name, a = o.floor.a }
    end
    local small = {}
    for k, v in pairs(Small) do small[k] = v end
    if o.panel and o.panel.big then car.PANEL = picture(o.panel.big) end
    if o.panel and o.panel.small then small.PANEL = picture(o.panel.small) end
    car.small = setmetatable(small, { __index = car })
    NEVLib.DashSkin.register(o.name, car)
    return car
end

return Screen

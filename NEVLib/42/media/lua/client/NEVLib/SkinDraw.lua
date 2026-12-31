-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: drawing tools for a car's own look (NEVLib/DashSkin): pictures, texts in design sizes, hit areas, the
-- list of the check view, and the picture kept between readings. Coordinates are design pixels from the panel's top
-- left, times the scale s.
--   local D = NEVLib.SkinDraw.new("NEV_LiL6/screen", ART)   图片在 media/ui/<folder>/<名>.png（folder 为空时是 media/ui/<名>.png），位置在 ART
require "NEVLib/Util"
require "NEVLib/DashInfo"
require "NEVLib/Dashboard"
require "NEVLib/Cockpit"

local Dashboard, Cockpit = NEVLib.Dashboard, NEVLib.Cockpit
local SkinDraw = {}
NEVLib.SkinDraw = SkinDraw

SkinDraw.LINE = 1.36            -- a line's height over the design's font size
SkinDraw.FONT_BASE = 19         -- the Small font's height at scale 1

local WHITE = { r = 1, g = 1, b = 1 }
local BLACK = { r = 3 / 255, g = 4 / 255, b = 5 / 255 }

local function round(v) return math.floor(v + 0.5) end
SkinDraw.round = round

function SkinDraw.rgb(hex)
    return { r = tonumber(string.sub(hex, 1, 2), 16) / 255, g = tonumber(string.sub(hex, 3, 4), 16) / 255,
             b = tonumber(string.sub(hex, 5, 6), 16) / 255 }
end

---------------------------------------------------------------------------
-- The picture kept between readings. The readings change every Cockpit.READ_MS, so most frames repeat the last one:
-- what the helpers below draw is taken down once (REC) and drawn again from the list, without working out texts,
-- buttons and hit areas anew. What is live (Cockpit.changed) is looked at every frame.
---------------------------------------------------------------------------

local REC = nil
local Pen = {}
Pen.__index = Pen
function Pen:drawTextureScaled(...) self[#self + 1] = { ... } end
function Pen:drawTextZoomed(...) self[#self + 1] = { text = true, ... } end
function Pen:drawRect(...) self[#self + 1] = { rect = true, ... } end

function SkinDraw.out(self) return REC or self end

-- Straight to the Java element, with the calls ISUIElement's functions of these names make: a hundred of them every
-- frame, and those functions cost more than the drawing itself.
function SkinDraw.replay(self, list)
    local e = self.javaObject
    for i = 1, #list do
        local o = list[i]
        if o.text then
            e:DrawText(o[9], o[1], o[2], o[3], o[4], o[5], o[6], o[7], o[8])
        elseif o.rect then
            e:DrawTextureScaledColor(nil, o[1], o[2], o[3], o[4], o[6], o[7], o[8], o[5])
        else
            e:DrawTextureScaledColor(o[1], o[2], o[3], o[4], o[5], o[7], o[8], o[9], o[6])
        end
    end
end

-- draw(self, s, r, 1) as a list. An error on the way leaves nothing behind: not the pen, and no hit areas, as nothing
-- is seen of them.
function SkinDraw.record(self, s, r, draw)
    local list = setmetatable({}, Pen)
    self.nevPicture = nil
    REC = list
    local ok, err = pcall(draw, self, s, r, 1)
    REC = nil
    if not ok then
        self.nevHits = {}
        error(err, 0)
    end
    return list
end

-- draw(self, s, r, flick), or the last picture of it again while nothing in it is another: not the readings r, the
-- layout, what is live (changed) or the look's own state (view: any value). moving: something in it blinks or moves.
function SkinDraw.show(self, s, r, flick, view, moving, changed, draw)
    if flick ~= 1 or moving then
        self.nevPicture = nil
        return draw(self, s, r, flick)
    end
    local p = self.nevPicture
    if not (p and not changed and p.r == r and p.L == self.nevLayout and p.view == view) then
        p = { r = r, L = self.nevLayout, view = view, list = SkinDraw.record(self, s, r, draw) }
        self.nevPicture = p
    end
    SkinDraw.replay(self, p.list)
end

---------------------------------------------------------------------------
-- Texts
---------------------------------------------------------------------------

local FONTS = nil
-- Fonts and widths already worked out: most of what is drawn is the same as on the last frame. Emptied when the
-- layout changes (another font size) and when it has grown long.
local fontMemo, widthMemo, widthCount = {}, {}, 0
function SkinDraw.forget() fontMemo, widthMemo, widthCount = {}, {}, 0 end

-- The game font and zoom for a design font size: the smallest font that is tall enough, scaled down to the size.
local function fontFor(size, s)
    local px = size * s
    local m = fontMemo[px]
    if m then return m[1], m[2], m[3] end
    local tm = getTextManager()
    FONTS = FONTS or { UIFont.Small, UIFont.Medium, UIFont.Large }
    local want = size * SkinDraw.LINE * s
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
            SkinDraw.forget()
            memo = {}
            widthMemo[f] = memo
        end
        w = getTextManager():MeasureStringX(f, str)
        memo[str], widthCount = w, widthCount + 1
    end
    return w * zoom / s
end
SkinDraw.width = width

-- str with its middle line at cy; align "center" / "right" about x. opts: max = widest allowed (the text shrinks to
-- fit), a, shadow. Returns its width in design pixels.
local function text(self, s, str, x, cy, size, c, align, opts)
    local w = width(str, size, s)
    local max = opts and opts.max
    if max and w > max then
        size = size * math.max(0.5, max / w)
        w = width(str, size, s)
        if w > max then     -- another font, or one drawn at its own size (fontFor): a little wider than asked for
            size = size * 0.93 * max / w
            w = width(str, size, s)
        end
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
SkinDraw.text = text

---------------------------------------------------------------------------
-- Shapes, hit areas
---------------------------------------------------------------------------

local function pill(self, s, x, y, w, h, r, c, a)
    Dashboard.rrect(REC or self, x * s, y * s, w * s, h * s, r * s, c, a or 1)
end
SkinDraw.pill = pill

local function hit(self, s, x, y, w, h, action, tip)
    self.nevHits[#self.nevHits + 1] = { x = x * s, y = y * s, w = w * s, h = h * s, action = action, tip = tip }
end
SkinDraw.hit = hit

-- Four corners on the screen: unlike the other draw calls this one does not add the panel's place
-- (UIElement.DrawTexture with 8 coordinates). For what moves every frame: never kept in the list.
function SkinDraw.quad(self, s, t, c, a, x1, y1, x2, y2, x3, y3, x4, y4)
    local ox, oy = self:getAbsoluteX(), self:getAbsoluteY()
    self:drawTextureAllPoint(t, ox + x1 * s, oy + y1 * s, ox + x2 * s, oy + y2 * s, ox + x3 * s, oy + y3 * s,
        ox + x4 * s, oy + y4 * s, c.r, c.g, c.b, a)
end

function SkinDraw.blink(ms)
    return (math.floor(Dashboard.clock / (ms or 400)) % 2) == 0 -- kahlua-mod-ok: operands never negative
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

-- Follows the game's font size like the rest of its UI, but never wider than the player's screen, nor higher than
-- `share` of it (w, h: everything the look draws, in design pixels).
function SkinDraw.scale(num, w, h, share)
    local s = getTextManager():getFontHeight(UIFont.Small) / SkinDraw.FONT_BASE
    return math.min(s, getPlayerScreenWidth(num) / w, getPlayerScreenHeight(num) * share / h)
end

-- The default size: three quarters of that (players found it too large), but never below MIN, where the small texts can
-- no longer be read.
SkinDraw.SHARE, SkinDraw.MIN = 0.75, 0.7
function SkinDraw.scaleDefault(num, w, h, share)
    local s = SkinDraw.scale(num, w, h, share)
    return math.min(s, math.max(s * SkinDraw.SHARE, SkinDraw.MIN))
end

-- The small size (a look laid out as wide as vanilla's dashboard, SMALL_W): the same on every screen, as vanilla's is,
-- larger only when the Small font is higher than SMALL_FONT.
SkinDraw.SMALL_W, SkinDraw.SMALL_FONT = 552, 33      -- 33: the English one at the font size where the Chinese has 30
function SkinDraw.scaleSmall(num, w, h, share)
    local s = math.max(1, getTextManager():getFontHeight(UIFont.Small) / SkinDraw.SMALL_FONT)
    return math.min(s, getPlayerScreenWidth(num) / w, getPlayerScreenHeight(num) * share / h)
end

function SkinDraw.layoutKey(num)
    return tostring(getTextManager():getFontHeight(UIFont.Small)) .. "|" .. tostring(getPlayerScreenWidth(num))
        .. "|" .. tostring(getPlayerScreenHeight(num))
end

-- The panel w x h design pixels large, at the middle of the player's bottom edge. Returns the layout.
function SkinDraw.place(self, s, w, h)
    local num = self.playerNum or 0
    SkinDraw.forget()
    local L = { s = s, hS = getTextManager():getFontHeight(UIFont.Small), W = w * s, H = h * s }
    L.x = getPlayerScreenLeft(num) + (getPlayerScreenWidth(num) - L.W) / 2
    L.y = getPlayerScreenTop(num) + getPlayerScreenHeight(num) - L.H
    L.key = SkinDraw.layoutKey(num)
    self:setWidth(L.W)
    self:setHeight(L.H)
    self:setX(L.x)
    self:setY(L.y)
    self.nevLayout, self.nevOuter = L, nil
    return L
end

-- The car's paint out of a look's list, by the name of its skin's texture; the first one when it is none of them.
function SkinDraw.paint(vehicle, paints)
    local name = tostring(vehicle:getSkin())
    for _, p in ipairs(paints) do
        if string.find(name, "_shell_" .. p, 1, true) then return p end
    end
    return paints[1]
end

---------------------------------------------------------------------------
-- The check view's list: the worst parts, a bar and the condition each. w: its width; colors: by Cockpit.partLevel,
-- with title, text and track. o (all optional): size = the texts', rows = how many parts, title, top, step = the
-- heights of the title, of the first part and from one to the next, plain = no bars.
---------------------------------------------------------------------------

function SkinDraw.checkList(self, s, r, x, w, title, list, colors, o)
    o = o or {}
    local size = o.size or 15
    local percent = size * 8 / 3 + 9      -- the last column, with the gap before it
    text(self, s, title, x, o.title or 31, size - 1, colors.title, nil, { max = w })
    local n, names, nameW = math.min(o.rows or 5, #list), {}, 88
    for i = 1, n do
        names[i] = Cockpit.partName(r.vehicle, list[i].id)
        nameW = math.max(nameW, width(names[i], size, s))
    end
    -- long names ("Front Right Window Grille") take room from the bars
    nameW = math.min(nameW, w - percent - (o.plain and 0 or 43))
    local bx, bw = x + nameW + 7, w - percent - 7 - nameW
    for i = 1, n do
        local e = list[i]
        local cy = (o.top or 60) + (i - 1) * (o.step or 28)
        local c = colors[Cockpit.partLevel(e.cond)]
        text(self, s, names[i], x, cy, size, colors.text, nil, { max = nameW })
        if not o.plain then
            pill(self, s, bx, cy - 2, bw, 4, 2, colors.track)
            if e.cond and e.cond > 0 then pill(self, s, bx, cy - 2, bw * NEVLib.Util.clamp(e.cond / 100, 0, 1), 4, 2, c) end
        end
        text(self, s, e.cond and string.format("%d%%", round(e.cond)) or "--", x + w, cy, size, c, "right")
    end
end

---------------------------------------------------------------------------
-- Pictures of one look
---------------------------------------------------------------------------

function SkinDraw.new(folder, art)
    local D = {}
    local TEX = {}
    -- 没有目录的图直接放在 media/ui/ 下
    local dir = (folder and folder ~= "") and ("media/ui/" .. folder .. "/") or "media/ui/"

    function D.tex(name)
        if TEX[name] == nil then TEX[name] = getTexture(dir .. name .. ".png") or false end
        return TEX[name] or nil
    end

    function D.image(self, s, name, x, y, w, h, c, a)
        local t = D.tex(name)
        c = c or WHITE
        if t then (REC or self):drawTextureScaled(t, round(x * s), round(y * s), round(w * s), round(h * s), a or 1, c.r, c.g, c.b) end
    end

    function D.icon(self, s, name, cx, cy, size, c, a)
        D.image(self, s, "i_" .. name, cx - size / 2, cy - size / 2, size, size, c, a)
    end

    -- A picture at its own place (ART), about the point x, y, k times its size.
    function D.placed(self, s, name, x, y, k, c, a)
        local r = art[name]
        if r then D.image(self, s, name, x + r[1] * k, y + r[2] * k, r[3] * k, r[4] * k, c, a) end
    end

    -- The bottom row: list = { { icon, color, label, tip = text key or nil, action }, ... } side by side from x, each w
    -- wide, from top down to the edge. Labels all or none: the icons stay on one line. k: the labels' size against the
    -- design's (1), 0 = icons only.
    function D.dock(self, s, list, x, w, top, bottom, k)
        local labels, size = k ~= 0, 12.5 * (k or 1)
        for _, b in ipairs(list) do
            if width(b.label, size, s) > w - 6 then labels = false end
        end
        for i, b in ipairs(list) do
            local cx = x + (i - 0.5) * w
            D.icon(self, s, b.icon, cx, labels and top + 17 or (top + bottom) / 2, 21, b.color)
            if labels then text(self, s, b.label, cx, top + 38, size, b.color, "center") end
            local tip, label = b.tip, b.label
            hit(self, s, cx - w / 2, top, w, bottom - top, b.action, function()
                local t = string.sub(tip, 1, 8) == "Tooltip_" and getText(tip) or NEVLib.Util.text(tip)
                return labels and t or (label .. " - " .. t)
            end)
        end
    end

    local function digit(style, ch) return "d" .. style .. "_" .. (SkinDraw.GLYPH[ch] or ch) end

    -- Whether every letter of str has a picture in this style.
    function D.hasDigits(str, style)
        for i = 1, #str do
            if not art[digit(style, string.sub(str, i, i))] then return false end
        end
        return true
    end

    function D.digitsWidth(str, style, k)
        local w = 0
        for i = 1, #str do w = w + art[digit(style, string.sub(str, i, i))][3] end
        return w * (k or 1)
    end

    -- A number in the look's own digits, its left edge at x, top at y, k times their size. Returns the width.
    function D.digits(self, s, str, x, y, style, c, a, shadow, k)
        k = k or 1
        local x0 = x
        for i = 1, #str do
            local name = digit(style, string.sub(str, i, i))
            local r = art[name]
            if shadow then D.image(self, s, name, x + 1, y + 1.5, r[3] * k, r[4] * k, BLACK, 0.7 * (a or 1)) end
            D.image(self, s, name, x, y, r[3] * k, r[4] * k, c, a)
            x = x + r[3] * k
        end
        return x - x0
    end

    return D
end

-- characters that make no file name
SkinDraw.GLYPH = { ["."] = "dot", ["%"] = "pct", [":"] = "colon", ["-"] = "minus", ["/"] = "slash", [" "] = "space",
                   ["°"] = "deg" }

return SkinDraw

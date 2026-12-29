-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib：从几种里选一种的列表，选什么登记在 NEVLib/Choices。仪表盘和轮盘菜单打开的是同一份，司机和乘客都能用；
-- 点一项马上生效，列表留着，好接着试下一种。没有「更多」的仪表先开「设置」面板，每种设置一行，点进各自的列表。
-- 颜色、圆角和位置跟着这台车的外观（NEVLib/DashSkin 的 colors、radius、popup），画的时候现取：外观换配色，它跟着变。
require "ISUI/ISPanel"
require "NEVLib/Util"
require "NEVLib/Config"
require "NEVLib/Choices"
require "NEVLib/Dashboard"
require "NEVLib/DashSkin"
require "NEVLib/SkinDraw"
require "NEVLib/Menu"

local Util, Choices, Dashboard, SkinDraw = NEVLib.Util, NEVLib.Choices, NEVLib.Dashboard, NEVLib.SkinDraw
local text, pill, hit = SkinDraw.text, SkinDraw.pill, SkinDraw.hit
local T = Util.text

local ChoiceList = ISPanel:derive("NEVChoiceListPanel")
NEVLib.ChoiceList = ChoiceList

-- 两种大小跟着沙盒选项「仪表盘大小」，单位和仪表盘一样是设计像素。W 是一列、两列时的宽
ChoiceList.SIZES = {
    { W = { 240, 330 }, head = 42, row = 40, size = 20, title = 17.5, menuRow = 54, value = 17.5, icon = 24, fit = SkinDraw.scaleDefault },
    { W = { 210, 280 }, head = 34, row = 32, size = 16, title = 16, menuRow = 44, value = 16, icon = 20, fit = SkinDraw.scaleSmall },
}
ChoiceList.PAD, ChoiceList.ROWS, ChoiceList.MAX_SHARE = 8, 5, 0.5      -- 多过 ROWS 项就排两列，先上下、再左右
ChoiceList.PENDING_MS = 2000      -- 联机：服务器回信前先标出刚点的，没回信就退回车上记着的

ChoiceList.lists = {}             -- 玩家编号 -> 打开着的列表

function ChoiceList.close(num)
    local list = ChoiceList.lists[num]
    if not list then return end
    ChoiceList.lists[num] = nil
    list:removeFromUIManager()
    if JoypadState.players[num + 1] then setJoypadFocus(num, nil) end
end

-- id：打开哪一项的列表，nil 是「设置」面板。back：返回上一层要做的事，没有上一层就不给
function ChoiceList.open(player, vehicle, id, back)
    local num = player:getPlayerNum()
    ChoiceList.close(num)
    if not vehicle or player:getVehicle() ~= vehicle then return end
    local list = ChoiceList:new(0, 0, 10, 10)
    list:initialise()
    list:instantiate()
    list:noBackground()
    list.playerNum, list.character, list.vehicle, list.clock = num, player, vehicle, 0
    list.choice, list.back = id and Choices.get(id), back
    list.items = id and list.choice.options or Choices.list
    list.cols = id and #list.items > ChoiceList.ROWS and 2 or 1
    list.rows = math.ceil(#list.items / list.cols)
    list.cursor = 1
    for i, item in ipairs(list.items) do
        if id and item == list:current() then list.cursor = i end
    end
    ChoiceList.lists[num] = list
    list:place()
    list:addToUIManager()
    if JoypadState.players[num + 1] then setJoypadFocus(num, list) end
end

-- 仪表盘的「设置」按钮：开着面板或从它点进去的列表时关掉
function ChoiceList.toggleSettings(player, vehicle)
    local num = player:getPlayerNum()
    if ChoiceList.lists[num] then ChoiceList.close(num) else ChoiceList.open(player, vehicle) end
end

-- 返回上一层，没有上一层就关掉
function ChoiceList:goBack()
    ChoiceList.close(self.playerNum)
    if self.back then self.back() end
end

function ChoiceList:current()
    local chosen, p = self.choice.current(self.vehicle), self.picked
    if p and (chosen == p.id or self.clock - p.at > ChoiceList.PENDING_MS) then p, self.picked = nil, nil end
    return p and p.id or chosen
end

function ChoiceList:pick(i)
    if not self.choice then
        local player, vehicle = self.character, self.vehicle
        return ChoiceList.open(player, vehicle, self.items[i].id, function() ChoiceList.open(player, vehicle) end)
    end
    self.cursor, self.picked = i, { id = self.items[i], at = self.clock }
    NEVLib.Menu.run(self.character, self.choice.action, self.vehicle, { [self.choice.arg] = self.items[i] })
end

-- 有这台车的仪表盘时开在它上方，没有时（乘客、换掉了仪表盘）开在画面中间偏下
function ChoiceList:place()
    local num = self.playerNum
    local g = ChoiceList.SIZES[NEVLib.Config.get("DashSize") == 2 and 2 or 1]
    local row = self.choice and g.row or g.menuRow
    local W, H = g.W[self.choice and self.cols or 2], g.head + row * self.rows + ChoiceList.PAD
    local key = SkinDraw.layoutKey(num)
    if self.key ~= key then
        self.key = key
        SkinDraw.forget()
    end
    local s = g.fit(num, W, H, ChoiceList.MAX_SHARE)
    local dash = NEVLib.DashRoute.panels[num]
    if not (dash and dash.vehicle == self.vehicle and dash.nevLayout) then dash = nil end
    local popup = dash and dash.nevSkin.popup
    if popup then s = math.min(s, dash.nevLayout.s) end      -- 画面小、字号大时仪表盘会缩，面板不比它大
    local w, h = W * s, H * s
    local left, top, sw, sh = getPlayerScreenLeft(num), getPlayerScreenTop(num), getPlayerScreenWidth(num), getPlayerScreenHeight(num)
    local x, y = left + (sw - w) / 2, top + sh * 0.6 - h
    if popup then
        x, y = popup(dash, w, h)
    elseif dash then
        x, y = dash:getX() + dash:getWidth() - w, dash:getY() - 8 - h
    end
    self:setX(Util.clamp(x, left, left + sw - w))
    self:setY(Util.clamp(y, top, top + sh - h))
    self:setWidth(w)
    self:setHeight(h)
    self.g, self.s, self.W, self.H, self.row = g, s, W, H, row
end

function ChoiceList:draw()
    self.nevHits = {}
    self.clock = self.clock + UIManager.getMillisSinceLastRender()      -- 乘客没有仪表盘，它的时钟不走
    if not ISUIHandler.allUIVisible then return end
    self:place()
    local g, s, W, H, P = self.g, self.s, self.W, self.H, ChoiceList.PAD
    local skin = NEVLib.DashSkin.of(self.vehicle)
    if not skin.colors then skin = NEVLib.Dashboard end      -- 车型还没更新到带配色的版本，用通用仪表的
    local C, R = skin.colors, skin.radius
    local line = math.max(1, 1 / s)       -- 不细于一个像素，缩小后四边才都在
    pill(self, s, 0, 0, W, H, R, C.edge)
    pill(self, s, line, line, W - 2 * line, H - 2 * line, math.max(0, R - line), C.black)
    local tx = 16
    if self.back then
        text(self, s, "<", g.head / 2, g.head / 2, g.title, C.text, "center")
        hit(self, s, 0, 0, g.head, g.head, function() self:goBack() end)
        tx = g.head
    end
    text(self, s, T(self.choice and self.choice.title or "IGUI_NEV_Cockpit_Settings"), tx, g.head / 2, g.title, C.dim, nil, { max = W - tx - g.head })
    text(self, s, "X", W - g.head / 2, g.head / 2, g.title, C.dim, "center")
    hit(self, s, W - g.head, 0, g.head, g.head, function() ChoiceList.close(self.playerNum) end)
    pill(self, s, line, g.head - 2, W - 2 * line, line, 0, C.line)
    local current, w = self.choice and self:current(), (W - 2 * P) / self.cols
    local over = nil
    if self:isMouseOver() then over = { x = self:getMouseX() / s, y = self:getMouseY() / s } end
    local rows = not self.choice and Choices.rows(self.vehicle)
    for i, id in ipairs(self.items) do
        local col = i > self.rows and 1 or 0
        local x, y = P + col * w + 1, g.head + (i - 1 - col * self.rows) * self.row + 1
        local bw, bh, r = w - 2, self.row - 2, math.min(R, 8)
        local on = id == current
        local aimed
        if self.joypad then aimed = self.cursor == i
        else aimed = over and over.x >= x and over.x < x + bw and over.y >= y and over.y < y + bh end
        if aimed then
            pill(self, s, x, y, bw, bh, r, C.dim)
            pill(self, s, x + line, y + line, bw - 2 * line, bh - 2 * line, math.max(0, r - line), on and C.track or C.black)
        elseif on then
            pill(self, s, x, y, bw, bh, r, C.track)
        end
        if on then pill(self, s, x + 8, y + bh / 2 - 4, 8, 8, math.min(R, 4), C.ok) end
        if rows then
            local r = rows[i]
            local c, k = r.on and C.ok or C.dim, g.icon
            self:drawTextureScaled(getTexture("media/ui/NEVLib/screen/i_" .. r.icon .. ".png"), (x + 8) * s, (y + (bh - k) / 2) * s, k * s, k * s, 1, c.r, c.g, c.b)
            local used = text(self, s, T(r.title), x + 18 + k, y + bh / 2, g.size, C.text, nil, { max = bw * 0.55 })
            text(self, s, r.value, x + bw - 10, y + bh / 2, g.value, c, "right", { max = bw - used - k - 38 })
        else
            text(self, s, Choices.label(self.choice, id), x + 24, y + bh / 2, g.size, (on or aimed) and C.text or C.dim, nil, { max = bw - 30 })
        end
        hit(self, s, x, y, bw, bh, function() self:pick(i) end)
    end
end

-- 下车、换车、死亡：关掉
local step = Util.guardKeep("choiceList", function(self)
    if self.character:isDead() or self.character:getVehicle() ~= self.vehicle then return ChoiceList.close(self.playerNum) end
    self:draw()
end)
function ChoiceList:render() step(self) end

function ChoiceList:onMouseDown(x, y)
    local h = Dashboard.hitAt(self, x, y)
    if h then Dashboard.runAction(h.action) end
    return true
end

-- 手柄：方向键移动，A 选，B 返回上一层或关掉
function ChoiceList:onGainJoypadFocus() self.joypad = true end
function ChoiceList:onLoseJoypadFocus() self.joypad = false end
function ChoiceList:move(n) self.cursor = Util.clamp(self.cursor + n, 1, #self.items) end
function ChoiceList:onJoypadDirUp() self:move(-1) end
function ChoiceList:onJoypadDirDown() self:move(1) end
function ChoiceList:onJoypadDirLeft() if self.cursor > self.rows then self:move(-self.rows) end end
function ChoiceList:onJoypadDirRight() if self.cols == 2 and self.cursor <= self.rows then self:move(self.rows) end end
function ChoiceList:onJoypadDown(button)
    if button == Joypad.AButton then self:pick(self.cursor) elseif button == Joypad.BButton then self:goBack() end
end

return ChoiceList

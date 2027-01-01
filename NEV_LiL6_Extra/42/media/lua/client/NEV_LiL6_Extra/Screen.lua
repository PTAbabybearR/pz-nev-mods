-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 这辆车的中控屏和抬头显示（设计第 10 节）：布局、信息和 L6 一样，换成旧漆铁皮的底板、手刷数字和自己的配色。
-- 图由 tools/gen_lil6_extra_screen.py 画。
require "NEVLib/CentreScreen"
require "NEVLib/SkinDraw"
local L6 = require "NEV_LiL6/Screen"
local LIB_ART = require "NEVLib/CentreScreenArt"

local FOLDER = "NEV_LiL6_Extra/screen"

-- 小车图是拿 L6 的银色车改色的，位置一样；体检的零件图直接用 L6 的
local cars, digits = {}, {}
for name, at in pairs(L6.art) do
    local part = string.match(name, "^car_silver(.*)$")
    if part then cars["car_apoc" .. part] = at end
end
for name, at in pairs(LIB_ART) do
    if string.match(name, "^dr_") then digits[name] = at end
end

local screen = NEVLib.CentreScreen.new({
    name = "NEV_LiL6_Extra",
    folder = FOLDER,
    art = L6.art,
    paints = { "apoc" },
    blocks = L6.blocks,
    colors = require "NEV_LiL6_Extra/ScreenColors",
    panel = { big = FOLDER .. "/panel", small = FOLDER .. "/panel_small" },
    digits = { folder = FOLDER, art = digits },
    floor = { image = FOLDER .. "/floor" },
})

local own, checks = NEVLib.SkinDraw.new(FOLDER, cars), L6.pictures
screen.pictures = {
    placed = function(self, s, name, ...)
        local from = cars[name] and own or checks
        from.placed(self, s, name, ...)
    end,
}

return screen

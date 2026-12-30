-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 理想 L8 的中控屏和抬头显示。画法在核心库（NEVLib/CentreScreen），和 L6 是一套；这里只有本车的车图、车漆和位置。
require "NEVLib/Util"
require "NEVLib/CentreScreen"

-- 核心库太旧、没有这套画法时不加载，照旧显示核心库的仪表
if not (NEVLib and NEVLib.CentreScreen) then return end

return NEVLib.CentreScreen.new({
    name = "NEV_LiL8",
    folder = "NEV_LiL8/screen",
    art = require "NEV_LiL8/ScreenArt",
    -- 按皮肤贴图名认；认不出时用第一个
    paints = { "silver", "black", "emerald", "glacier", "gold_black", "gold_brown", "gold_green", "gold_purple", "pearl", "truffle" },
    -- x、y（从中间部分的左上角算）、宽、高、圆角
    blocks = {
        TireFrontLeft = { 103, 40, 9, 27, 3 }, TireFrontRight = { 188, 40, 9, 27, 3 },
        TireRearLeft = { 103, 136, 9, 27, 3 }, TireRearRight = { 188, 136, 9, 27, 3 },
        HeadlightLeft = { 124, 27, 12, 5, 2 }, HeadlightRight = { 164, 27, 12, 5, 2 },
        HeadlightRearLeft = { 124, 180, 12, 5, 2 }, HeadlightRearRight = { 164, 180, 12, 5, 2 },
    },
})

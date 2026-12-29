-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- Li Auto L6: its centre screen and head-up display. The look is the library's (NEVLib/CentreScreen), the pictures of
-- the car are its own.
require "NEVLib/Util"
require "NEVLib/CentreScreen"

-- an older NEV Lib has no such look: the library's dashboard is shown
if not (NEVLib and NEVLib.CentreScreen) then return end

return NEVLib.CentreScreen.new({
    name = "NEV_LiL6",
    folder = "NEV_LiL6/screen",
    art = require "NEV_LiL6/ScreenArt",
    paints = { "silver", "purple", "sand", "elephant", "white", "black", "grey" },
    -- x, y (from the middle part's left, top), w, h, corner
    blocks = {
        TireFrontLeft = { 103, 42, 9, 27, 3 }, TireFrontRight = { 188, 42, 9, 27, 3 },
        TireRearLeft = { 103, 128, 9, 27, 3 }, TireRearRight = { 188, 128, 9, 27, 3 },
        HeadlightLeft = { 124, 30, 12, 5, 2 }, HeadlightRight = { 164, 30, 12, 5, 2 },
        HeadlightRearLeft = { 124, 177, 12, 5, 2 }, HeadlightRearRight = { 164, 177, 12, 5, 2 },
    },
})

-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- Where the charging cable ends.
-- GENERATED from the models' cable ends and body meshes - do not edit by hand.
-- cars[vehicle script short name][kind] = { x, y, z }: the gun's cable end in the car's local frame, engine
--   units, x = the script's x (mirrored: + = the car's left), WITHOUT the script's model offset (added at run
--   time); y up, z front.
-- stubs[charger kind][facing] = { dx, dy, dz }: the charger's cable end from its square's origin, tiles (x east,
--   y south) and floors. fast = nev_dcfast_01_<n>, facing n % 4; pole / wall = nev_charger_01_<n>, n % 8 in
--   0-3 / 4-7, facing n % 4.
-- bodies[vehicle script short name] = { { x0, x1, y0, y1, z0, z1 }, ... }: the boxes of the car's body
--   the cable is cut by, the car's local frame like cars (without the model offset), bottom up.
NEVLib = NEVLib or {}
NEVLib.ChargeGunPoints = {
    cars = {
        NEV_LiL6 = {
            fast = { -0.9612, -0.1998, -1.5079 },
            slow = { -0.9612, -0.1998, -1.5079 },
        },
        NEV_Cybertruck = {
            fast = { 0.9208, -0.1983, -2.1008 },
            slow = { 0.9146, -0.1437, -1.9966 },
        },
    },
    stubs = {
        fast = {
            S = { 0.6300, 0.7300, 0.0898 },
            E = { 0.7300, 0.3700, 0.0898 },
            N = { 0.3700, 0.2700, 0.0898 },
            W = { 0.2700, 0.6300, 0.0898 },
        },
        pole = {
            S = { 0.5700, 0.5700, 0.2899 },
            E = { 0.5700, 0.4300, 0.2899 },
            N = { 0.4300, 0.4300, 0.2899 },
            W = { 0.4300, 0.5700, 0.2899 },
        },
        wall = {
            S = { 0.5700, 0.1550, 0.2899 },
            E = { 0.1550, 0.4300, 0.2899 },
            N = { 0.4300, 0.8450, 0.2899 },
            W = { 0.8450, 0.5700, 0.2899 },
        },
    },
    bodies = {
        NEV_LiL6 = {
            { -0.8344, 0.8344, -0.7224, -0.6324, -1.6870, 2.1232 },
            { -0.8549, 0.8549, -0.6324, -0.5424, -2.1865, 2.1505 },
            { -0.8710, 0.8710, -0.5424, -0.4524, -2.2060, 2.1642 },
            { -0.8810, 0.8810, -0.4524, -0.2724, -2.2207, 2.2200 },
            { -0.8817, 0.8817, -0.2724, -0.1824, -2.1873, 2.2054 },
            { -0.8814, 0.8814, -0.1824, -0.0024, -2.1619, 2.1739 },
            { -0.8706, 0.8706, -0.0024, 0.0876, -2.1516, 1.9460 },
            { -0.8406, 0.8405, 0.0876, 0.1776, -2.1519, 1.5370 },
            { -0.7637, 0.7637, 0.1776, 0.2676, -2.0762, 0.9689 },
            { -0.7335, 0.7335, 0.2676, 0.3576, -1.9736, 0.7844 },
            { -0.6980, 0.6980, 0.3576, 0.4476, -1.8966, 0.6394 },
            { -0.6561, 0.6561, 0.4476, 0.5376, -1.8419, 0.4634 },
            { -0.6087, 0.6087, 0.5376, 0.6276, -1.6069, 0.3363 },
            { -0.3790, 0.3790, 0.6276, 0.6527, -0.9367, -0.0783 },
        },
        NEV_Cybertruck = {
            { -0.9270, 0.9270, -0.6320, -0.5420, -0.9875, -0.9148 },
            { -0.9125, 0.9125, -0.5420, -0.4520, -2.3844, 2.4642 },
            { -0.9208, 0.9208, -0.4520, -0.3620, -2.4868, 2.4970 },
            { -0.9314, 0.9314, -0.3620, -0.1820, -2.5362, 2.5365 },
            { -0.9314, 0.9314, -0.1820, 0.0880, -2.4465, 2.5155 },
            { -0.8938, 0.8938, 0.0880, 0.1780, -2.4531, 2.5135 },
            { -0.8923, 0.8923, 0.1780, 0.2680, -2.4598, 2.2372 },
            { -0.8923, 0.8923, 0.2680, 0.3580, -2.4660, 1.9609 },
            { -0.8527, 0.8527, 0.3580, 0.4480, -2.3775, 1.6846 },
            { -0.8153, 0.8153, 0.4480, 0.5380, -1.7291, 1.4082 },
            { -0.7779, 0.7779, 0.5380, 0.6280, -1.0808, 1.1319 },
            { -0.7304, 0.7304, 0.6280, 0.7180, -0.4324, 0.8556 },
            { -0.6626, 0.6626, 0.7180, 0.7983, 0.1812, 0.5940 },
        },
    },
}
return NEVLib.ChargeGunPoints

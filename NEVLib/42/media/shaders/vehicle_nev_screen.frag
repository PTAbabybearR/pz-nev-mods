/* Copyright (c) 2026 熊叔
This Source Code Form is subject to the terms of the Mozilla Public
License, v. 2.0. If a copy of the MPL was not distributed with this
file, You can obtain one at https://mozilla.org/MPL/2.0/.
Parts of this file reuse Project Zomboid content, (c) The Indie Stone; those
parts are not covered by this licence. See NOTICE.txt. */
#version 120

// The picture as painted, day and night: the light around the car is left out on purpose.
varying vec2 texCoords;

uniform sampler2D Texture;
uniform float Alpha;

void main()
{
	gl_FragColor = vec4(texture2D(Texture, texCoords).rgb, Alpha);
}

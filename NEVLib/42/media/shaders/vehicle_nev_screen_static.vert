/* Copyright (c) 2026 熊叔
This Source Code Form is subject to the terms of the Mozilla Public
License, v. 2.0. If a copy of the MPL was not distributed with this
file, You can obtain one at https://mozilla.org/MPL/2.0/.
Parts of this file reuse Project Zomboid content, (c) The Indie Stone; those
parts are not covered by this licence. See NOTICE.txt. */
#version 330

// vehicle_nev_screen: a lit cabin screen, a small model of its own over the dark screen of the cabin.
varying vec2 texCoords;

layout (location = 0) in vec4 vertex;
layout (location = 1) in vec4 normal;
layout (location = 2) in vec2 uv;

uniform mat4 ModelViewProjection;
uniform mat4 transform;
uniform float targetDepth = 0.5;

void main()
{
	texCoords = uv.st;
	vec4 o = ModelViewProjection * transform * vec4(vertex.xyz, 1.0);
	float clip = ((o.z+1.0) / 2.0) + targetDepth - 0.5;
	o.z = (clip*2.0)-1.0;
	gl_Position = o;
}

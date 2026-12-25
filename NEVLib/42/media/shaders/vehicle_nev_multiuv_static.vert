/* Copyright (c) 2026 熊叔
This Source Code Form is subject to the terms of the Mozilla Public
License, v. 2.0. If a copy of the MPL was not distributed with this
file, You can obtain one at https://mozilla.org/MPL/2.0/.
Parts of this file reuse Project Zomboid content, (c) The Indie Stone; those
parts are not covered by this licence. See NOTICE.txt. */
#version 330

// vehicle_nev_multiuv, models that do not move on a bone. The attribute locations are the engine's.
varying vec3 vertNormal;
varying vec3 viewDir;
varying vec2 texCoords;
varying vec2 texCoords1;

layout (location = 0) in vec4 vertex;
layout (location = 1) in vec4 normal;
layout (location = 2) in vec2 uv;
layout (location = 3) in vec2 uv2;

uniform mat4 ModelViewProjection;
uniform mat4 transform;
uniform float targetDepth = 0.5;

// The game camera is orthographic: one view direction for the whole draw, the model-space direction that moves nothing
// on screen, signed toward the smaller depth.
vec3 towardCamera(mat4 mvp)
{
	vec3 sx = vec3(mvp[0][0], mvp[1][0], mvp[2][0]);
	vec3 sy = vec3(mvp[0][1], mvp[1][1], mvp[2][1]);
	vec3 sz = vec3(mvp[0][2], mvp[1][2], mvp[2][2]);
	vec3 d = normalize(cross(sx, sy));
	return dot(d, sz) > 0.0 ? -d : d;
}

void main()
{
	texCoords = uv.st;
	texCoords1 = uv2.st;
	vertNormal = (transform * vec4(normal.xyz, 0.0)).xyz;
	viewDir = towardCamera(ModelViewProjection);
	vec4 o = ModelViewProjection * transform * vec4(vertex.xyz, 1.0);
	float clip = ((o.z+1.0) / 2.0) + targetDepth - 0.5;
	o.z = (clip*2.0)-1.0;
	gl_Position = o;
}

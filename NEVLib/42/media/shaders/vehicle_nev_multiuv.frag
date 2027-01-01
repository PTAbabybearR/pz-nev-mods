/* Copyright (c) 2026 熊叔
This Source Code Form is subject to the terms of the Mozilla Public
License, v. 2.0. If a copy of the MPL was not distributed with this
file, You can obtain one at https://mozilla.org/MPL/2.0/.
Parts of this file reuse Project Zomboid content, (c) The Indie Stone; those
parts are not covered by this licence. See NOTICE.txt. */
#version 120

// The shader of every NEV body, door, lid, window and add-on on the car's skin: vanilla vehicle_multiuv_noreflect plus
// paint finishes and see-through glass. Zones, rust, damage, blood, lamps and the random tint are vanilla's.
// What the skin's alpha means (docs/design/vehicle-shader.md):
//   in a window zone of the mask: how opaque the pane is, 255 = opaque as in vanilla
//   elsewhere: 255 no gloss, 254 gloss, 253 brushed metal, 252 matte, lower = vanilla's share of the random tint
// UV1 u of 2 and more: an extra shell of dark glass that only a first-person view mod draws; dropped here.
// The name starts with "vehicle" for the engine's vehicle texture size limit and holds "multiuv" for Viewpoint.

varying vec3 vertNormal;
varying vec3 viewDir;
varying vec2 texCoords;
varying vec2 texCoords1;

uniform sampler2D Texture0;
uniform vec4 TexturePainColor;
uniform sampler2D TextureRust;
uniform float TextureRustA;
uniform sampler2D TextureMask;
uniform sampler2D TextureLights; 
uniform sampler2D TextureDamage1Overlay;
uniform sampler2D TextureDamage1Shell;
uniform sampler2D TextureDamage2Overlay;
uniform sampler2D TextureDamage2Shell;

uniform mat4 TextureUninstall1;
uniform mat4 TextureUninstall2;
uniform mat4 TextureLightsEnables1;
uniform mat4 TextureLightsEnables2;
uniform mat4 TextureDamage1Enables1;
uniform mat4 TextureDamage1Enables2;
uniform mat4 TextureDamage2Enables1;
uniform mat4 TextureDamage2Enables2;
uniform mat4 MatBlood1Enables1;
uniform mat4 MatBlood1Enables2;
uniform mat4 MatBlood2Enables1;
uniform mat4 MatBlood2Enables2;

uniform vec3 TintColour;

uniform vec3 AmbientColour;
uniform vec3 Light0Direction;
uniform vec3 Light0Colour;
uniform vec3 Light1Direction;
uniform vec3 Light1Colour;
uniform vec3 Light2Direction;
uniform vec3 Light2Colour;
uniform vec3 Light3Direction;
uniform vec3 Light3Colour;
uniform vec3 Light4Direction;
uniform vec3 Light4Colour;

#include "util/math"
#include "util/dommat4"

#include "vehicle_common.frag"

const float FINISH_LOWEST = 251.5 / 255.0;

// vehicle_nev_multiuv_fixed 里是 1：那一份给拆不下来的玻璃（天窗、三角窗）用。它们的贴图落在能拆的玻璃（后挡）的
// 分区里，引擎按那个零件给整个分区设破损、血迹和「已拆」，后挡一碎或一拆，固定玻璃就跟着变成灰板。
// 两份文件只差这一行（tests/unit/nev_cabin_view_test.lua 会查）。
const float FIXED_PANE = 0.0;

// How much the sky and a lamp add at the centre of a highlight.
const float SKY_GAIN = 0.55;
const float LAMP_GAIN = 0.80;

// Share of the paint's light left where the finish reflects the ground (x) and the sky (y). Light paint is close to
// white in daylight already, so a highlight only shows if the paint around it is darker.
const vec2 GLOSS_SHADE = vec2(0.68, 0.87);
const vec2 BRUSHED_SHADE = vec2(0.62, 0.92);

// The engine hands a vehicle the lamp's direction with height and length swapped, and the height taken at the ground
// (Shader.setLight); vanilla's diffuse light keeps that, a highlight needs the real one.
vec3 lampDir(vec3 dir)
{
	return normalize(vec3(dir.x, max(dir.z, 0.0) + 0.5, dir.y));
}

// Vanilla cuts the light into three steps; their hard edges hide a finish, so paint with one is lit smoothly.
// The steps round up, by a sixth on average; the smooth light adds the same, so the paint is as bright as before.
void diffuse(inout vec3 lighting, vec3 normal, vec3 dir, vec3 colour, float smoothly)
{
	float d = max(dot(normal, normalize(dir)), 0.0);
	float stepped = d;
	quantise(stepped, 3.0);
	lighting += colour * mix(stepped, min(d + min(d, 1.0 / 6.0), 1.0), smoothly);
}

// A car's mesh lies on its back in the shader: the roof is at -z, the nose at +y. The finishes need height in y.
vec3 upright(vec3 a)
{
	return vec3(a.x, -a.z, a.y);
}

float streak(vec3 grain, vec3 h)
{
	float th = dot(grain, h) / max(length(grain), 0.05);
	return pow(max(1.0 - th * th, 0.0), 14.0);
}

// finish: x gloss, y brushed, z matte, one of them 1 on paint
float lobe(vec3 n, vec3 l, vec3 v, vec3 finish)
{
	vec3 h = normalize(l + v);
	float nh = max(dot(n, h), 0.0);
	// brushed: the highlight stretches across the grain, which runs along the car, and across it on the nose and tail
	float across = n.z * n.z;
	float brushed = mix(streak(vec3(0.0, 0.0, 1.0) - n * n.z, h), streak(vec3(1.0, 0.0, 0.0) - n * n.x, h), smoothstep(0.35, 0.65, across)) * nh * nh;
	return step(0.0, dot(n, l)) * (finish.x * pow(nh, 36.0) + finish.y * 0.60 * brushed + finish.z * 0.26 * pow(nh, 4.0));
}

// The ground and the sky in the paint: a soft edge at the horizon on gloss, a long fade on brushed metal.
float shade(float up, vec3 finish)
{
	float gloss = mix(GLOSS_SHADE.x, GLOSS_SHADE.y, smoothstep(-0.25, 0.20, up));
	float brushed = mix(BRUSHED_SHADE.x, BRUSHED_SHADE.y, smoothstep(-0.80, 0.90, up));
	return 1.0 + finish.x * (gloss - 1.0) + finish.y * (brushed - 1.0);
}

void main()
{
	if (texCoords1.x > 1.5)
		discard;

	vec3 normal = normalize(vertNormal);
	vec4 tex = texture2D(Texture0, texCoords);
	vec3 col = tex.xyz;

	vec4 texColorMask = texture2D(TextureMask, texCoords);
	vec4 texColorRust = texture2D(TextureRust, texCoords1);
	vec4 texColorLights = texture2D(TextureLights, texCoords);
	vec4 texColorDamage1Shell = texture2D(TextureDamage1Shell, texCoords1);
	vec4 texColorDamage2Shell = texture2D(TextureDamage2Shell, texCoords1);
	vec4 texColorBloodMask = texture2D(TextureDamage1Overlay, texCoords1);
	vec4 texColorBlood = texture2D(TextureDamage2Overlay, texCoords1);

	vec3 TintColourNew = desaturate(TintColour, 0.3);

	mat4 texen1 = mat4( 0.0 );
	texen1[0][0] = (1.0-step(0.01,length(texColorMask.xyz-colZone1)));
	texen1[0][1] = (1.0-step(0.01,length(texColorMask.xyz-colZone2)));
	texen1[0][2] = (1.0-step(0.01,length(texColorMask.xyz-colZone3)));
	texen1[0][3] = (1.0-step(0.01,length(texColorMask.xyz-colZone4)));
	texen1[1][0] = (1.0-step(0.01,length(texColorMask.xyz-colZone5)));
	texen1[1][1] = (1.0-step(0.01,length(texColorMask.xyz-colZone6)));
	texen1[1][2] = (1.0-step(0.01,length(texColorMask.xyz-colZone7)));
	texen1[1][3] = (1.0-step(0.01,length(texColorMask.xyz-colZone8)));
	texen1[2][0] = (1.0-step(0.01,length(texColorMask.xyz-colZone9)));
	texen1[2][1] = (1.0-step(0.01,length(texColorMask.xyz-colZone10)));
	texen1[2][2] = (1.0-step(0.01,length(texColorMask.xyz-colZone11)));
	texen1[2][3] = (1.0-step(0.01,length(texColorMask.xyz-colZone12)));
	texen1[3][0] = (1.0-step(0.01,length(texColorMask.xyz-colZone13)));
	texen1[3][1] = (1.0-step(0.01,length(texColorMask.xyz-colZone14)));
	texen1[3][2] = (1.0-step(0.01,length(texColorMask.xyz-colZone15)));
	texen1[3][3] = (1.0-step(0.01,length(texColorMask.xyz-colZone16)));

	mat4 texen2 = mat4( 0.0 );
	texen2[0][0] = (1.0-step(0.01,length(texColorMask.xyz-colZone17)));
	texen2[0][1] = (1.0-step(0.01,length(texColorMask.xyz-colZone18)));
	texen2[0][2] = (1.0-step(0.01,length(texColorMask.xyz-colZone19)));
	texen2[0][3] = (1.0-step(0.01,length(texColorMask.xyz-colZone20)));
	texen2[1][0] = (1.0-step(0.01,length(texColorMask.xyz-colZone21)));
	texen2[1][1] = (1.0-step(0.01,length(texColorMask.xyz-colZone22)));
	texen2[1][2] = (1.0-step(0.01,length(texColorMask.xyz-colZone23)));
	texen2[1][3] = (1.0-step(0.01,length(texColorMask.xyz-colZone24)));
	texen2[2][0] = (1.0-step(0.01,length(texColorMask.xyz-colZone25)));
	texen2[2][1] = (1.0-step(0.01,length(texColorMask.xyz-colZone26)));
	texen2[2][2] = (1.0-step(0.01,length(texColorMask.xyz-colZone27)));

	float t1en = step(0.5, dommat4(texen1, TextureLightsEnables1) + dommat4(texen2, TextureLightsEnables2) );
	float t2en = step(0.5, dommat4(texen1, TextureDamage1Enables1) + dommat4(texen2, TextureDamage1Enables2) );
	float t3en = step(0.5, dommat4(texen1, TextureDamage2Enables1) + dommat4(texen2, TextureDamage2Enables2) );
	float t4en = step(0.5, dommat4(texen1, TextureUninstall1) + dommat4(texen2, TextureUninstall2) );

	float windowAlpha = clamp(texen1[1][2] + texen1[1][3] + texen1[2][0] + texen1[2][1] + texen1[2][2] + texen1[2][3], 0.0, 1.0);

	// 固定玻璃不带同分区那块车窗的任何状态
	float zoneState = 1.0 - FIXED_PANE * windowAlpha;
	t2en *= zoneState;
	t3en *= zoneState;
	t4en *= zoneState;
	float frontAlpha = clamp(texen1[0][0] + texen2[0][1] + texen2[0][2], 0.0, 1.0);
	float tailAlpha = clamp(texen1[0][1] + texen2[0][3] + texen2[1][0] + texen2[1][1] + texen2[1][2], 0.0, 1.0);
	float noTintAlpha = clamp(windowAlpha + frontAlpha + tailAlpha, 0.0, 1.0);

	float isPaint = step(FINISH_LOWEST, tex.a) * (1.0 - windowAlpha);
	float code = floor(tex.a * 255.0 + 0.5);
	vec3 finish = isPaint * vec3(float(code == 254.0), float(code == 253.0), float(code == 252.0));

	float smoothly = finish.x + finish.y + finish.z;
	vec3 lighting = AmbientColour;
	diffuse(lighting, normal, Light0Direction, Light0Colour, smoothly);
	diffuse(lighting, normal, Light1Direction, Light1Colour, smoothly);
	diffuse(lighting, normal, Light2Direction, Light2Colour, smoothly);
	diffuse(lighting, normal, Light3Direction, Light3Colour, smoothly);
	diffuse(lighting, normal, Light4Direction, Light4Colour, smoothly);
	lighting = clamp(lighting, 0.0, 1.0);

	// random tint: not on a pane or a finish, whose alpha means something else
	vec3 fragHSV = rgb2hsv(col.rgb).xyz;
	fragHSV.x = TexturePainColor.x;
	fragHSV.y = clamp(fragHSV.y + TexturePainColor.y - 0.5, 0.0, 0.9999);
	fragHSV.z = clamp(fragHSV.z + TexturePainColor.z - 0.5, 0.0, 0.9999);
	fragHSV.xyz = mod(fragHSV.xyz, 1.0);
	col = mix(col, hsv2rgb(fragHSV), (1.0 - tex.a) * (1.0 - windowAlpha) * (1.0 - step(FINISH_LOWEST, tex.a)));

	// what hides the paint's gloss and the view through a pane
	float covered = texColorRust.a * TextureRustA;
	col = mix(col, texColorRust.xyz, covered);

	// dents show the paint under them: the skin's own colour, or the random tint where the skin takes one
	vec3 paintColor = mix(TexturePainColor.xyz, rgb2hsv(tex.rgb), step(FINISH_LOWEST, tex.a));
	float intensity = (dommat4(texen1, MatBlood1Enables1) + dommat4(texen2, MatBlood1Enables2)) * zoneState;
	float maskAlpha = step(0.5, dommat4(texen1, MatBlood2Enables1) + dommat4(texen2, MatBlood2Enables2)) * zoneState;

	// blood below damage on windows, above it on the body
	vec3 clean = col;
	col = addBlood(texColorBlood, texColorBloodMask, intensity, maskAlpha * windowAlpha, lighting, TintColourNew, col);
	covered = max(covered, clamp(length(col - clean) * 4.0, 0.0, 1.0));

	col = addDamage(col, texColorDamage1Shell, paintColor, lighting, TintColourNew, t2en*(1.0-noTintAlpha));
	col = mix(col, texColorDamage1Shell.xyz, texColorDamage1Shell.a*t2en*noTintAlpha);
	covered = max(covered, texColorDamage1Shell.a * t2en);

	col = addDamage(col, texColorDamage2Shell, paintColor, lighting, TintColourNew, t3en*(1.0-noTintAlpha));
	col = mix(col, texColorDamage2Shell.xyz, texColorDamage2Shell.a*t3en*noTintAlpha);
	covered = max(covered, texColorDamage2Shell.a * t3en);

	clean = col;
	col = addBlood(texColorBlood, texColorBloodMask, intensity, maskAlpha * (1.0 - windowAlpha), lighting, TintColourNew, col);
	covered = max(covered, clamp(length(col - clean) * 4.0, 0.0, 1.0));

	col = mix(col, vec3(0.2), t4en);
	covered = max(covered, t4en);

	col *= lighting * TintColourNew;

	// The sky light comes from above, over the left shoulder of the camera, so it stays put while the car turns.
	vec3 facing = upright(normal);
	vec3 view = upright(normalize(viewDir));
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 ahead = normalize(view - up * view.y + vec3(0.0001, 0.0, 0.0));
	vec3 sky = normalize(up * 1.1 - ahead * 0.35 + cross(ahead, up) * 0.45);
	col *= mix(shade(2.0 * dot(facing, view) * facing.y - view.y, finish), 1.0, covered);
	vec3 gloss = AmbientColour * SKY_GAIN * lobe(facing, sky, view, finish);
	gloss += Light0Colour * LAMP_GAIN * lobe(facing, lampDir(Light0Direction), view, finish);
	gloss += Light1Colour * LAMP_GAIN * lobe(facing, lampDir(Light1Direction), view, finish);
	gloss += Light2Colour * LAMP_GAIN * lobe(facing, lampDir(Light2Direction), view, finish);
	gloss += Light3Colour * LAMP_GAIN * lobe(facing, lampDir(Light3Direction), view, finish);
	gloss += Light4Colour * LAMP_GAIN * lobe(facing, lampDir(Light4Direction), view, finish);
	col += gloss * TintColourNew * (1.0 - covered);

	// after the light around the car, so lamps that are on are not dimmed
	col = mix(col, texColorLights.xyz, texColorLights.a*t1en);

	float opacity = mix(1.0, max(tex.a, covered), windowAlpha);
	gl_FragColor = vec4(col, opacity * TexturePainColor.a);
}

shader_type canvas_item;
// Full-screen backdrop for modal screens: the (paused) game behind them, re-displayed on a warm
// amber phosphor tube. Dark enough that the UI on top stays the brightest thing on screen.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float blur_lod : hint_range(0.0, 4.0) = 1.4;
uniform vec4 tint : source_color = vec4(1.0, 0.66, 0.30, 1.0);
uniform float tint_mix : hint_range(0.0, 1.0) = 0.72;
uniform float darken : hint_range(0.0, 1.0) = 0.40;

vec3 crt_src(vec2 uv) {
	vec3 c = textureLod(screen_tex, uv, blur_lod).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	vec3 mono = tint.rgb * pow(l, 0.85) * 1.35;
	return mix(c, mono, tint_mix) * darken;
}

#include "res://src/ui/shaders/crt_common.gdshaderinc"

void fragment() {
	COLOR = crt_apply(SCREEN_UV, FRAGCOORD.xy, TIME, SCREEN_PIXEL_SIZE);
}

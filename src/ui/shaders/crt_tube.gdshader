shader_type canvas_item;
// Displays a low-resolution source texture (the title screen's Loom feed) on the CRT tube.

uniform sampler2D src_tex : filter_linear, repeat_disable;

vec3 crt_src(vec2 uv) {
	return texture(src_tex, uv).rgb;
}

#include "res://src/ui/shaders/crt_common.gdshaderinc"

void fragment() {
	COLOR = crt_apply(UV, FRAGCOORD.xy, TIME, SCREEN_PIXEL_SIZE);
}

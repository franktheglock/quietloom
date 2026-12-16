shader_type canvas_item;
// Light scanline + hum-bar pass laid over UI panels so crisp text still reads as being on the
// same tube as the background. No warping, so hit areas stay exactly where they are drawn.

uniform float strength : hint_range(0.0, 1.0) = 0.16;
uniform float period : hint_range(2.0, 8.0) = 3.0;
uniform float motion : hint_range(0.0, 1.0) = 1.0;
uniform float band_strength : hint_range(0.0, 0.2) = 0.035;
uniform vec4 band_color : source_color = vec4(1.0, 0.76, 0.42, 1.0);

void fragment() {
	float line = step(period - 1.0, mod(FRAGCOORD.y, period));
	float d = fract(SCREEN_UV.y - TIME * 0.055 * motion + 0.5) - 0.5;
	float band = exp(-d * d * 260.0) * motion;
	float a_line = line * strength * (1.0 - band * 0.6);
	float a_band = band * band_strength * (1.0 - line);
	COLOR = vec4(mix(vec3(0.0), band_color.rgb, a_band / max(a_band + a_line, 0.0001)), a_line + a_band);
}

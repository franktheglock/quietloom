shader_type canvas_item;
render_mode unshaded;

// One jump-flooding pass. Reads the nearest-seed map from prev_tex, checks the 8
// neighbours at `jump` texels and keeps the closest seed. The final pass converts
// the winning seed into a distance in view pixels (R channel).
uniform sampler2D prev_tex : filter_nearest, repeat_disable;
uniform vec2 df_size;
uniform int jump;
uniform float final_pass;
uniform vec2 df_texel;     // view pixels per distance-field texel (x, y)

void fragment() {
	ivec2 p = ivec2(floor(UV * df_size));
	ivec2 sz = ivec2(df_size);
	vec2 best = texture(prev_tex, (vec2(p) + 0.5) / df_size).rg;
	float best_d = 1.0e20;
	if (best.x >= 0.0) {
		vec2 dd = (best - vec2(p)) * df_texel;
		best_d = dot(dd, dd);
	}
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			if (i == 0 && j == 0) {
				continue;
			}
			ivec2 q = p + ivec2(i, j) * jump;
			if (q.x < 0 || q.y < 0 || q.x >= sz.x || q.y >= sz.y) {
				continue;
			}
			vec2 s = texture(prev_tex, (vec2(q) + 0.5) / df_size).rg;
			if (s.x >= 0.0) {
				vec2 dd = (s - vec2(p)) * df_texel;
				float d2 = dot(dd, dd);
				if (d2 < best_d) {
					best_d = d2;
					best = s;
				}
			}
		}
	}
	if (final_pass > 0.5) {
		float dist = 1.0e6;
		if (best.x >= 0.0) {
			dist = sqrt(best_d);
		}
		COLOR = vec4(dist, 0.0, 0.0, 1.0);
	} else {
		COLOR = vec4(best, 0.0, 1.0);
	}
}

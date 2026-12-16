shader_type canvas_item;
render_mode unshaded;

// Collapses the finest merged cascade (N0 angular bins per probe) into one scalar
// irradiance value per probe. Output resolution = level-0 probe grid.
uniform sampler2D m0_tex : filter_nearest, repeat_disable;
uniform vec2 irr_size;
uniform vec2 m0_size;

const int N0 = 8;

void fragment() {
	ivec2 p = ivec2(floor(UV * irr_size));
	vec3 sum = vec3(0.0);
	for (int i = 0; i < N0; i++) {
		float fx = float(p.x * N0 + i);
		float fy = float(p.y);
		vec2 uv = (vec2(fx, fy) + 0.5) / m0_size;
		sum += texture(m0_tex, uv).rgb;
	}
	COLOR = vec4(sum / float(N0), 1.0);
}

shader_type canvas_item;
render_mode unshaded;

// Jump-flooding distance field, pass 0: every occluder texel becomes its own seed
// (stored as the texel coordinate in RG); free texels store (-1, -1).
uniform sampler2D occl_tex : filter_linear, repeat_disable;
uniform vec2 df_size;
uniform float threshold = 0.35;

void fragment() {
	ivec2 p = ivec2(floor(UV * df_size));
	vec2 uv = (vec2(p) + 0.5) / df_size;
	float o = texture(occl_tex, uv).r;
	if (o > threshold) {
		COLOR = vec4(float(p.x), float(p.y), 0.0, 1.0);
	} else {
		COLOR = vec4(-1.0, -1.0, 0.0, 1.0);
	}
}

shader_type canvas_item;
render_mode unshaded;

// Draws an occluder proxy into the quarter-resolution occluder map.
// Anything whose red channel is above 0.5 blocks light; everything else is discarded
// so that overlapping proxies (white over black) never erase each other.
void fragment() {
	float r = texture(TEXTURE, UV).r;
	float a = step(0.5, r) * COLOR.a;
	COLOR = vec4(1.0, 1.0, 1.0, a);
}

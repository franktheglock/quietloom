// Shared amber-phosphor CRT tube. Include AFTER defining `vec3 crt_src(vec2 uv)`.
// Used by crt_feed (frozen game behind modal screens) and crt_tube (title-screen Loom feed).
//
// crt_apply(uv, frag_px, t, screen_px) -> vec4
//   uv         0..1 across the tube face
//   frag_px    FRAGCOORD.xy (real window pixels, for the aperture mask, grain and scanline pitch)
//   t          TIME
//   screen_px  SCREEN_PIXEL_SIZE

uniform float curvature : hint_range(0.0, 0.3) = 0.07;
uniform float scan_period : hint_range(1.5, 8.0) = 3.0;     // real pixels per scanline
uniform float scan_strength : hint_range(0.0, 1.0) = 0.42;
uniform float mask_strength : hint_range(0.0, 1.0) = 0.10;
uniform float aberration : hint_range(0.0, 0.01) = 0.0016;
uniform float glow : hint_range(0.0, 2.0) = 0.45;
uniform float roll_speed = 0.055;
uniform float roll_strength : hint_range(0.0, 0.5) = 0.07;
uniform float noise_strength : hint_range(0.0, 0.3) = 0.035;
uniform float flicker : hint_range(0.0, 0.2) = 0.018;
uniform float vignette : hint_range(0.0, 2.0) = 0.55;
uniform float brightness = 1.0;
uniform float motion : hint_range(0.0, 1.0) = 1.0;          // 0 = reduced motion (no roll / jitter / flicker)
uniform float power_on : hint_range(0.0, 1.0) = 1.0;        // tube warm-up: 0 = a bright line, 1 = full picture
uniform vec4 bezel_color : source_color = vec4(0.010, 0.008, 0.006, 1.0);

float crt_hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

vec2 crt_barrel(vec2 uv, float k) {
	vec2 c = uv * 2.0 - 1.0;
	float r2 = dot(c, c);
	c *= (1.0 + k * r2) / (1.0 + k);
	return c * 0.5 + 0.5;
}

vec3 crt_rgb(vec2 uv, float ab) {
	return vec3(crt_src(uv + vec2(ab, 0.0)).r, crt_src(uv).g, crt_src(uv - vec2(ab, 0.0)).b);
}

vec4 crt_apply(vec2 uv, vec2 frag_px, float t, vec2 screen_px) {
	float tm = t * motion;
	// Tube warm-up: the picture opens out of a bright horizontal line.
	float po = clamp(power_on, 0.0, 1.0);
	vec2 c0 = uv - 0.5;
	c0.y /= max(po * po, 0.003);
	c0.x /= max(min(1.0, po * 2.6), 0.03);
	uv = c0 + 0.5;

	// Rolling hum bar + per-line sync jitter.
	float d = fract(uv.y - tm * roll_speed + 0.5) - 0.5;
	float band = exp(-d * d * 260.0) * motion;
	float line_id = floor(frag_px.y / scan_period);
	uv.x += (crt_hash(vec2(line_id, floor(tm * 18.0))) - 0.5) * 0.0007 * motion;
	uv.x += band * 0.0035;

	vec2 cv = crt_barrel(uv, curvature);
	vec2 e = smoothstep(vec2(0.0), vec2(0.003), cv) * smoothstep(vec2(0.0), vec2(0.003), 1.0 - cv);
	float inside = e.x * e.y;

	vec3 col = crt_rgb(cv, aberration);
	// Phosphor bloom: a cheap cross blur, squared so only bright things bleed.
	float o = 0.0045;
	vec3 bl = crt_src(cv + vec2(o, 0.0)) + crt_src(cv - vec2(o, 0.0)) + crt_src(cv + vec2(0.0, o * 1.6)) + crt_src(cv - vec2(0.0, o * 1.6));
	bl *= 0.25;
	col += bl * bl * glow;

	// Scanlines: the beam widens on bright content, like a real tube.
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	float sl = 0.5 + 0.5 * cos((frag_px.y / scan_period) * 6.2831853);
	float beam = mix(sl, 1.0, clamp(lum * 0.55, 0.0, 0.55));
	col *= mix(1.0, beam, scan_strength);

	// Aperture grille.
	float m = mod(frag_px.x, 3.0);
	vec3 mk = vec3(m < 1.0 ? 1.0 : 0.72, (m >= 1.0 && m < 2.0) ? 1.0 : 0.72, m >= 2.0 ? 1.0 : 0.72);
	col *= mix(vec3(1.0), mk, mask_strength);

	col *= 1.0 + band * roll_strength;
	col *= 1.0 + flicker * motion * (crt_hash(vec2(floor(t * 24.0), 7.31)) - 0.5);
	col += (crt_hash(frag_px + fract(t * 0.71) * vec2(91.7, 33.1)) - 0.5) * noise_strength;

	vec2 vc = cv * 2.0 - 1.0;
	col *= clamp(1.0 - vignette * dot(vc * vc, vec2(0.5)) , 0.0, 1.0);
	col *= brightness;
	// Warm-up flash.
	col *= 1.0 + (1.0 - po) * 3.0;
	col = max(col, vec3(0.0));
	return vec4(mix(bezel_color.rgb, col, inside), 1.0);
}

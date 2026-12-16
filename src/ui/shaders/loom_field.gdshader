shader_type canvas_item;
// Title-screen feed (rendered small, ~640x360, then shown through crt_tube):
// warm dust nebula, parallax star drift, and the Loom: a lattice of lantern-stars joined by
// threads with signal pulses running along them. Near the Quiet (a violet-black hole) the
// lanterns are dark and the threads fray; elsewhere a lantern occasionally gutters out.

uniform float motion : hint_range(0.0, 1.0) = 1.0;
uniform vec2 quiet_center = vec2(0.52, -0.08);
uniform float loom_scale = 7.5;
uniform float left_shade : hint_range(0.0, 1.0) = 0.6;   // darkens the left side behind the menu

const mat2 ROT = mat2(vec2(0.9492, -0.3146), vec2(0.3146, 0.9492));      // ~18.3 deg
const mat2 ROT_INV = mat2(vec2(0.9492, 0.3146), vec2(-0.3146, 0.9492));

float h21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

vec2 h22(vec2 p) {
	float n = h21(p);
	return vec2(n, h21(p + n * 17.17));
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), u.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec2(11.7, 3.1);
		a *= 0.5;
	}
	return s;
}

float seg_dist(vec2 p, vec2 a, vec2 b, out float s) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	s = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * s);
}

// Lattice node: jittered point inside cell c (lattice space).
vec2 node_pos(vec2 c) {
	return c + 0.5 + (h22(c) - 0.5) * 0.55;
}

// 0..1 how lit a lantern is. Dark near the Quiet; occasionally gutters and relights.
float lantern_alive(vec2 c, vec2 drift, float t) {
	vec2 np = node_pos(c);
	vec2 sp = ROT_INV * ((np - drift) / loom_scale);
	float qd = length(sp - quiet_center);
	float alive = smoothstep(0.22, 0.52, qd);
	float h = h21(c + 3.7);
	float ev = fract(h * 5.3 + t * (0.010 + 0.012 * h));
	float gutter = 1.0 - 0.9 * smoothstep(0.90, 0.92, ev) * (1.0 - smoothstep(0.985, 1.0, ev));
	return alive * gutter;
}

void fragment() {
	vec2 res = 1.0 / SCREEN_PIXEL_SIZE;
	float aspect = res.x / max(res.y, 1.0);
	vec2 uv = UV;
	vec2 p = (uv - 0.5) * vec2(aspect, 1.0);
	float t = TIME * motion;

	// Base: warm ink with a faint horizon lift.
	vec3 col = mix(vec3(0.030, 0.020, 0.014), vec3(0.012, 0.009, 0.008), uv.y);

	// Nebula dust, drifting.
	vec2 q = p * 1.7 + vec2(t * 0.010, -t * 0.004);
	float n = fbm(q + 0.8 * fbm(q * 1.6 + vec2(t * 0.015, 0.0)));
	col += vec3(0.62, 0.32, 0.10) * pow(n, 2.8) * 0.75;
	col += vec3(0.30, 0.12, 0.05) * pow(fbm(q * 0.6 - 4.0), 3.0) * 0.6;

	// The Quiet: a violet-black hole with a slowly breathing event ring.
	vec2 qv = p - quiet_center;
	float qd = length(qv);
	float quiet = smoothstep(0.40, 0.04, qd);
	col = mix(col, vec3(0.008, 0.005, 0.014), quiet * 0.92);
	float ang = atan(qv.y, qv.x);
	float ring_r = 0.17 + 0.008 * sin(t * 0.6 + ang * 3.0) + 0.004 * sin(t * 1.7 - ang * 5.0);
	float fray = 0.6 + 0.4 * vnoise(vec2(ang * 4.0, t * 0.3));
	col += vec3(0.36, 0.20, 0.52) * smoothstep(0.012, 0.0, abs(qd - ring_r)) * 0.16 * fray;
	col += vec3(0.20, 0.10, 0.30) * smoothstep(0.12, 0.0, abs(qd - ring_r)) * 0.10;

	// Stars: three parallax layers drifting left.
	for (int layer = 0; layer < 3; layer++) {
		float fl = float(layer);
		float sc = 34.0 + fl * 26.0;
		vec2 g = (p + vec2(t * (0.003 + 0.004 * fl), t * 0.0008)) * sc;
		vec2 id = floor(g);
		vec2 f = fract(g) - 0.5;
		float r = h21(id + fl * 19.0);
		if (r > 0.90) {
			vec2 o = (h22(id + 2.0) - 0.5) * 0.6;
			float d = length(f - o);
			float tw = 0.55 + 0.45 * sin(t * (0.8 + r * 3.0) + r * 60.0);
			vec3 sc_col = mix(vec3(1.0, 0.80, 0.56), vec3(0.95, 0.92, 0.84), h21(id + 9.0));
			col += sc_col * smoothstep(0.16, 0.0, d) * tw * (0.35 + fl * 0.22) * (1.0 - quiet);
		}
	}

	// The Loom.
	vec2 drift = vec2(t * 0.045, t * 0.016);
	vec2 lp = ROT * p * loom_scale + drift;
	vec2 cell = floor(lp);
	float threads = 0.0;
	float pulses = 0.0;
	float lamps = 0.0;
	float halo = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 c = cell + vec2(float(i), float(j));
			vec2 a = node_pos(c);
			float la = lantern_alive(c, drift, t);
			// Lantern.
			float dn = length(lp - a);
			float flick = 0.85 + 0.15 * sin(t * (2.0 + h21(c) * 3.0) + h21(c) * 40.0);
			lamps += la * flick * smoothstep(0.055, 0.0, dn);
			halo += la * 0.004 / (dn * dn + 0.010);
			// Threads to the right and lower neighbours.
			for (int k = 0; k < 2; k++) {
				vec2 cb = c + (k == 0 ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
				vec2 b = node_pos(cb);
				float lb = lantern_alive(cb, drift, t);
				float s;
				float ds = seg_dist(lp, a, b, s);
				float lit = min(la, lb);
				float fray = 0.25 + 0.75 * lit;
				threads += fray * smoothstep(0.030, 0.0, ds) * (0.30 + 0.70 * lit);
				float ph = h21(c + float(k) * 7.0);
				float pulse = pow(0.5 + 0.5 * sin((s * 1.0 - t * (0.35 + ph * 0.3) + ph) * 6.2831853), 24.0);
				pulses += lit * pulse * smoothstep(0.040, 0.0, ds);
			}
		}
	}
	vec3 thread_col = vec3(0.95, 0.56, 0.20);
	col += thread_col * threads * 0.075;
	col += vec3(1.0, 0.78, 0.45) * pulses * 0.42;
	col += vec3(1.0, 0.70, 0.36) * halo * 0.05;
	col += vec3(1.0, 0.88, 0.66) * lamps * 0.85;

	// Soft framing.
	vec2 vc = uv * 2.0 - 1.0;
	col *= 1.0 - 0.25 * dot(vc, vc);
	col *= mix(1.0 - left_shade, 1.0, smoothstep(0.08, 0.62, uv.x));
	COLOR = vec4(col, 1.0);
}

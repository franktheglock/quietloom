shader_type canvas_item;
render_mode unshaded;

// Temporal 2D upscaler for QUIETLOOM: motion-vector reprojection + temporal accumulation +
// FSR 1 EASU/RCAS spatial reconstruction. Current low-res world frame is reconstructed with
// EASU+RCAS; previous output is reprojected through camera transform (translation + zoom) and
// per-object motion vectors from the MotionMap viewport, neighbourhood-clamped (no ghosting),
// then blended with a reactive history weight. Algorithmic basis: AMD FidelityFX FSR 1
// (EASU + RCAS, MIT, v1.20210629) plus a lightweight temporal resolve custom to this 2D engine.

uniform sampler2D current_tex : filter_linear, repeat_disable;
uniform sampler2D history_tex : filter_linear, repeat_disable;
uniform sampler2D motion_tex : filter_nearest, repeat_disable;
uniform vec2 src_size = vec2(1600.0, 900.0);
uniform vec2 dst_size = vec2(1600.0, 900.0);
uniform vec4 cam_cur = vec4(0.0, 0.0, 1600.0, 900.0);   // centre.xy, view_world.xy (current frame)
uniform vec4 cam_prev = vec4(0.0, 0.0, 1600.0, 900.0);  // centre.xy, view_world.xy (previous frame)
uniform float reset_history = 0.0;
uniform float history_weight = 0.80;
uniform float motion_scale = 32.0;
uniform float sharpness = 0.2;

vec3 src_at(vec2 tc) {
	vec2 uv = clamp((tc + vec2(0.5)) / max(src_size, vec2(1.0)), vec2(0.0), vec2(1.0));
	return texture(current_tex, uv).rgb;
}

float luma2(vec3 c) {
	return c.r * 0.5 + c.g + c.b * 0.5;
}

void easu_tap(inout vec3 aC, inout float aW, vec2 off, vec2 dir, vec2 len2, float lob, float clp, vec3 c) {
	vec2 v = vec2(off.x * dir.x + off.y * dir.y, off.x * (-dir.y) + off.y * dir.x);
	v *= len2;
	float d2 = min(v.x * v.x + v.y * v.y, clp);
	float wB = (2.0 / 5.0) * d2 - 1.0;
	float wA = lob * d2 - 1.0;
	wB *= wB;
	wA *= wA;
	wB = (25.0 / 16.0) * wB - (25.0 / 16.0 - 1.0);
	float w = wB * wA;
	aC += c * w;
	aW += w;
}

void easu_set(inout vec2 dir, inout float len, vec2 pp, float w, float lA, float lB, float lC, float lD, float lE) {
	if (w <= 0.000001) {
		return;
	}
	float dc = lD - lC;
	float cb = lC - lB;
	float lenX = max(abs(dc), abs(cb));
	lenX = 1.0 / max(lenX, 0.000001);
	float dirX = lD - lB;
	dir.x += dirX * w;
	lenX = clamp(abs(dirX) * lenX, 0.0, 1.0);
	lenX *= lenX;
	len += lenX * w;
	float ec = lE - lC;
	float ca = lC - lA;
	float lenY = max(abs(ec), abs(ca));
	lenY = 1.0 / max(lenY, 0.000001);
	float dirY = lE - lA;
	dir.y += dirY * w;
	lenY = clamp(abs(dirY) * lenY, 0.0, 1.0);
	lenY *= lenY;
	len += lenY * w;
}

vec3 fsr_easu(vec2 out_px) {
	vec2 ratio = src_size / max(dst_size, vec2(1.0));
	vec2 pp = out_px * ratio + 0.5 * ratio - 0.5;
	vec2 fp = floor(pp);
	pp -= fp;
	// 12-tap pattern around f:
	//     b c
	//   e f g h
	//   i j k l
	//     n o
	vec3 col_b = src_at(fp + vec2(0.0, -1.0));
	vec3 col_c = src_at(fp + vec2(1.0, -1.0));
	vec3 col_e = src_at(fp + vec2(-1.0, 0.0));
	vec3 col_f = src_at(fp);
	vec3 col_g = src_at(fp + vec2(1.0, 0.0));
	vec3 col_h = src_at(fp + vec2(2.0, 0.0));
	vec3 col_i = src_at(fp + vec2(-1.0, 1.0));
	vec3 col_j = src_at(fp + vec2(0.0, 1.0));
	vec3 col_k = src_at(fp + vec2(1.0, 1.0));
	vec3 col_l = src_at(fp + vec2(2.0, 1.0));
	vec3 col_n = src_at(fp + vec2(0.0, 2.0));
	vec3 col_o = src_at(fp + vec2(1.0, 2.0));
	float bL = luma2(col_b);
	float cL = luma2(col_c);
	float eL = luma2(col_e);
	float fL = luma2(col_f);
	float gL = luma2(col_g);
	float hL = luma2(col_h);
	float iL = luma2(col_i);
	float jL = luma2(col_j);
	float kL = luma2(col_k);
	float lL = luma2(col_l);
	float nL = luma2(col_n);
	float oL = luma2(col_o);
	vec2 dir = vec2(0.0);
	float len = 0.0;
	easu_set(dir, len, pp, (1.0 - pp.x) * (1.0 - pp.y), bL, eL, fL, gL, jL);
	easu_set(dir, len, pp, pp.x * (1.0 - pp.y), cL, fL, gL, hL, kL);
	easu_set(dir, len, pp, (1.0 - pp.x) * pp.y, fL, iL, jL, kL, nL);
	easu_set(dir, len, pp, pp.x * pp.y, gL, jL, kL, lL, oL);
	vec2 dir2 = dir * dir;
	float dirR = dir2.x + dir2.y;
	bool zro = dirR < (1.0 / 32768.0);
	dirR = inversesqrt(max(dirR, 0.000001));
	dirR = zro ? 1.0 : dirR;
	dir.x = zro ? 1.0 : dir.x;
	dir *= dirR;
	len *= 0.5;
	len *= len;
	float stretch = (dir.x * dir.x + dir.y * dir.y) / max(abs(dir.x), abs(dir.y));
	vec2 len2 = vec2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);
	float lob = 0.5 + ((0.25 - 0.04) - 0.5) * len;
	float clp = 1.0 / lob;
	vec3 min4 = min(min(col_f, col_g), min(col_j, col_k));
	vec3 max4 = max(max(col_f, col_g), max(col_j, col_k));
	vec3 aC = vec3(0.0);
	float aW = 0.0;
	easu_tap(aC, aW, vec2(0.0, -1.0) - pp, dir, len2, lob, clp, col_b);
	easu_tap(aC, aW, vec2(1.0, -1.0) - pp, dir, len2, lob, clp, col_c);
	easu_tap(aC, aW, vec2(-1.0, 1.0) - pp, dir, len2, lob, clp, col_i);
	easu_tap(aC, aW, vec2(0.0, 1.0) - pp, dir, len2, lob, clp, col_j);
	easu_tap(aC, aW, vec2(0.0, 0.0) - pp, dir, len2, lob, clp, col_f);
	easu_tap(aC, aW, vec2(-1.0, 0.0) - pp, dir, len2, lob, clp, col_e);
	easu_tap(aC, aW, vec2(1.0, 1.0) - pp, dir, len2, lob, clp, col_k);
	easu_tap(aC, aW, vec2(2.0, 1.0) - pp, dir, len2, lob, clp, col_l);
	easu_tap(aC, aW, vec2(2.0, 0.0) - pp, dir, len2, lob, clp, col_h);
	easu_tap(aC, aW, vec2(1.0, 0.0) - pp, dir, len2, lob, clp, col_g);
	easu_tap(aC, aW, vec2(1.0, 2.0) - pp, dir, len2, lob, clp, col_o);
	easu_tap(aC, aW, vec2(0.0, 2.0) - pp, dir, len2, lob, clp, col_n);
	if (abs(aW) < 0.000001) {
		return col_f;
	}
	return min(max4, max(min4, aC / aW));
}

vec3 fsr_rcas(vec2 out_px) {
	// 3x3 cross neighbourhood of EASU-resolved pixels.
	vec3 col_b = fsr_easu(out_px + vec2(0.0, -1.0));
	vec3 col_d = fsr_easu(out_px + vec2(-1.0, 0.0));
	vec3 col_e = fsr_easu(out_px);
	vec3 col_f = fsr_easu(out_px + vec2(1.0, 0.0));
	vec3 col_h = fsr_easu(out_px + vec2(0.0, 1.0));
	float bL = luma2(col_b);
	float dL = luma2(col_d);
	float eL = luma2(col_e);
	float fL = luma2(col_f);
	float hL = luma2(col_h);
	float nz = 0.25 * bL + 0.25 * dL + 0.25 * fL + 0.25 * hL - eL;
	float maxL = max(max(bL, dL), max(fL, hL));
	float minL = min(min(bL, dL), min(fL, hL));
	nz = clamp(abs(nz) / max(maxL - minL, 0.000001), 0.0, 1.0);
	nz = -0.5 * nz + 1.0;
	vec3 mn4 = min(min(col_b, col_d), min(col_f, col_h));
	vec3 mx4 = max(max(col_b, col_d), max(col_f, col_h));
	vec3 hit_min = min(mn4, col_e) / max(4.0 * mx4, vec3(0.000001));
	vec3 hit_max = (vec3(1.0) - max(mx4, col_e)) / min(4.0 * mn4 - vec3(4.0), vec3(-0.000001));
	vec3 lobe3 = max(-hit_min, hit_max);
	float lobe = max(lobe3.r, max(lobe3.g, lobe3.b));
	lobe = clamp(lobe, -(0.25 - 1.0 / 16.0), 0.0) * exp2(-sharpness);
	lobe *= nz;
	float rcp_l = 1.0 / (4.0 * lobe + 1.0);
	return (lobe * (col_b + col_d + col_f + col_h) + col_e) * rcp_l;
}

vec3 raw_at(vec2 tc) {
	vec2 uv = clamp((tc + vec2(0.5)) / max(src_size, vec2(1.0)), vec2(0.0), vec2(1.0));
	return texture(current_tex, uv).rgb;
}

void fragment() {
	vec2 ip = clamp(floor(UV * dst_size), vec2(0.0), max(dst_size - vec2(1.0), vec2(0.0)));
	vec2 uv = (ip + 0.5) / max(dst_size, vec2(1.0));
	vec3 cur = fsr_rcas(ip);
	// Static-world reprojection through the camera transform (pan + zoom).
	vec2 world_pos = cam_cur.xy + (uv - 0.5) * cam_cur.zw;
	vec2 prev_uv = (world_pos - cam_prev.xy) / max(cam_prev.zw, vec2(1.0)) + 0.5;
	// Per-object motion vector map (RG = signed UV delta * motion_scale + 0.5).
	vec2 mot_px = texture(motion_tex, clamp(uv, vec2(0.0), vec2(1.0))).rg;
	vec2 mot_uv = (mot_px - vec2(128.0 / 255.0)) / max(motion_scale, 0.001);
	vec2 sample_uv = prev_uv + mot_uv;
	// Clamp history to the local current-frame colour neighbourhood to reject ghosting/disocclusion.
	vec2 sp = uv * src_size - vec2(0.5);
	vec2 sf = floor(sp);
	vec3 c00 = raw_at(sf + vec2(0.0, 0.0));
	vec3 c10 = raw_at(sf + vec2(1.0, 0.0));
	vec3 c01 = raw_at(sf + vec2(0.0, 1.0));
	vec3 c11 = raw_at(sf + vec2(1.0, 1.0));
	vec3 mn = min(min(c00, c10), min(c01, c11));
	vec3 mx = max(max(c00, c10), max(c01, c11));
	vec3 raw_c = (c00 + c10 + c01 + c11) * 0.25;
	vec3 pad = max(vec3(0.035), abs(raw_c) * 0.18);
	vec3 hist = texture(history_tex, clamp(sample_uv, vec2(0.0), vec2(1.0))).rgb;
	hist = clamp(hist, mn - pad, mx + pad);
	float in_view = step(0.0, sample_uv.x) * step(sample_uv.x, 1.0) * step(0.0, sample_uv.y) * step(sample_uv.y, 1.0);
	vec3 diff = abs(hist - cur);
	float dmax = max(diff.r, max(diff.g, diff.b));
	float reactive = exp(-dmax * 14.0);
	float hw = history_weight * in_view * reactive * (1.0 - reset_history);
	vec3 col = mix(cur, hist, clamp(hw, 0.0, 0.95));
	COLOR = vec4(max(col, vec3(0.0)), 1.0);
}

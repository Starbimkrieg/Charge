shader_type canvas_item;
// Damaged optics: torn lines, colour split, static and cracks.

uniform sampler2D screen : hint_screen_texture, filter_linear;
uniform float damage : hint_range(0.0, 1.0) = 0.0;

float rand(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

vec2 cell(vec2 p) {
	return vec2(rand(p), rand(p + 17.3));
}

// Distance to the nearest edge between random cells, which looks like broken glass.
float crack(vec2 p) {
	vec2 base = floor(p);
	float near = 9.0;
	float next = 9.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 c = base + vec2(float(x), float(y));
			float d = distance(p, c + cell(c));
			if (d < near) { next = near; near = d; }
			else if (d < next) { next = d; }
		}
	}
	return next - near;
}

void fragment() {
	vec2 uv = SCREEN_UV;
	float beat = floor(TIME * 9.0);
	float torn = step(1.0 - damage * 0.12, rand(vec2(floor(uv.y * 46.0), beat)));
	uv.x += torn * (rand(vec2(beat, 3.0)) - 0.5) * 0.06 * damage;
	float split = 0.0035 * damage * damage;
	vec3 col = vec3(texture(screen, uv + vec2(split, 0.0)).r, texture(screen, uv).g, texture(screen, uv - vec2(split, 0.0)).b);
	col += (rand(uv * 400.0 + TIME) - 0.5) * 0.16 * damage;
	float reach = smoothstep(0.95 - damage * 0.9, 1.05, distance(uv, vec2(0.5)) * 1.5);
	float line = 1.0 - smoothstep(0.0, 0.02, crack(uv * vec2(6.0, 3.6)));
	col = mix(col, vec3(0.75, 0.82, 0.86), line * reach * smoothstep(0.1, 0.5, damage) * 0.5);
	col *= 1.0 - damage * 0.25;
	COLOR = vec4(col, 1.0);
}

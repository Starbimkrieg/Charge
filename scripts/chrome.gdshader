shader_type spatial;
// Chrome that magnetic feet can grip. It always gleams, even in the dark, so nobody has to guess.

uniform vec3 tint : source_color = vec3(0.8, 0.82, 0.85);

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	vec3 to_surface = normalize(world_pos - CAMERA_POSITION_WORLD);
	vec3 mirror = reflect(to_surface, normalize(world_normal));
	// A made-up room for it to reflect: bright bands that slide as the camera moves.
	float slide = mirror.y * 1.6 + mirror.x * 0.7 + mirror.z * 0.9;
	float bands = smoothstep(0.55, 0.95, sin(slide * 5.0)) * 0.5
			+ smoothstep(0.8, 1.0, sin(slide * 13.0 + 1.0)) * 0.35;
	// A glint that sweeps across now and then.
	float sweep = fract((world_pos.x + world_pos.y + world_pos.z) * 0.06 - TIME * 0.22);
	float glint = smoothstep(0.94, 0.98, sweep) * (1.0 - smoothstep(0.98, 1.0, sweep));
	ALBEDO = tint;
	METALLIC = 0.85;
	ROUGHNESS = 0.1;
	EMISSION = tint * vec3(0.75, 0.9, 1.0) * (0.42 + bands * 1.1 + glint * 1.6);
}

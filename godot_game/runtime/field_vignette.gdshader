shader_type canvas_item;
render_mode unshaded;
uniform vec4 tint : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform vec3 shape = vec3(0.55, 0.42, 0.65);

void fragment() {
	float distance_from_center = length(UV * 2.0 - 1.0) / 1.41421356;
	float width = max(0.0001, (1.0 - shape.y) * shape.z);
	float opacity = clamp((distance_from_center - shape.y) / width, 0.0, 1.0) * shape.x;
	COLOR = vec4(tint.rgb, opacity);
}

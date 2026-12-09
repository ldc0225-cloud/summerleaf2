shader_type canvas_item;
render_mode unshaded;
uniform sampler2D track_art : source_color, filter_nearest, repeat_disable;
uniform vec2 track_size;
uniform vec2 raster_size;
uniform vec2 eye;
uniform vec2 camera_forward;
uniform vec2 camera_lateral;
uniform vec4 lens;
uniform vec2 stretch;
uniform vec4 sky_color : source_color;
uniform vec4 outside_color : source_color;

void fragment() {
	vec2 pixel = floor(UV * raster_size);
	if (pixel.y < lens.x) {
		COLOR = sky_color;
	} else {
		float p = lens.z / max(lens.y * 0.05, pixel.y - lens.x + lens.y);
		vec2 world = eye + camera_forward * (p * stretch.x)
			+ camera_lateral * ((pixel.x - lens.w) * max(p * stretch.y, 0.000001));
		vec2 texel = floor(world);
		if (any(lessThan(texel, vec2(0.0))) || any(greaterThanEqual(texel, track_size))) {
			COLOR = outside_color;
		} else {
			vec4 art = texture(track_art, (texel + vec2(0.5)) / track_size);
			COLOR = vec4(mix(outside_color.rgb, art.rgb, art.a), 1.0);
		}
	}
}

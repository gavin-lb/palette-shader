shader_type canvas_item;

uniform bool enabled = true;
uniform sampler3D LookUpTable;

void fragment() {
    if (enabled) {
        int grid_size = textureSize(LookUpTable, 0).x;
        ivec3 coords = ivec3(round(float(grid_size - 1) * COLOR.rgb));
        COLOR.rgb = texelFetch(LookUpTable, coords, 0).rgb;
    }
}

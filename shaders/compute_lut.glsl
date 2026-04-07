#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 8) in;
layout(set = 0, binding = 0, rgba8) uniform writeonly image3D dest_tex;
layout(set = 0, binding = 1) uniform sampler2D palette;

layout(push_constant, std430) uniform Params {
    int size;
    int color_space;
} params;

const mat3 LMS = mat3(
    vec3(0.4122214708, 0.2119034982, 0.0883024619), 
    vec3(0.5363325363, 0.6806995451, 0.2817188376),
    vec3(0.0514459929, 0.1073969566, 0.6299787005)
); 
const mat3 OKLAB = mat3(
    vec3(0.2104542553, 1.9779984951, 0.0259040371), 
    vec3(0.7936177850, -2.4285922050, 0.7827717662),
    vec3(-0.0040720468, 0.4505937099, -0.8086757660)
); 

vec3 srgb_to_linear(vec3 c) {
    return mix(
        c / 12.92,
        pow((c + 0.055) / 1.055, vec3(2.4)),
        step(0.04045, c)
    );
}

vec3 srgb_to_oklab(vec3 c) {   
    return OKLAB * pow(LMS * srgb_to_linear(c), vec3(1./3.));
}

vec3 mapColor(vec3 in_c) {
    vec3 c = params.color_space == 1 ? srgb_to_linear(in_c.rgb) 
        : params.color_space == 2 ? srgb_to_oklab(in_c.rgb) 
        : in_c.rgb; 
        
    float min_d2 = 1e30;
    vec3 best_color = vec3(1.0);
    int palette_size = textureSize(palette, 0).x;

    for (int i = 0; i < palette_size; i++) {
        vec3 p = texelFetch(palette, ivec2(i, 0), 0).rgb;
        vec3 diff = c - (params.color_space == 1 ? srgb_to_linear(p) 
            : params.color_space == 2 ? srgb_to_oklab(p)
            : p
        );
        float d2 = dot(diff, diff);

        if (d2 < min_d2) {
            min_d2 = d2;
            best_color = p;
            // early exit when sufficiently close
            if (d2 < 1e-6) {
                break;
            }
        }
    }
    return best_color;
}

void main() {
    ivec3 coord = ivec3(gl_GlobalInvocationID.xyz);
    imageStore(dest_tex, coord, vec4(mapColor(coord / (params.size - 1.0)), 1.0));
}

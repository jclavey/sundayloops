#include "Layer.h"

// Settings: LoopCore/LayerTypes/Solid.swift
struct SolidParams {
    float4 colors[1];   // Oklab
};

kernel void layer_solid(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant SolidParams &s [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    composite(src, dst, gid, u, oklab_to_srgb(s.colors[0].xyz), 1.0f);
}

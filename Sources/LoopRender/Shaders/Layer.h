// Shared by every layer kernel. Each kernel reads the composite so far and
// writes the composite with its layer applied. Every output is a pure
// function of the settings and the phase.
//
// A layer kernel's signature:
//
//   kernel void layer_<id>(texture2d<float, access::read> src [[texture(0)]],
//                          texture2d<float, access::write> dst [[texture(1)]],
//                          constant LayerUniforms &u [[buffer(0)]],
//                          constant <Id>Params &p [[buffer(1)]],
//                          uint2 gid [[thread_position_in_grid]])
//
// `<Id>Params` is declared in the kernel's own file. Its members are filled
// by name from the layer type's settings (see `ParamLayout` in LoopRender):
// float/int/uint per setting, `float4 colors[n]` + `uint colorsCount` for a
// palette, `float loopCycles` (continuous) or `float wanderRadius` (wander).
#pragma once
#include "Common.h"
#include "ShaderTypes.h"

inline void composite(texture2d<float, access::read> src, texture2d<float, access::write> dst,
                      uint2 gid, constant LayerUniforms &u, float3 color, float alpha) {
    float3 below = u.isBackground ? float3(0.0f) : src.read(gid).rgb;
    float3 c = mix(below, blend(below, color, u.blendMode), saturate(alpha * u.opacity));
    dst.write(float4(c, 1.0f), gid);
}

#define LAYER_GUARD if (gid.x >= uint(u.size.x) || gid.y >= uint(u.size.y)) return

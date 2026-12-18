// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#include <metal_stdlib>
using namespace metal;

struct ImageVertex {
    float2 position;
    float2 texCoord;
};

struct ImageVaryings {
    float4 position [[position]];
    float2 texCoord;
};

vertex ImageVaryings xrCameraImageVertex(uint vertexID [[vertex_id]],
                                         constant ImageVertex *vertices [[buffer(0)]]) {
    ImageVaryings out;
    out.position = float4(vertices[vertexID].position, 0.0, 1.0);
    out.texCoord = vertices[vertexID].texCoord;
    return out;
}

// ARKit delivers full-range BT.601 YCbCr in two planes.
fragment float4 xrCameraImageFragment(ImageVaryings in [[stage_in]],
                                      texture2d<float, access::sample> lumaTexture [[texture(0)]],
                                      texture2d<float, access::sample> chromaTexture [[texture(1)]]) {
    constexpr sampler colorSampler(mip_filter::linear, mag_filter::linear, min_filter::linear);
    const float4x4 ycbcrToRGB = float4x4(float4(+1.0000f, +1.0000f, +1.0000f, +0.0000f),
                                         float4(+0.0000f, -0.3441f, +1.7720f, +0.0000f),
                                         float4(+1.4020f, -0.7141f, +0.0000f, +0.0000f),
                                         float4(-0.7010f, +0.5291f, -0.8860f, +1.0000f));
    float4 ycbcr = float4(lumaTexture.sample(colorSampler, in.texCoord).r,
                          chromaTexture.sample(colorSampler, in.texCoord).rg, 1.0);
    return ycbcrToRGB * ycbcr;
}

struct LineUniforms {
    float4x4 modelViewProjection;
    float4 color;
    float2 viewportSize;
    float halfWidth;
};

struct LineVaryings {
    float4 position [[position]];
    float4 color;
};

// Draws a line strip as screen-space quads, six vertices per segment, so lines keep a fixed width in pixels.
vertex LineVaryings xrLineVertex(uint vertexID [[vertex_id]],
                                 constant packed_float3 *positions [[buffer(0)]],
                                 constant LineUniforms &uniforms [[buffer(1)]]) {
    const float2 corners[6] = { float2(0, -1), float2(1, -1), float2(0, 1), float2(0, 1), float2(1, -1), float2(1, 1) };
    uint segment = vertexID / 6;
    float2 corner = corners[vertexID % 6];
    float4 start = uniforms.modelViewProjection * float4(float3(positions[segment]), 1.0);
    float4 end = uniforms.modelViewProjection * float4(float3(positions[segment + 1]), 1.0);
    LineVaryings out;
    out.color = uniforms.color;
    if (start.w <= 0.0001 || end.w <= 0.0001) {
        out.position = float4(2, 2, 2, 1);
        return out;
    }
    float2 screenStart = start.xy / start.w * uniforms.viewportSize;
    float2 screenEnd = end.xy / end.w * uniforms.viewportSize;
    float2 direction = screenEnd - screenStart;
    direction = length(direction) > 0.0001 ? normalize(direction) : float2(1, 0);
    float2 normal = float2(-direction.y, direction.x);
    float4 point = corner.x == 0 ? start : end;
    float2 offset = normal * corner.y * uniforms.halfWidth * 2.0 / uniforms.viewportSize;
    out.position = float4(point.xy + offset * point.w, point.z, point.w);
    return out;
}

fragment float4 xrLineFragment(LineVaryings in [[stage_in]]) {
    return in.color;
}

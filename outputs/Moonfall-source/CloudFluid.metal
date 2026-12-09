#include <metal_stdlib>
using namespace metal;

struct VelocityStepUniforms {
    float timestep;
    float impulse;
    float simulationTime;
};

constexpr sampler cloudSampler(coord::normalized, address::clamp_to_edge, filter::linear);

float hashValue(float2 point) {
    float3 value = fract(float3(point.xyx) * 0.1031);
    value += dot(value, value.yxz + 33.33);
    return fract((value.x + value.y) * value.z);
}

float valueNoise(float2 point) {
    float2 cell = floor(point);
    float2 local = fract(point);
    local = local * local * (3.0 - 2.0 * local);

    float lower = mix(hashValue(cell), hashValue(cell + float2(1.0, 0.0)), local.x);
    float upper = mix(hashValue(cell + float2(0.0, 1.0)), hashValue(cell + float2(1.0, 1.0)), local.x);
    return mix(lower, upper, local.y);
}

float cloudNoise(float2 point) {
    float value = 0.0;
    float amplitude = 0.55;
    float frequency = 1.0;
    for (int octave = 0; octave < 4; ++octave) {
        value += valueNoise(point * frequency) * amplitude;
        frequency *= 2.03;
        amplitude *= 0.5;
    }
    return value / 1.03125;
}

float cloudLobe(float2 uv, float2 center, float seed) {
    float2 warp = float2(
        cloudNoise(uv * float2(3.4, 2.7) + seed),
        cloudNoise(uv * float2(2.8, 3.6) + seed + 13.2)
    ) - 0.5;
    float2 warpedUV = uv + warp * 0.105;
    float2 centered = (warpedUV - center) * float2(1.2, 1.0);
    float radius = length(centered);
    float angle = atan2(centered.y, centered.x) + exp(-radius * 2.6) * 0.72;
    float2 curled = float2(cos(angle), sin(angle)) * radius;
    float2 detailUV = center + curled / float2(1.2, 1.0);
    float broadShape = cloudNoise(detailUV * float2(4.4, 3.6) + seed + 4.1);
    float billows = cloudNoise(detailUV * float2(8.8, 7.2) + seed + 18.8);
    float wisps = cloudNoise(detailUV * float2(16.0, 13.0) + seed + 36.5);
    float envelope = exp(-dot(centered, centered) * 15.0);
    float mass = smoothstep(0.31, 0.66, mix(broadShape, billows, 0.56));
    float detail = smoothstep(0.37, 0.70, wisps);
    return envelope * (mass * 0.82 + detail * 0.72) * 1.2;
}

float2 ambientCloudVelocity(float2 uv, float time) {
    float2 leftOffset = (uv - float2(0.36, 0.52)) * float2(1.22, 1.0);
    float2 rightOffset = (uv - float2(0.64, 0.48)) * float2(1.22, 1.0);
    float leftRotation = exp(-dot(leftOffset, leftOffset) * 18.0);
    float rightRotation = exp(-dot(rightOffset, rightOffset) * 18.0);
    float2 leftVortex = float2(-leftOffset.y, leftOffset.x) * leftRotation;
    float2 rightVortex = float2(rightOffset.y, -rightOffset.x) * rightRotation;
    float phase = time * 0.11;
    float2 slowCurrent = float2(sin(uv.y * 6.2831853 + phase), cos(uv.x * 6.2831853 - phase)) * 0.08;
    return (leftVortex + rightVortex) * 2.45 + slowCurrent;
}

float3 baseCloudDye(float2 uv) {
    float warmDye = cloudLobe(uv, float2(0.35, 0.52), 4.1);
    float coolDye = cloudLobe(uv, float2(0.65, 0.48), 18.7);
    float violetDye = min(warmDye, coolDye) * 0.62;
    return float3(warmDye, coolDye, violetDye);
}

uint2 boundedCell(int2 cell, uint2 size) {
    return uint2(clamp(cell, int2(0), int2(size) - 1));
}

kernel void initializeCloud(texture2d<half, access::write> density [[texture(0)]],
                            texture2d<half, access::write> velocity [[texture(1)]],
                            uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(density.get_width(), density.get_height());
    if (any(cell >= size)) return;

    float2 uv = (float2(cell) + 0.5) / float2(size);
    float3 cloudDye = baseCloudDye(uv);

    float2 ambientVelocity = ambientCloudVelocity(uv, 0.0);

    density.write(half4(half3(cloudDye), 0.0h), cell);
    velocity.write(half4(half2(ambientVelocity), 0.0h, 0.0h), cell);
}

kernel void clearField(texture2d<half, access::write> field [[texture(0)]],
                       uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(field.get_width(), field.get_height());
    if (any(cell >= size)) return;
    field.write(half4(0.0h), cell);
}

kernel void advectVelocity(texture2d<half, access::write> destination [[texture(0)]],
                           texture2d<half, access::sample> source [[texture(1)]],
                           constant VelocityStepUniforms &uniforms [[buffer(0)]],
                           uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(source.get_width(), source.get_height());
    if (any(cell >= size)) return;

    float2 uv = (float2(cell) + 0.5) / float2(size);
    float2 velocity = float2(source.sample(cloudSampler, uv).xy);
    float2 backtrace = uv - velocity * uniforms.timestep / float2(size);
    float2 transported = float2(source.sample(cloudSampler, backtrace).xy) * 0.997;
    float2 ambient = ambientCloudVelocity(uv, uniforms.simulationTime);
    transported += (ambient - transported) * 0.018;

    float edge = min(min(float(cell.x), float(cell.y)), min(float(size.x - 1 - cell.x), float(size.y - 1 - cell.y)));
    if (edge < 1.0) transported = float2(0.0);
    destination.write(half4(half2(transported), 0.0h, 0.0h), cell);
}

kernel void calculateCurl(texture2d<half, access::write> destination [[texture(0)]],
                          texture2d<half, access::read> velocity [[texture(1)]],
                          uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(velocity.get_width(), velocity.get_height());
    if (any(cell >= size)) return;
    int2 position = int2(cell);
    float left = float(velocity.read(boundedCell(position + int2(-1, 0), size)).y);
    float right = float(velocity.read(boundedCell(position + int2(1, 0), size)).y);
    float bottom = float(velocity.read(boundedCell(position + int2(0, -1), size)).x);
    float top = float(velocity.read(boundedCell(position + int2(0, 1), size)).x);
    destination.write(half4(half((right - left - top + bottom) * 0.5), 0.0h, 0.0h, 0.0h), cell);
}

kernel void confineVorticity(texture2d<half, access::write> destination [[texture(0)]],
                             texture2d<half, access::read> velocity [[texture(1)]],
                             texture2d<half, access::read> curl [[texture(2)]],
                             constant float &timestep [[buffer(0)]],
                             uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(velocity.get_width(), velocity.get_height());
    if (any(cell >= size)) return;
    int2 position = int2(cell);
    float left = abs(float(curl.read(boundedCell(position + int2(-1, 0), size)).x));
    float right = abs(float(curl.read(boundedCell(position + int2(1, 0), size)).x));
    float bottom = abs(float(curl.read(boundedCell(position + int2(0, -1), size)).x));
    float top = abs(float(curl.read(boundedCell(position + int2(0, 1), size)).x));
    float2 force = float2(right - left, top - bottom) * 0.5;
    force /= max(length(force), 0.0001);
    float localCurl = float(curl.read(cell).x);
    force = float2(force.y, -force.x) * localCurl * 0.5;
    float2 current = float2(velocity.read(cell).xy);
    destination.write(half4(half2(current + force * timestep), 0.0h, 0.0h), cell);
}

kernel void calculateDivergence(texture2d<half, access::write> destination [[texture(0)]],
                                texture2d<half, access::read> velocity [[texture(1)]],
                                uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(velocity.get_width(), velocity.get_height());
    if (any(cell >= size)) return;
    int2 position = int2(cell);
    float left = float(velocity.read(boundedCell(position + int2(-1, 0), size)).x);
    float right = float(velocity.read(boundedCell(position + int2(1, 0), size)).x);
    float bottom = float(velocity.read(boundedCell(position + int2(0, -1), size)).y);
    float top = float(velocity.read(boundedCell(position + int2(0, 1), size)).y);
    float divergence = -0.5 * (right - left + top - bottom);
    destination.write(half4(half(divergence), 0.0h, 0.0h, 0.0h), cell);
}

kernel void solvePressure(texture2d<half, access::write> destination [[texture(0)]],
                          texture2d<half, access::read> pressure [[texture(1)]],
                          texture2d<half, access::read> divergence [[texture(2)]],
                          uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(pressure.get_width(), pressure.get_height());
    if (any(cell >= size)) return;
    int2 position = int2(cell);
    float left = float(pressure.read(boundedCell(position + int2(-1, 0), size)).x);
    float right = float(pressure.read(boundedCell(position + int2(1, 0), size)).x);
    float bottom = float(pressure.read(boundedCell(position + int2(0, -1), size)).x);
    float top = float(pressure.read(boundedCell(position + int2(0, 1), size)).x);
    float source = float(divergence.read(cell).x);
    destination.write(half4(half((left + right + bottom + top + source) * 0.25), 0.0h, 0.0h, 0.0h), cell);
}

kernel void projectVelocity(texture2d<half, access::write> destination [[texture(0)]],
                            texture2d<half, access::read> velocity [[texture(1)]],
                            texture2d<half, access::read> pressure [[texture(2)]],
                            constant VelocityStepUniforms &uniforms [[buffer(0)]],
                            uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(velocity.get_width(), velocity.get_height());
    if (any(cell >= size)) return;
    float2 uv = (float2(cell) + 0.5) / float2(size);
    int2 position = int2(cell);
    float left = float(pressure.read(boundedCell(position + int2(-1, 0), size)).x);
    float right = float(pressure.read(boundedCell(position + int2(1, 0), size)).x);
    float bottom = float(pressure.read(boundedCell(position + int2(0, -1), size)).x);
    float top = float(pressure.read(boundedCell(position + int2(0, 1), size)).x);
    float2 current = float2(velocity.read(cell).xy);
    float2 projected = current - 0.5 * float2(right - left, top - bottom);
    float2 centered = (uv - 0.5) * float2(1.24, 1.0);
    float radiusSquared = dot(centered, centered);
    float radius = max(length(centered), 0.0001);
    float strength = min(abs(uniforms.impulse), 3.5);
    float influence = exp(-radiusSquared * 115.0) * strength;
    float2 outward = centered / radius;
    float2 swirl = float2(-outward.y, outward.x) * sign(uniforms.impulse);
    projected += (outward * 25.0 + swirl * 17.0 + float2(0.0, sign(uniforms.impulse) * 20.0)) * influence;
    destination.write(half4(half2(projected), 0.0h, 0.0h), cell);
}

kernel void advectDensity(texture2d<half, access::write> destination [[texture(0)]],
                          texture2d<half, access::sample> density [[texture(1)]],
                          texture2d<half, access::sample> velocity [[texture(2)]],
                          constant float &timestep [[buffer(0)]],
                          uint2 cell [[thread_position_in_grid]]) {
    uint2 size = uint2(density.get_width(), density.get_height());
    if (any(cell >= size)) return;
    float2 uv = (float2(cell) + 0.5) / float2(size);
    float2 flow = float2(velocity.sample(cloudSampler, uv).xy);
    float2 backtrace = uv - flow * timestep / float2(size);
    float3 transported = float3(density.sample(cloudSampler, backtrace).rgb);
    transported *= exp(-0.025 * timestep);
    transported = mix(transported, baseCloudDye(uv), clamp(timestep * 0.15, 0.0, 1.0));
    float edgeDistance = min(min(float(cell.x), float(cell.y)), min(float(size.x - 1 - cell.x), float(size.y - 1 - cell.y)));
    transported *= smoothstep(0.0, 5.0, edgeDistance);
    destination.write(half4(half3(transported), 0.0h), cell);
}

struct CloudVertexOut {
    float4 position [[position]];
    float2 textureCoordinate;
};

vertex CloudVertexOut cloudVertex(uint vertexID [[vertex_id]]) {
    float2 coordinate = float2((vertexID << 1) & 2, vertexID & 2);
    CloudVertexOut output;
    output.position = float4(coordinate * 2.0 - 1.0, 0.0, 1.0);
    output.textureCoordinate = float2(coordinate.x, 1.0 - coordinate.y);
    return output;
}

fragment half4 cloudFragment(CloudVertexOut input [[stage_in]],
                             texture2d<half, access::sample> density [[texture(0)]],
                             constant float &time [[buffer(0)]]) {
    float2 uv = input.textureCoordinate;
    float2 texel = 1.0 / float2(density.get_width(), density.get_height());
    float3 dye = float3(density.sample(cloudSampler, uv).rgb);
    float value = max(dye.r, max(dye.g, dye.b));
    float3 leftDye = float3(density.sample(cloudSampler, uv - float2(texel.x, 0.0)).rgb);
    float3 rightDye = float3(density.sample(cloudSampler, uv + float2(texel.x, 0.0)).rgb);
    float3 bottomDye = float3(density.sample(cloudSampler, uv - float2(0.0, texel.y)).rgb);
    float3 topDye = float3(density.sample(cloudSampler, uv + float2(0.0, texel.y)).rgb);
    float left = max(leftDye.r, max(leftDye.g, leftDye.b));
    float right = max(rightDye.r, max(rightDye.g, rightDye.b));
    float bottom = max(bottomDye.r, max(bottomDye.g, bottomDye.b));
    float top = max(topDye.r, max(topDye.g, topDye.b));
    float3 haloDye = (
        float3(density.sample(cloudSampler, uv + texel * float2(4.0, 0.0)).rgb) +
        float3(density.sample(cloudSampler, uv - texel * float2(4.0, 0.0)).rgb) +
        float3(density.sample(cloudSampler, uv + texel * float2(0.0, 4.0)).rgb) +
        float3(density.sample(cloudSampler, uv - texel * float2(0.0, 4.0)).rgb)
    ) * 0.25;
    float broadNoise = cloudNoise(uv * float2(6.0, 4.8) + float2(time * 0.006, -time * 0.004));
    float fineNoise = cloudNoise(uv * float2(13.0, 10.0) + float2(-time * 0.008, time * 0.005) + 9.0);
    float texturedDensity = value + (broadNoise - 0.5) * 0.045 + (fineNoise - 0.5) * 0.024;
    float body = smoothstep(0.014, 0.30, texturedDensity);
    float3 normal = normalize(float3((left - right) * 5.5, (bottom - top) * 5.5, 0.62));
    float3 lightDirection = normalize(float3(-0.46, 0.58, 0.82));
    float lighting = 0.88 + max(0.0, dot(normal, lightDirection)) * 0.38;
    float3 shadowDye = float3(density.sample(cloudSampler, uv + texel * float2(-2.0, 2.0)).rgb);
    float selfShadow = max(shadowDye.r, max(shadowDye.g, shadowDye.b));
    lighting *= 1.0 - smoothstep(0.16, 0.58, selfShadow) * 0.065;
    float dyeTotal = max(dye.r + dye.g + dye.b, 0.0001);
    float3 rose = float3(0.83, 0.38, 0.98);
    float3 teal = float3(0.32, 0.76, 1.0);
    float3 violet = float3(0.62, 0.58, 1.0);
    float3 pigment = (rose * dye.r + teal * dye.g + violet * dye.b) / dyeTotal;
    float haloTotal = max(haloDye.r + haloDye.g + haloDye.b, 0.0001);
    float3 haloPigment = (rose * haloDye.r + teal * haloDye.g + violet * haloDye.b) / haloTotal;
    float haloValue = max(haloDye.r, max(haloDye.g, haloDye.b));
    float haloOpacity = smoothstep(0.01, 0.12, haloValue) * 0.16;
    float edgeGradient = length(float2(right - left, top - bottom));
    float edge = smoothstep(0.012, 0.10, edgeGradient);
    float3 pearl = float3(0.78, 0.88, 1.0);
    float3 color = mix(haloPigment, pigment, smoothstep(0.012, 0.15, value));
    color = mix(color, pearl, edge * 0.72) * lighting;
    float alphaValue = body * (0.14 + smoothstep(0.12, 0.42, texturedDensity) * 0.11);
    alphaValue += edge * body * 0.14 + haloOpacity * (1.0 - body);
    // Leave a translucent pocket around the reading plane, while dye curls around it.
    float2 readingOffset = (uv - 0.5) * float2(1.5, 1.0);
    float readingClearance = 1.0 - exp(-dot(readingOffset, readingOffset) * 58.0) * 0.26;
    half alpha = half(min(0.34, alphaValue) * readingClearance);
    half3 renderedColor = half3(color);
    return half4(renderedColor * alpha, alpha);
}

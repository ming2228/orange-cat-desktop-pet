#include <metal_stdlib>
using namespace metal;

struct Vertex {
    packed_float3 position;
    packed_float3 normal;
    packed_float3 color;
    packed_float2 uv;
    uint part;
    uint material;
};

struct Frame {
    float4x4 camera;
    float4x4 rightArm;
    float4x4 leftArm;
    float4 tailBend;
    float mouthOpening;
    float sleepProgress;
    uint closedEyes;
};

struct FragmentInput {
    float4 position [[position]];
    float3 normal;
    float3 color;
    float2 uv;
    uint material [[flat]];
};

static void sampleArm(float4x4 curve, float t, float angle, thread float3& point, thread float3& normal) {
    float s = 1 - t;
    float3 a = curve[0].xyz, b = curve[1].xyz, c = curve[2].xyz, d = curve[3].xyz;
    float3 center = a * s*s*s + b * 3*s*s*t + c * 3*s*t*t + d * t*t*t;
    float3 tangent = (b - a) * s*s + (c - b) * 2*s*t + (d - c) * t*t;
    tangent = length_squared(tangent) < 1e-8 ? float3(0, 0, 1) : normalize(tangent);
    float3 width = cross(float3(0, 1, 0), tangent);
    width = length_squared(width) < 1e-8 ? float3(1, 0, 0) : normalize(width);
    float3 depth = cross(tangent, width);
    float radius = 0.184 - 0.052 * smoothstep(0.0, 1.0, t);
    float wrist = 1.0 - 0.17 * smoothstep(0.77, 1.0, t);
    point = center + width * (cos(angle) * radius) + depth * (sin(angle) * radius * wrist);
    normal = normalize(width * cos(angle) + depth * (sin(angle) / wrist));
}

vertex FragmentInput petVertex(
    uint index [[vertex_id]],
    const device Vertex* vertices [[buffer(0)]],
    constant Frame& frame [[buffer(1)]],
    constant float4x4* transforms [[buffer(2)]],
    const device packed_float3* tailNormals [[buffer(3)]]
) {
    Vertex input = vertices[index];
    float3 point(input.position);
    float3 normal(input.normal);
    float2 uv(input.uv);
    uint style = input.material & 255;
    const bool speaking = frame.mouthOpening > 0.04;
    if ((style == 8 && !speaking) || (style == 9 && speaking) || (style == 10 && frame.closedEyes == 0)) {
        return { float4(2, 2, 2, 1), normal, float3(input.color), uv, input.material };
    }
    if (style == 8) {
        point.x *= mix(0.72, 1.0, frame.mouthOpening);
        point.y *= mix(0.20, 1.0, frame.mouthOpening);
    }
    if (style == 3 || style == 4) {
        sampleArm(style == 3 ? frame.rightArm : frame.leftArm, uv.x, uv.y, point, normal);
    } else if (style == 5) {
        float flex = max(0.0, (uv.x - 0.18) / 0.82);
        float swing = frame.tailBend.x, curl = frame.tailBend.y;
        point += (float3(-0.33, 0.17, 0.20) * swing + float3(0.08, -0.32, 0.14) * curl) * flex * flex;
        uint tailIndex = index - uint(frame.tailBend.z);
        normal += swing * float3(tailNormals[tailIndex]) + curl * float3(tailNormals[tailIndex + uint(frame.tailBend.w)]);
    }
    uint skinTile = input.material >> 24;
    if (skinTile != 0 && style >= 3 && style <= 5) {
        uint tile = skinTile - 1;
        // Fur tiles reserve a four-texel gutter. These UVs follow the same mesh deformation as the vertex.
        uv = (float2(tile % 4, tile / 4) + (4 + float2(uv.x, 0.5) * 120) / 128) / 4;
    }
    float4x4 model = transforms[input.part];
    float3 x = model[0].xyz, y = model[1].xyz, z = model[2].xyz;
    float3 cofactor = cross(y, z);
    float orientation = dot(x, cofactor) < 0 ? -1.0 : 1.0;
    normal = orientation * (cofactor * normal.x + cross(z, x) * normal.y + cross(x, y) * normal.z);
    return { frame.camera * model * float4(point, 1), normalize(normal), float3(input.color), uv, input.material };
}

// Apply linear-sRGB lighting and the ACES display transform.
float3 toLinear(float3 rgb) {
    return select(pow((rgb + 0.055) / 1.055, float3(2.4)), rgb / 12.92, rgb <= 0.04045);
}

float3 toSRGB(float3 linear) {
    linear = max(linear, 0.0);
    return select(1.055 * pow(linear, float3(1.0 / 2.4)) - 0.055, linear * 12.92, linear <= 0.0031308);
}

float3 toneMap(float3 color) {
    const float3x3 toACES = float3x3(
        float3(0.59719, 0.07600, 0.02840),
        float3(0.35458, 0.90834, 0.13383),
        float3(0.04823, 0.01566, 0.83777)
    );
    const float3x3 fromACES = float3x3(
        float3(1.60475, -0.10208, -0.00327),
        float3(-0.53108, 1.10813, -0.07276),
        float3(-0.07367, -0.00605, 1.07602)
    );
    float3 v = toACES * (color * (1.10 / 0.6));
    float3 fit = (v * (v + 0.0245786) - 0.000090537) / (v * (0.983729 * v + 0.4329510) + 0.238081);
    return saturate(fromACES * fit);
}

float directSpecular(float3 n, float3 v, float3 l, float nl, float roughness, texture2d<float> dfg) {
    const float reciprocalPi = 0.318309886;
    const float epsilon = 1e-6;
    float3 h = normalize(v + l);
    float nv = saturate(dot(n, v)), nh = saturate(dot(n, h)), vh = saturate(dot(v, h));
    float a2 = powr(roughness, 4.0);
    float visibility = 0.5 / max(nl * sqrt(a2 + (1 - a2) * nv * nv) +
                                 nv * sqrt(a2 + (1 - a2) * nl * nl), epsilon);
    float denom = nh * nh * (a2 - 1) + 1;
    float distribution = reciprocalPi * a2 / (denom * denom);
    float fresnel = mix(0.04, 1.0, exp2((-5.55473 * vh - 6.98316) * vh));
    constexpr sampler linearFilter(filter::linear);
    float2 viewEnergy = dfg.sample(linearFilter, float2(roughness, nv)).rg;
    float2 lightEnergy = dfg.sample(linearFilter, float2(roughness, nl)).rg;
    float missing = (1 - viewEnergy.x - viewEnergy.y) * (1 - lightEnergy.x - lightEnergy.y);
    float average = 0.04 + 0.96 / 21;
    float multiscatter = (0.04 * viewEnergy.x + viewEnergy.y) * (0.04 * lightEnergy.x + lightEnergy.y)
                        * average * missing / (1 - missing * average + epsilon);
    return fresnel * visibility * distribution + multiscatter;
}

fragment float4 petFragment(
    FragmentInput input [[stage_in]],
    texture2d<float> legends [[texture(0)]],
    texture2d<float> wood [[texture(1)]],
    texture2d<float> dfg [[texture(2)]],
    texture2d<float> skin [[texture(3)]],
    constant uint& skinEnabled [[buffer(0)]]
) {
    constexpr sampler surfaceFilter(filter::linear, mip_filter::linear, max_anisotropy(4));
    uint style = input.material & 255;
    if (style == 1) {
        float alpha = legends.sample(surfaceFilter, input.uv).r;
        return float4(toSRGB(input.color) * alpha, alpha);
    }
    if (style == 7) {
        float radius = length(input.uv - 0.5) * (128.0 / 62);
        float alpha = radius < 0.45 ? mix(0.29, 0.15, radius / 0.45) : 0.15 * (1 - saturate((radius - 0.45) / 0.55));
        return float4(toSRGB(toneMap(toLinear(float3(52, 32, 46) / 255))) * alpha, alpha);
    }
    if (style == 6) return float4(toSRGB(toneMap(input.color)), 1);
    float3 base = style == 2 ? input.color * wood.sample(surfaceFilter, input.uv).rgb : input.color;
    if (skinEnabled && (input.material >> 24) != 0) {
        base = skin.sample(surfaceFilter, input.uv).rgb;
    }
    float3 n = normalize(input.normal);
    const float3 v = normalize(float3(2.50 - (-0.04), 4.90 - 1.48, 9.40 - 0.34));
    const float3 right = normalize(cross(float3(0, 1, 0), v));
    const float3 up = cross(v, right);
    float3 viewNormal = float3(dot(n, right), dot(n, up), dot(n, v));
    float3 gradient = max(abs(dfdx(viewNormal)), abs(dfdy(viewNormal)));
    float roughness = min(1.0, max(0.0525, float((input.material >> 8) & 65535) / 10000)
                         + max(gradient.x, max(gradient.y, gradient.z)));
    float3 ground = toLinear(float3(140, 120, 155) / 255);
    float3 sky = toLinear(float3(255, 242, 228) / 255);
    float3 diffuse = base * 0.318309886;
    float3 reflected = mix(ground, sky, n.y * 0.5 + 0.5) * 2.05 * diffuse;
    const float3 key = normalize(float3(-3.5, 6, 4.5));
    const float3 rim = normalize(float3(3.5, 3, -4));
    float keyDot = saturate(dot(n, key)), rimDot = saturate(dot(n, rim));
    reflected += keyDot * toLinear(float3(255, 227, 194) / 255)
               * 2.60 * (diffuse + directSpecular(n, v, key, keyDot, roughness, dfg));
    reflected += rimDot * toLinear(float3(228, 222, 255) / 255)
               * 1.55 * (diffuse + directSpecular(n, v, rim, rimDot, roughness, dfg));
    return float4(toSRGB(toneMap(reflected)), 1);
}

struct ModelVertex {
    packed_float3 position;
    packed_float3 normal;
    packed_float4 color;
    packed_float4 joints;
    packed_float4 weights;
    packed_float2 baseUV;
    packed_float2 normalUV;
    packed_float2 materialUV;
    packed_float2 emissiveUV;
    packed_float2 occlusionUV;
};

struct ModelVarying {
    float4 position [[position]];
    float3 normal;
    float4 color;
    float3 world;
    float2 baseUV;
    float2 normalUV;
    float2 materialUV;
    float2 emissiveUV;
    float2 occlusionUV;
    uint mirrored [[flat]];
};

vertex ModelVarying externalModelVertex(
    uint index [[vertex_id]],
    const device ModelVertex* vertices [[buffer(0)]],
    constant Frame& frame [[buffer(1)]],
    const device float4x4* matrices [[buffer(2)]],
    constant uint& start [[buffer(3)]],
    const device packed_float3* deltas [[buffer(4)]],
    constant uint3& morph [[buffer(5)]],
    constant uint& curveArm [[buffer(6)]]
) {
    ModelVertex input = vertices[index];
    if (curveArm != 0) {
        float3 point, normal;
        float2 uv(input.baseUV);
        sampleArm(curveArm == 1 ? frame.rightArm : frame.leftArm, uv.x, uv.y * 6.283185307f, point, normal);
        return { frame.camera * float4(point, 1), normal, float4(input.color), point, uv,
                 float2(input.normalUV), float2(input.materialUV), float2(input.emissiveUV),
                 float2(input.occlusionUV), 0 };
    }
    uint4 joints = uint4(float4(input.joints)) + start;
    float4 weights(input.weights);
    float4x4 model = matrices[joints.x] * weights.x + matrices[joints.y] * weights.y
                   + matrices[joints.z] * weights.z + matrices[joints.w] * weights.w;
    float3 x = model[0].xyz, y = model[1].xyz, z = model[2].xyz;
    float3 n(input.normal), point(input.position);
    const device float* weightsData = reinterpret_cast<const device float*>(matrices) + morph.z;
    for (uint target = 0; target < morph.x; ++target) {
        uint offset = (target * morph.y + index) * 2;
        float weight = weightsData[target];
        point += float3(deltas[offset]) * weight;
        n += float3(deltas[offset + 1]) * weight;
    }
    float3 cofactor = cross(y, z);
    float sign = dot(x, cofactor) < 0 ? -1.0 : 1.0;
    float3 normal = sign * (cofactor * n.x + cross(z, x) * n.y + cross(x, y) * n.z);
    float4 world = model * float4(point, 1);
    return { frame.camera * world, normal, float4(input.color), world.xyz, float2(input.baseUV),
             float2(input.normalUV), float2(input.materialUV), float2(input.emissiveUV), float2(input.occlusionUV),
             uint(sign < 0.0) };
}

struct ModelSurface {
    float3 emissive;
    float roughness;
    float metalness;
    float alphaTest;
    uint textures;
    uint flags;
    float2 normalScale;
    float occlusion;
};

fragment float4 externalModelFragment(
    ModelVarying input [[stage_in]],
    bool front [[front_facing]],
    constant ModelSurface& surface [[buffer(0)]],
    array<texture2d<float>, 5> images [[texture(4)]],
    texture2d<float> dfg [[texture(2)]],
    array<sampler, 5> imageSamplers [[sampler(0)]]
) {
    if (surface.flags & 4) {
        front = front != (input.mirrored != 0);
        if (!front && !(surface.flags & 8)) discard_fragment();
    }
    float4 base = input.color;
    if (surface.textures & 1) base *= images[0].sample(imageSamplers[0], input.baseUV);
    if (base.a < surface.alphaTest) discard_fragment();
    float alpha = (surface.flags & 2) ? saturate(base.a) : 1.0;
    float3 color = base.rgb;
    if (!(surface.flags & 1)) {
        float3 n = normalize(input.normal) * (front ? 1.0 : -1.0);
        if (surface.textures & 2) {
            float3 dx = dfdx(input.world), dy = dfdy(input.world);
            float2 uvX = dfdx(input.normalUV), uvY = dfdy(input.normalUV);
            float3 t = dx * uvY.y - dy * uvX.y;
            float3 b = dy * uvX.x - dx * uvY.x;
            float handedness = uvX.x * uvY.y - uvX.y * uvY.x < 0 ? -1.0 : 1.0;
            t -= n * dot(n, t);
            b -= n * dot(n, b);
            if (min(length_squared(t), length_squared(b)) > 1e-12) {
                float3 map = images[1].sample(imageSamplers[1], input.normalUV).rgb * 2 - 1;
                n = normalize(n * map.z + handedness * (normalize(t) * map.x * surface.normalScale.x
                                                           + normalize(b) * map.y * surface.normalScale.y));
            }
        }
        const float3 v = normalize(float3(2.54, 3.42, 9.06));
        const float3 key = normalize(float3(-3.5, 6, 4.5));
        const float3 rim = normalize(float3(3.5, 3, -4));
        float3 ground = toLinear(float3(140, 120, 155) / 255);
        float3 sky = toLinear(float3(255, 242, 228) / 255);
        float2 material = (surface.textures & 4) ? images[2].sample(imageSamplers[2], input.materialUV).gb : float2(1);
        float metallic = surface.metalness * material.y;
        float3 diffuse = color * 0.318309886 * (1 - metallic);
        float3 specular = mix(float3(1), color / 0.04, metallic);
        float keyDot = saturate(dot(n, key)), rimDot = saturate(dot(n, rim));
        float rough = max(0.0525, surface.roughness * material.x);
        color = mix(ground, sky, n.y * 0.5 + 0.5) * 2.05 * diffuse;
        if (surface.textures & 16) {
            color *= mix(1.0, images[4].sample(imageSamplers[4], input.occlusionUV).r, surface.occlusion);
        }
        color += keyDot * toLinear(float3(255, 227, 194) / 255) * 2.60
                 * (diffuse + specular * directSpecular(n, v, key, keyDot, rough, dfg));
        color += rimDot * toLinear(float3(228, 222, 255) / 255) * 1.55
                 * (diffuse + specular * directSpecular(n, v, rim, rimDot, rough, dfg));
        float3 emission = surface.emissive
            * ((surface.textures & 8) ? images[3].sample(imageSamplers[3], input.emissiveUV).rgb : float3(1));
        if (surface.flags & 16) {
            const float3 luminance = float3(0.2126, 0.7152, 0.0722);
            float illumination = dot(color, luminance) / max(dot(base.rgb, luminance), 1e-4);
            float peak = max(base.r, max(base.g, base.b));
            // Apply a single lighting factor to the base color to keep its RGB proportions.
            float gain = min(1.25 * illumination / (0.25 + illumination), 1.0 / max(peak, 1e-4));
            return float4(toSRGB(saturate(base.rgb * gain + emission)) * alpha, alpha);
        }
        color += emission;
    }
    return float4(toSRGB(toneMap(color)) * alpha, alpha);
}

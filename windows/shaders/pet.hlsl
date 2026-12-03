cbuffer FrameBuffer : register(b0) {
    column_major float4x4 camera, rightArm, leftArm;
    float4 tailBend;
    float mouthOpening, sleepProgress;
    uint closedEyes, skinEnabled;
};
cbuffer TransformBuffer : register(b1) {
    column_major float4x4 transforms[256];
};
StructuredBuffer<float3> tailNormals : register(t4);
struct Vertex {
    float3 position : POSITION;
    float3 normal : NORMAL;
    float3 color : COLOR;
    float2 uv : TEXCOORD0;
    uint part : BLENDINDICES0;
    uint material : BLENDINDICES1;
};
struct Varying {
    float4 position : SV_POSITION;
    float3 normal : NORMAL;
    float3 color : COLOR;
    float2 uv : TEXCOORD0;
    nointerpolation uint material : TEXCOORD1;
};
void sampleArm(float4x4 curve, float t, float angle, out float3 position, out float3 normal) {
    float s = 1 - t;
    float3 a = float3(curve[0][0], curve[1][0], curve[2][0]),
           b = float3(curve[0][1], curve[1][1], curve[2][1]),
           c = float3(curve[0][2], curve[1][2], curve[2][2]),
           d = float3(curve[0][3], curve[1][3], curve[2][3]);
    float3 center = a * s * s * s + b * 3 * s * s * t + c * 3 * s * t * t + d * t * t * t;
    float3 tangent = (b - a) * s * s + (c - b) * 2 * s * t + (d - c) * t * t;
    tangent = dot(tangent, tangent) < 1e-8 ? float3(0, 0, 1) : normalize(tangent);
    float3 width = cross(float3(0, 1, 0), tangent);
    width = dot(width, width) < 1e-8 ? float3(1, 0, 0) : normalize(width);
    float3 depth = cross(tangent, width);
    float radius = .184 - .052 * smoothstep(0, 1, t), wrist = 1 - .17 * smoothstep(.77, 1, t);
    position = center + width * (cos(angle) * radius) + depth * (sin(angle) * radius * wrist);
    normal = normalize(width * cos(angle) + depth * (sin(angle) / wrist));
}
Varying petVertex(Vertex input, uint index : SV_VertexID) {
    Varying o;
    float3 positionLocal = input.position, normal = input.normal;
    float2 uv = input.uv;
    uint style = input.material & 255;
    bool speaking = mouthOpening > .04;
    if ((style == 8 && !speaking) || (style == 9 && speaking) || (style == 10 && closedEyes == 0)) {
        o.position = float4(2, 2, 2, 1);
        o.normal = normal;
        o.color = input.color;
        o.uv = uv;
        o.material = input.material;
        return o;
    }
    if (style == 8) {
        positionLocal.x *= lerp(.72, 1, mouthOpening);
        positionLocal.y *= lerp(.20, 1, mouthOpening);
    }
    if (style == 3 || style == 4)
        sampleArm(style == 3 ? rightArm : leftArm, uv.x, uv.y, positionLocal, normal);
    else if (style == 5) {
        float flex = max(0, (uv.x - .18) / .82), swing = tailBend.x, curl = tailBend.y;
        positionLocal += (float3(-.33, .17, .20) * swing + float3(.08, -.32, .14) * curl) * flex * flex;
        uint ti = index - (uint)tailBend.z;
        normal += swing * tailNormals[ti] + curl * tailNormals[ti + (uint)tailBend.w];
    }
    uint tile = input.material >> 24;
    if (tile != 0 && style >= 3 && style <= 5) {
        tile--;
        uv = (float2(tile % 4, tile / 4) + (4 + float2(uv.x, .5) * 120) / 128) / 4;
    }
    float4x4 model = transforms[input.part];
    float3 x = float3(model[0][0], model[1][0], model[2][0]),
           y = float3(model[0][1], model[1][1], model[2][1]),
           z = float3(model[0][2], model[1][2], model[2][2]);
    float3 cofactor = cross(y, z);
    float orientation = dot(x, cofactor) < 0 ? -1 : 1;
    normal = orientation * (cofactor * normal.x + cross(z, x) * normal.y + cross(x, y) * normal.z);
    o.position = mul(camera, mul(model, float4(positionLocal, 1)));
    o.normal = normalize(normal);
    o.color = input.color;
    o.uv = uv;
    o.material = input.material;
    return o;
}
Texture2D legends : register(t0), wood : register(t1), dfg : register(t2), skin : register(t3);
SamplerState surfaceFilter : register(s0);
float3 toLinear(float3 rgb) {
    return float3(rgb.x <= .04045 ? rgb.x / 12.92 : pow((rgb.x + .055) / 1.055, 2.4),
                  rgb.y <= .04045 ? rgb.y / 12.92 : pow((rgb.y + .055) / 1.055, 2.4),
                  rgb.z <= .04045 ? rgb.z / 12.92 : pow((rgb.z + .055) / 1.055, 2.4));
}
float3 toSRGB(float3 rgb) {
    rgb = max(rgb, 0);
    return float3(rgb.x <= .0031308 ? rgb.x * 12.92 : 1.055 * pow(rgb.x, 1 / 2.4) - .055,
                  rgb.y <= .0031308 ? rgb.y * 12.92 : 1.055 * pow(rgb.y, 1 / 2.4) - .055,
                  rgb.z <= .0031308 ? rgb.z * 12.92 : 1.055 * pow(rgb.z, 1 / 2.4) - .055);
}
float3 toneMap(float3 color) {
    float3x3 toACES = float3x3(.59719, .35458, .04823, .07600, .90834, .01566, .02840, .13383, .83777);
    float3x3 fromACES =
        float3x3(1.60475, -.53108, -.07367, -.10208, 1.10813, -.00605, -.00327, -.07276, 1.07602);
    float3 v = mul(toACES, color * (1.10 / .6));
    return saturate(
        mul(fromACES, (v * (v + .0245786) - .000090537) / (v * (.983729 * v + .4329510) + .238081)));
}
float directSpecular(float3 n, float3 v, float3 l, float nl, float roughness) {
    float3 h = normalize(v + l);
    float nv = saturate(dot(n, v)), nh = saturate(dot(n, h)), vh = saturate(dot(v, h)),
          a2 = pow(roughness, 4);
    float visibility =
              .5 / max(nl * sqrt(a2 + (1 - a2) * nv * nv) + nv * sqrt(a2 + (1 - a2) * nl * nl), 1e-6),
          denom = nh * nh * (a2 - 1) + 1;
    float distribution = .318309886 * a2 / (denom * denom),
          fresnel = lerp(.04, 1, exp2((-5.55473 * vh - 6.98316) * vh));
    float2 viewEnergy = dfg.SampleLevel(surfaceFilter, float2(roughness, nv), 0).rg,
           lightEnergy = dfg.SampleLevel(surfaceFilter, float2(roughness, nl), 0).rg;
    float missing = (1 - viewEnergy.x - viewEnergy.y) * (1 - lightEnergy.x - lightEnergy.y),
          average = .04 + .96 / 21;
    return fresnel * visibility * distribution + (.04 * viewEnergy.x + viewEnergy.y) *
                                                     (.04 * lightEnergy.x + lightEnergy.y) * average *
                                                     missing / (1 - missing * average + 1e-6);
}
float4 petFragment(Varying input) : SV_TARGET {
    uint style = input.material & 255;
    if (style == 1) {
        float alpha = legends.Sample(surfaceFilter, input.uv).r;
        return float4(toSRGB(input.color) * alpha, alpha);
    }
    if (style == 7) {
        float radius = length(input.uv - .5) * (128.0 / 62),
              alpha =
                  radius < .45 ? lerp(.29, .15, radius / .45) : .15 * (1 - saturate((radius - .45) / .55));
        return float4(toSRGB(toneMap(toLinear(float3(52, 32, 46) / 255))) * alpha, alpha);
    }
    if (style == 6)
        return float4(toSRGB(toneMap(input.color)), 1);
    float3 base = style == 2 ? input.color * wood.Sample(surfaceFilter, input.uv).rgb : input.color;
    if (skinEnabled && (input.material >> 24) != 0)
        base = skin.Sample(surfaceFilter, input.uv).rgb;
    float3 n = normalize(input.normal), v = normalize(float3(2.54, 3.42, 9.06)),
           right = normalize(cross(float3(0, 1, 0), v)), up = cross(v, right);
    float3 viewNormal = float3(dot(n, right), dot(n, up), dot(n, v)),
           gradient = max(abs(ddx(viewNormal)), abs(ddy(viewNormal)));
    float roughness = min(1, max(.0525, float((input.material >> 8) & 65535) / 10000) +
                                 max(gradient.x, max(gradient.y, gradient.z)));
    float3 ground = toLinear(float3(140, 120, 155) / 255), sky = toLinear(float3(255, 242, 228) / 255),
           diffuse = base * .318309886;
    float3 reflected = lerp(ground, sky, n.y * .5 + .5) * 2.05 * diffuse,
           key = normalize(float3(-3.5, 6, 4.5)), rim = normalize(float3(3.5, 3, -4));
    float kd = saturate(dot(n, key)), rd = saturate(dot(n, rim));
    reflected += kd * toLinear(float3(255, 227, 194) / 255) * 2.60 *
                 (diffuse + directSpecular(n, v, key, kd, roughness));
    reflected += rd * toLinear(float3(228, 222, 255) / 255) * 1.55 *
                 (diffuse + directSpecular(n, v, rim, rd, roughness));
    return float4(toSRGB(toneMap(reflected)), 1);
}
StructuredBuffer<float4x4> palette : register(t5);
StructuredBuffer<float> morphWeights : register(t6);
StructuredBuffer<float3> morphDeltas : register(t7);
cbuffer ModelLayout : register(b2) {
    uint matrixOffset, morphCount, morphVertexCount, morphOffset;
    uint curveArm;
};
cbuffer ModelSurface : register(b3) {
    float3 emissive;
    float surfaceRoughness;
    float metalness, alphaTest;
    uint textureFlags, surfaceFlags;
    float2 normalScale;
    float occlusion, surfacePadding;
};
Texture2D modelBase : register(t8),
                      modelNormal : register(t9),
                                    modelMaterial : register(t10),
                                                    modelEmissive : register(t11),
                                                                    modelOcclusion : register(t12);
SamplerState baseSampler : register(s1),
                           normalSampler : register(s2),
                                           materialSampler : register(s3),
                                                             emissiveSampler : register(s4),
                                                                               occlusionSampler
    : register(s5);
struct ModelVertex {
    float3 position : POSITION;
    float3 normal : NORMAL;
    float4 color : COLOR;
    float4 joints : BLENDINDICES;
    float4 weights : BLENDWEIGHT;
    float2 uv0 : TEXCOORD0;
    float2 uv1 : TEXCOORD1;
    float2 uv2 : TEXCOORD2;
    float2 uv3 : TEXCOORD3;
    float2 uv4 : TEXCOORD4;
};
struct ModelVarying {
    float4 position : SV_POSITION;
    float3 normal : NORMAL;
    float4 color : COLOR;
    float3 world : POSITION;
    float2 uv0 : TEXCOORD0;
    float2 uv1 : TEXCOORD1;
    float2 uv2 : TEXCOORD2;
    float2 uv3 : TEXCOORD3;
    float2 uv4 : TEXCOORD4;
    nointerpolation uint mirrored : TEXCOORD5;
};
ModelVarying modelVertex(ModelVertex input, uint index : SV_VertexID) {
    ModelVarying o;
    if (curveArm) {
        sampleArm(curveArm == 1 ? rightArm : leftArm, input.uv0.x, input.uv0.y * 6.283185307,
                  o.world, o.normal);
        o.mirrored = 0;
    } else {
        uint4 j = (uint4)input.joints + matrixOffset;
        float4x4 model = palette[j.x] * input.weights.x + palette[j.y] * input.weights.y +
                         palette[j.z] * input.weights.z + palette[j.w] * input.weights.w;
        float3 p = input.position, n = input.normal;
        for (uint t = 0; t < morphCount; t++) {
            uint offset = (t * morphVertexCount + index) * 2;
            float weight = morphWeights[morphOffset + t];
            p += morphDeltas[offset] * weight;
            n += morphDeltas[offset + 1] * weight;
        }
        float3 x = float3(model[0][0], model[1][0], model[2][0]),
               y = float3(model[0][1], model[1][1], model[2][1]),
               z = float3(model[0][2], model[1][2], model[2][2]);
        float3 cofactor = cross(y, z);
        float sign = dot(x, cofactor) < 0 ? -1 : 1;
        o.normal = sign * (cofactor * n.x + cross(z, x) * n.y + cross(x, y) * n.z);
        o.world = mul(model, float4(p, 1)).xyz;
        o.mirrored = sign < 0;
    }
    o.position = mul(camera, float4(o.world, 1));
    o.color = input.color;
    o.uv0 = input.uv0;
    o.uv1 = input.uv1;
    o.uv2 = input.uv2;
    o.uv3 = input.uv3;
    o.uv4 = input.uv4;
    return o;
}
float4 modelFragment(ModelVarying input, bool front : SV_IsFrontFace) : SV_TARGET {
    front = front != (input.mirrored != 0);
    if (!front && !(surfaceFlags & 8))
        discard;
    float4 base = input.color;
    if (textureFlags & 1)
        base *= modelBase.Sample(baseSampler, input.uv0);
    if (base.a < alphaTest)
        discard;
    float alpha = (surfaceFlags & 2) ? saturate(base.a) : 1;
    float3 color = base.rgb;
    if (!(surfaceFlags & 1)) {
        float3 n = normalize(input.normal) * (front ? 1 : -1);
        if (textureFlags & 2) {
            float3 dx = ddx(input.world), dy = ddy(input.world);
            float2 ux = ddx(input.uv1), uy = ddy(input.uv1);
            float3 t = dx * uy.y - dy * ux.y, b = dy * ux.x - dx * uy.x;
            float hand = ux.x * uy.y - ux.y * uy.x < 0 ? -1 : 1;
            t -= n * dot(n, t);
            b -= n * dot(n, b);
            if (min(dot(t, t), dot(b, b)) > 1e-12) {
                float3 map = modelNormal.Sample(normalSampler, input.uv1).rgb * 2 - 1;
                n = normalize(n * map.z + hand * (normalize(t) * map.x * normalScale.x +
                                                  normalize(b) * map.y * normalScale.y));
            }
        }
        float3 v = normalize(float3(2.54, 3.42, 9.06)), key = normalize(float3(-3.5, 6, 4.5)),
               rim = normalize(float3(3.5, 3, -4));
        float3 ground = toLinear(float3(140, 120, 155) / 255), sky = toLinear(float3(255, 242, 228) / 255);
        float2 material =
            (textureFlags & 4) ? modelMaterial.Sample(materialSampler, input.uv2).gb : float2(1, 1);
        float metal = metalness * material.y;
        float3 diffuse = color * .318309886 * (1 - metal),
               specular = lerp(float3(1, 1, 1), color / .04, metal);
        float kd = saturate(dot(n, key)), rd = saturate(dot(n, rim)),
              rough = max(.0525, surfaceRoughness * material.x);
        color = lerp(ground, sky, n.y * .5 + .5) * 2.05 * diffuse;
        if (textureFlags & 16)
            color *= lerp(1, modelOcclusion.Sample(occlusionSampler, input.uv4).r, occlusion);
        color += kd * toLinear(float3(255, 227, 194) / 255) * 2.60 *
                 (diffuse + specular * directSpecular(n, v, key, kd, rough));
        color += rd * toLinear(float3(228, 222, 255) / 255) * 1.55 *
                 (diffuse + specular * directSpecular(n, v, rim, rd, rough));
        float3 emission = emissive * ((textureFlags & 8) ? modelEmissive.Sample(emissiveSampler, input.uv3).rgb
                                                         : float3(1, 1, 1));
        if (surfaceFlags & 16) {
            const float3 luminance = float3(.2126, .7152, .0722);
            float illumination = dot(color, luminance) / max(dot(base.rgb, luminance), 1e-4);
            float peak = max(base.r, max(base.g, base.b));
            float gain = min(1.25 * illumination / (.25 + illumination), 1.0 / max(peak, 1e-4));
            return float4(toSRGB(saturate(base.rgb * gain + emission)) * alpha, alpha);
        }
        color += emission;
    }
    return float4(toSRGB(toneMap(color)) * alpha, alpha);
}

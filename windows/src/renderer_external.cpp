#include "renderer.hpp"
#include <d3dcompiler.h>
namespace cat {
void Renderer::clearModel() {
    external.reset();
    externalGPU.clear();
    modelImagesLinear.clear();
    modelImagesSRGB.clear();
    modelSamplers.clear();
    modelPalette.Reset();
    modelWeights.Reset();
    paletteView.Reset();
    weightsView.Reset();
}
void Renderer::updateModel(const Pose &pose, float dt, float sleep, bool music) {
    if (!external)
        return;
    if (external->armCurves()) {
        const std::array paws{pose.body[scene.slot("paw0")], pose.body[scene.slot("paw1")]};
        external->update(pose.rightTarget, pose.leftTarget, dt, sleep, music, &paws);
    } else {
        external->update(pose.rightTarget, pose.leftTarget, dt, sleep, music);
    }
}
void Renderer::selectModel(const fs::path &folder) {
    auto next = std::make_unique<ExternalPet>(folder);
    if (!modelVS || !modelPS || !modelLayout || !modelLayoutBuffer || !surfaceBuffer || !modelRaster) {
        auto path = assets.parent_path() / "pet.hlsl";
        Com<ID3DBlob> vsCode, psCode, error;
        HRESULT hr = D3DCompileFromFile(
            path.c_str(), nullptr, D3D_COMPILE_STANDARD_FILE_INCLUDE, "modelVertex", "vs_5_0",
            D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &vsCode, &error);
        if (FAILED(hr))
            throw std::runtime_error(
                error ? std::string(static_cast<char *>(error->GetBufferPointer()), error->GetBufferSize())
                      : "Cannot compile model vertex shader");
        error.Reset();
        hr = D3DCompileFromFile(path.c_str(), nullptr, D3D_COMPILE_STANDARD_FILE_INCLUDE, "modelFragment",
                                "ps_5_0", D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_OPTIMIZATION_LEVEL3, 0,
                                &psCode, &error);
        if (FAILED(hr))
            throw std::runtime_error(
                error ? std::string(static_cast<char *>(error->GetBufferPointer()), error->GetBufferSize())
                      : "Cannot compile model fragment shader");
        check(device->CreateVertexShader(vsCode->GetBufferPointer(), vsCode->GetBufferSize(), nullptr,
                                         &modelVS),
              "Model vertex shader");
        check(
            device->CreatePixelShader(psCode->GetBufferPointer(), psCode->GetBufferSize(), nullptr, &modelPS),
            "Model pixel shader");
        D3D11_INPUT_ELEMENT_DESC elements[] = {
            {"POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"NORMAL", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 12, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"COLOR", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 24, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"BLENDINDICES", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 40, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"BLENDWEIGHT", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 56, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 72, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"TEXCOORD", 1, DXGI_FORMAT_R32G32_FLOAT, 0, 80, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"TEXCOORD", 2, DXGI_FORMAT_R32G32_FLOAT, 0, 88, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"TEXCOORD", 3, DXGI_FORMAT_R32G32_FLOAT, 0, 96, D3D11_INPUT_PER_VERTEX_DATA, 0},
            {"TEXCOORD", 4, DXGI_FORMAT_R32G32_FLOAT, 0, 104, D3D11_INPUT_PER_VERTEX_DATA, 0}};
        check(device->CreateInputLayout(elements, 10, vsCode->GetBufferPointer(), vsCode->GetBufferSize(),
                                        &modelLayout),
              "Model input layout");
        D3D11_BUFFER_DESC b{};
        b.ByteWidth = 32;
        b.Usage = D3D11_USAGE_DYNAMIC;
        b.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        b.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
        check(device->CreateBuffer(&b, nullptr, &modelLayoutBuffer), "Model layout buffer");
        b.ByteWidth = sizeof(Surface);
        check(device->CreateBuffer(&b, nullptr, &surfaceBuffer), "Material buffer");
        D3D11_RASTERIZER_DESC r{};
        r.FillMode = D3D11_FILL_SOLID;
        r.CullMode = D3D11_CULL_NONE;
        r.FrontCounterClockwise = TRUE;
        r.DepthClipEnable = TRUE;
        r.MultisampleEnable = samples > 1;
        check(device->CreateRasterizerState(&r, &modelRaster), "Model rasterizer");
    }
    std::vector<ExternalGPU> gpu;
    auto buffer = [&](const void *data, UINT count, UINT stride, UINT bind, Com<ID3D11Buffer> &out,
                      Com<ID3D11ShaderResourceView> *view = nullptr, bool dynamic = false) {
        D3D11_BUFFER_DESC b{};
        b.ByteWidth = std::max(1u, count) * stride;
        b.Usage = dynamic ? D3D11_USAGE_DYNAMIC : D3D11_USAGE_IMMUTABLE;
        b.CPUAccessFlags = dynamic ? D3D11_CPU_ACCESS_WRITE : 0;
        b.BindFlags = bind;
        if (view) {
            b.MiscFlags = D3D11_RESOURCE_MISC_BUFFER_STRUCTURED;
            b.StructureByteStride = stride;
        }
        std::vector<uint8_t> zero(stride);
        D3D11_SUBRESOURCE_DATA sub{data ? data : zero.data(), 0, 0};
        check(device->CreateBuffer(&b, dynamic ? nullptr : &sub, &out), "Model GPU buffer");
        if (view) {
            D3D11_SHADER_RESOURCE_VIEW_DESC desc{};
            desc.ViewDimension = D3D11_SRV_DIMENSION_BUFFER;
            desc.Buffer.NumElements = std::max(1u, count);
            check(device->CreateShaderResourceView(out.Get(), &desc, view->GetAddressOf()),
                  "Model GPU buffer view");
        }
    };
    for (auto &p : next->primitives) {
        ExternalGPU g;
        buffer(p.vertices.data(), UINT(p.vertices.size()), sizeof(ExternalVertex), D3D11_BIND_VERTEX_BUFFER,
               g.vertices);
        buffer(p.indices.data(), UINT(p.indices.size()), 4, D3D11_BIND_INDEX_BUFFER, g.indices);
        buffer(p.deltas.empty() ? nullptr : p.deltas.data(), UINT(p.deltas.size()), 12,
               D3D11_BIND_SHADER_RESOURCE, g.deltas, &g.deltaView);
        gpu.push_back(std::move(g));
    }
    Com<ID3D11Buffer> paletteBuffer, weightBuffer;
    Com<ID3D11ShaderResourceView> pv, wv;
    buffer(nullptr, UINT(next->palette.size()), 64, D3D11_BIND_SHADER_RESOURCE, paletteBuffer, &pv, true);
    buffer(nullptr, UINT(next->morphWeights.size()), 4, D3D11_BIND_SHADER_RESOURCE, weightBuffer, &wv, true);
    std::vector<Com<ID3D11ShaderResourceView>> linear, srgb;
    size_t imageBytes = 0;
    for (auto &image : next->images) {
        Com<IWICStream> stream;
        check(wic->CreateStream(&stream), "Model image stream");
        check(stream->InitializeFromMemory(image.data(), DWORD(image.size())), "Model image data");
        Com<IWICBitmapDecoder> decoder;
        check(wic->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad, &decoder),
              "Decode model image");
        Com<IWICBitmapFrameDecode> frame;
        check(decoder->GetFrame(0, &frame), "Model image frame");
        UINT w, h;
        check(frame->GetSize(&w, &h), "Model image dimensions");
        if (!w || !h || w > 4096 || h > 4096)
            throw std::runtime_error("Model image exceeds 4096 pixels");
        imageBytes += size_t(w) * h * 4;
        if (imageBytes > 128 * 1024 * 1024)
            throw std::runtime_error("Decoded model images exceed memory limit");
        Com<IWICFormatConverter> converter;
        check(wic->CreateFormatConverter(&converter), "Model image converter");
        check(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone,
                                    nullptr, 0, WICBitmapPaletteTypeCustom),
              "Model image format");
        std::vector<uint8_t> pixels(size_t(w) * h * 4);
        check(converter->CopyPixels(nullptr, w * 4, UINT(pixels.size()), pixels.data()),
              "Model image pixels");
        linear.push_back(texture(pixels.data(), w, h, DXGI_FORMAT_R8G8B8A8_UNORM, 4));
        srgb.push_back(texture(pixels.data(), w, h, DXGI_FORMAT_R8G8B8A8_UNORM_SRGB, 4));
    }
    std::vector<Com<ID3D11SamplerState>> samplers;
    for (auto &t : next->textures) {
        D3D11_SAMPLER_DESC s{};
        auto wrap = [](int w) {
            return w == 33071   ? D3D11_TEXTURE_ADDRESS_CLAMP
                   : w == 33648 ? D3D11_TEXTURE_ADDRESS_MIRROR
                                : D3D11_TEXTURE_ADDRESS_WRAP;
        };
        s.AddressU = wrap(t.wrapS);
        s.AddressV = wrap(t.wrapT);
        s.AddressW = D3D11_TEXTURE_ADDRESS_WRAP;
        s.Filter = D3D11_ENCODE_BASIC_FILTER(
            t.minFilter == 9728 || t.minFilter == 9984 || t.minFilter == 9986 ? D3D11_FILTER_TYPE_POINT
                                                                              : D3D11_FILTER_TYPE_LINEAR,
            t.magFilter == 9728 ? D3D11_FILTER_TYPE_POINT : D3D11_FILTER_TYPE_LINEAR,
            t.minFilter == 9986 || t.minFilter == 9987 ? D3D11_FILTER_TYPE_LINEAR : D3D11_FILTER_TYPE_POINT,
            D3D11_FILTER_REDUCTION_TYPE_STANDARD);
        s.MaxLOD = t.minFilter == 9728 || t.minFilter == 9729 ? 0 : D3D11_FLOAT32_MAX;
        Com<ID3D11SamplerState> state;
        check(device->CreateSamplerState(&s, &state), "Model texture sampler");
        samplers.push_back(state);
    }
    external = std::move(next);
    externalGPU = std::move(gpu);
    modelPalette = paletteBuffer;
    modelWeights = weightBuffer;
    paletteView = pv;
    weightsView = wv;
    modelImagesLinear = std::move(linear);
    modelImagesSRGB = std::move(srgb);
    modelSamplers = std::move(samplers);
}
void Renderer::drawExternal(bool transparent) {
    if (!external)
        return;
    auto &model = *external;
    updateBuffer(modelPalette.Get(), model.palette.data(), model.palette.size() * 64);
    if (!model.morphWeights.empty())
        updateBuffer(modelWeights.Get(), model.morphWeights.data(), model.morphWeights.size() * 4);
    context->VSSetShader(modelVS.Get(), nullptr, 0);
    context->PSSetShader(modelPS.Get(), nullptr, 0);
    context->IASetInputLayout(modelLayout.Get());
    context->RSSetState(modelRaster.Get());
    ID3D11Buffer *buffers[] = {modelLayoutBuffer.Get(), surfaceBuffer.Get()};
    context->VSSetConstantBuffers(2, 1, buffers);
    context->PSSetConstantBuffers(3, 1, buffers + 1);
    ID3D11ShaderResourceView *views[] = {paletteView.Get(), weightsView.Get()};
    context->VSSetShaderResources(5, 2, views);
    std::vector<size_t> order;
    for (size_t i = 0; i < model.primitives.size(); i++) {
        auto &p = model.primitives[i];
        if (bool(p.surface.flags & 2) == transparent && model.visible(p.node))
            order.push_back(i);
    }
    if (transparent)
        std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) {
            auto &pa = model.primitives[a];
            auto &pb = model.primitives[b];
            return dot(model.palette[pa.matrixOffset].point(pa.center), {2.54f, 3.42f, 9.06f}) <
                   dot(model.palette[pb.matrixOffset].point(pb.center), {2.54f, 3.42f, 9.06f});
        });
    for (size_t i : order) {
        auto &p = model.primitives[i];
        auto &gpu = externalGPU[i];
        UINT stride = sizeof(ExternalVertex), offset = 0;
        auto v = gpu.vertices.Get();
        context->IASetVertexBuffers(0, 1, &v, &stride, &offset);
        context->IASetIndexBuffer(gpu.indices.Get(), DXGI_FORMAT_R32_UINT, 0);
        uint32_t layout[8] = {uint32_t(p.matrixOffset), uint32_t(p.morphCount), uint32_t(p.vertices.size()),
                             uint32_t(p.morphOffset), uint32_t(p.curveArm)};
        updateBuffer(modelLayoutBuffer.Get(), layout, sizeof(layout));
        Surface surface = p.surface;
        int skin = model.skinTexture(p.material);
        if (skin >= 0)
            surface.textures |= 1;
        updateBuffer(surfaceBuffer.Get(), &surface, sizeof(surface));
        ID3D11ShaderResourceView *delta = gpu.deltaView.Get();
        context->VSSetShaderResources(7, 1, &delta);
        ID3D11ShaderResourceView *textures[5];
        ID3D11SamplerState *samplers[5];
        for (int k = 0; k < 5; k++) {
            TextureMap map = k == 0 && skin >= 0 ? model.textures[skin] : p.maps[k];
            textures[k] = map.image >= 0 ? (k == 0 || k == 3 ? modelImagesSRGB[map.image].Get()
                                                             : modelImagesLinear[map.image].Get())
                                         : wood.Get();
            samplers[k] = sampler.Get();
            for (size_t j = 0; j < model.textures.size(); j++) {
                auto &t = model.textures[j];
                if (t.image == map.image && t.wrapS == map.wrapS && t.wrapT == map.wrapT &&
                    t.minFilter == map.minFilter && t.magFilter == map.magFilter) {
                    samplers[k] = modelSamplers[j].Get();
                    break;
                }
            }
        }
        context->PSSetShaderResources(8, 5, textures);
        context->PSSetSamplers(1, 5, samplers);
        context->DrawIndexed(UINT(p.indices.size()), 0, 0);
    }
    ID3D11ShaderResourceView *clear[3] = {};
    context->VSSetShaderResources(5, 3, clear);
}
} // namespace cat

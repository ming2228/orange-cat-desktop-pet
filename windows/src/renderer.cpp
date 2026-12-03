#include "renderer.hpp"
#include <d3dcompiler.h>
namespace cat {
static Com<ID3DBlob> compile(const fs::path &path, const char *entry, const char *profile) {
    Com<ID3DBlob> code, error;
    HRESULT hr =
        D3DCompileFromFile(path.c_str(), nullptr, D3D_COMPILE_STANDARD_FILE_INCLUDE, entry, profile,
                           D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &code, &error);
    if (FAILED(hr))
        throw std::runtime_error(
            error ? std::string(static_cast<char *>(error->GetBufferPointer()), error->GetBufferSize())
                  : "Cannot compile shader");
    return code;
}
void Renderer::updateBuffer(ID3D11Buffer *b, const void *data, size_t n) {
    D3D11_MAPPED_SUBRESOURCE m{};
    check(context->Map(b, 0, D3D11_MAP_WRITE_DISCARD, 0, &m), "Map buffer");
    memcpy(m.pData, data, n);
    context->Unmap(b, 0);
}
Com<ID3D11ShaderResourceView> Renderer::texture(const void *data, int w, int h, DXGI_FORMAT format,
                                                int stride) {
    D3D11_TEXTURE2D_DESC d{};
    d.Width = w;
    d.Height = h;
    d.MipLevels = 1;
    d.ArraySize = 1;
    d.Format = format;
    d.SampleDesc.Count = 1;
    UINT support = 0;
    device->CheckFormatSupport(format, &support);
    bool mipmapped = format != DXGI_FORMAT_R16G16_FLOAT && (w > 1 || h > 1) &&
                     (support & D3D11_FORMAT_SUPPORT_MIP_AUTOGEN);
    d.Usage = mipmapped ? D3D11_USAGE_DEFAULT : D3D11_USAGE_IMMUTABLE;
    d.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    if (mipmapped) {
        d.MipLevels = 0;
        d.BindFlags |= D3D11_BIND_RENDER_TARGET;
        d.MiscFlags = D3D11_RESOURCE_MISC_GENERATE_MIPS;
    }
    D3D11_SUBRESOURCE_DATA sub{data, UINT(w * stride), 0};
    Com<ID3D11Texture2D> t;
    check(device->CreateTexture2D(&d, mipmapped ? nullptr : &sub, &t), "Create texture");
    if (mipmapped)
        context->UpdateSubresource(t.Get(), 0, nullptr, data, UINT(w * stride), 0);
    Com<ID3D11ShaderResourceView> v;
    check(device->CreateShaderResourceView(t.Get(), nullptr, &v), "Create texture view");
    if (mipmapped)
        context->GenerateMips(v.Get());
    return v;
}
Com<ID3D11ShaderResourceView> Renderer::loadPNG(const fs::path &path) {
    Com<IWICBitmapDecoder> d;
    check(
        wic->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnLoad, &d),
        "Decode skin");
    Com<IWICBitmapFrameDecode> f;
    check(d->GetFrame(0, &f), "Read skin frame");
    UINT w, h;
    check(f->GetSize(&w, &h), "Skin size");
    if (w > 4096 || h > 4096)
        throw std::runtime_error("Skin too large");
    Com<IWICFormatConverter> c;
    check(wic->CreateFormatConverter(&c), "Skin converter");
    check(c->Initialize(f.Get(), GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone, nullptr, 0,
                        WICBitmapPaletteTypeCustom),
          "Skin format");
    std::vector<uint8_t> b(size_t(w) * h * 4);
    check(c->CopyPixels(nullptr, w * 4, UINT(b.size()), b.data()), "Skin pixels");
    return texture(b.data(), w, h, DXGI_FORMAT_R8G8B8A8_UNORM_SRGB, 4);
}
Com<ID3D11ShaderResourceView> Renderer::makeLegends(const json &labels) {
    int w = labels.empty() ? 1 : 2048, h = labels.empty() ? 1 : 128 * ((int(labels.size()) + 15) / 16);
    BITMAPINFO info{};
    info.bmiHeader = {sizeof(BITMAPINFOHEADER), w, -h, 1, 32, BI_RGB, 0, 0, 0, 0, 0};
    void *pixels = nullptr;
    HDC dc = CreateCompatibleDC(nullptr);
    HBITMAP bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
    if (!dc || !bitmap)
        throw std::runtime_error("Cannot generate keyboard labels");
    auto old = SelectObject(dc, bitmap);
    memset(pixels, 0, size_t(w) * h * 4);
    HFONT font = CreateFontW(-94, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                             CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    auto oldFont = SelectObject(dc, font);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, RGB(255, 255, 255));
    for (size_t i = 0; i < labels.size(); i++) {
        std::wstring text = wide(labels[i]);
        if (text == L"⌘")
            text = L"Win";
        if (text == L"⌥")
            text = L"Alt";
        SIZE size{};
        GetTextExtentPoint32W(dc, text.c_str(), int(text.size()), &size);
        HFONT small = nullptr;
        if (size.cx > 118) {
            small = CreateFontW(-std::max(20, int(94 * 118 / size.cx)), 0, 0, 0, FW_BOLD, 0, 0, 0,
                                DEFAULT_CHARSET, 0, 0, ANTIALIASED_QUALITY, 0, L"Segoe UI");
            SelectObject(dc, small);
        }
        RECT r{int(i % 16) * 128, int(i / 16) * 128, int(i % 16 + 1) * 128, int(i / 16 + 1) * 128};
        DrawTextW(dc, text.c_str(), int(text.size()), &r,
                  DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        if (small) {
            SelectObject(dc, font);
            DeleteObject(small);
        }
    }
    GdiFlush();
    std::vector<uint8_t> mask(size_t(w) * h);
    const auto *bitmapBytes = static_cast<const uint8_t *>(pixels);
    // The top-down DIB already matches the exported atlas UVs and Direct3D's texture origin.
    for (size_t i = 0; i < mask.size(); i++)
        mask[i] = bitmapBytes[i * 4];
    SelectObject(dc, oldFont);
    DeleteObject(font);
    SelectObject(dc, old);
    DeleteObject(bitmap);
    DeleteDC(dc);
    return texture(mask.data(), w, h, DXGI_FORMAT_R8_UNORM, 1);
}
Renderer::MeshGPU Renderer::upload(const Scene &s) {
    MeshGPU m;
    D3D11_BUFFER_DESC d{};
    d.ByteWidth = UINT(s.vertices.size() * sizeof(Vertex));
    d.Usage = D3D11_USAGE_IMMUTABLE;
    d.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    D3D11_SUBRESOURCE_DATA data{s.vertices.data(), 0, 0};
    check(device->CreateBuffer(&d, &data, &m.vertices), "Upload vertices");
    d.ByteWidth = UINT(s.indices.size() * 4);
    d.BindFlags = D3D11_BIND_INDEX_BUFFER;
    data.pSysMem = s.indices.data();
    check(device->CreateBuffer(&d, &data, &m.indices), "Upload indices");
    m.legends = makeLegends(s.manifest["labels"]);
    return m;
}
Renderer::Renderer(HWND window, const fs::path &resources) : assets(resources / "orange-cat") {
    D3D_FEATURE_LEVEL level;
    UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
    HRESULT hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags, nullptr, 0,
                                   D3D11_SDK_VERSION, &device, &level, &context);
    if (FAILED(hr))
        check(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, flags, nullptr, 0, D3D11_SDK_VERSION,
                                &device, &level, &context),
              "Create D3D11 device");
    if (level < D3D_FEATURE_LEVEL_11_0)
        throw std::runtime_error("Direct3D feature level 11.0 required");
    UINT quality = 0;
    if (SUCCEEDED(device->CheckMultisampleQualityLevels(DXGI_FORMAT_B8G8R8A8_UNORM, 4, &quality)) && quality)
        samples = 4;
    Com<IDXGIDevice> dxgi;
    check(device.As(&dxgi), "DXGI device");
    Com<IDXGIAdapter> adapter;
    check(dxgi->GetAdapter(&adapter), "DXGI adapter");
    Com<IDXGIFactory2> factory;
    check(adapter->GetParent(IID_PPV_ARGS(&factory)), "DXGI factory");
    DXGI_SWAP_CHAIN_DESC1 desc{};
    desc.Width = 440;
    desc.Height = 360;
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.Scaling = DXGI_SCALING_STRETCH;
    desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
    desc.AlphaMode = DXGI_ALPHA_MODE_PREMULTIPLIED;
    check(factory->CreateSwapChainForComposition(device.Get(), &desc, nullptr, &swap),
          "Composition swap chain");
    check(DCompositionCreateDevice(dxgi.Get(), IID_PPV_ARGS(&composition)), "DirectComposition device");
    check(composition->CreateTargetForHwnd(window, TRUE, &target), "Composition target");
    check(composition->CreateVisual(&visual), "Composition visual");
    check(composition->CreateEffectGroup(&opacityEffect), "Composition opacity effect");
    check(visual->SetEffect(opacityEffect.Get()), "Composition fade effect");
    check(visual->SetContent(swap.Get()), "Composition content");
    check(target->SetRoot(visual.Get()), "Composition root");
    check(composition->Commit(), "Composition commit");
    check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)),
          "WIC factory");
    check(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, d2dFactory.GetAddressOf()), "D2D factory");
    check(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                              reinterpret_cast<IUnknown **>(writeFactory.GetAddressOf())),
          "DirectWrite factory");
    check(writeFactory->CreateTextFormat(L"Segoe UI", nullptr, static_cast<DWRITE_FONT_WEIGHT>(650),
                                         DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 12, L"zh-CN",
                                         &textFormat),
          "Text format");
    textFormat->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
    textFormat->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    auto vertex = compile(resources / "pet.hlsl", "petVertex", "vs_5_0"),
         pixel = compile(resources / "pet.hlsl", "petFragment", "ps_5_0");
    check(device->CreateVertexShader(vertex->GetBufferPointer(), vertex->GetBufferSize(), nullptr, &vs),
          "Vertex shader");
    check(device->CreatePixelShader(pixel->GetBufferPointer(), pixel->GetBufferSize(), nullptr, &ps),
          "Pixel shader");
    D3D11_INPUT_ELEMENT_DESC elements[] = {
        {"POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"NORMAL", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 12, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"COLOR", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 24, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 36, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"BLENDINDICES", 0, DXGI_FORMAT_R32_UINT, 0, 44, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"BLENDINDICES", 1, DXGI_FORMAT_R32_UINT, 0, 48, D3D11_INPUT_PER_VERTEX_DATA, 0}};
    check(
        device->CreateInputLayout(elements, 6, vertex->GetBufferPointer(), vertex->GetBufferSize(), &layout),
        "Input layout");
    D3D11_BUFFER_DESC b{};
    b.ByteWidth = sizeof(Frame);
    b.Usage = D3D11_USAGE_DYNAMIC;
    b.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    b.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    check(device->CreateBuffer(&b, nullptr, &frameBuffer), "Frame buffer");
    b.ByteWidth = 256 * sizeof(M4);
    check(device->CreateBuffer(&b, nullptr, &transformBuffer), "Transform buffer");
    auto normalsData = bytes(assets / "tail-normals.bin");
    b = {};
    b.ByteWidth = UINT(normalsData.size());
    b.Usage = D3D11_USAGE_IMMUTABLE;
    b.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    b.MiscFlags = D3D11_RESOURCE_MISC_BUFFER_STRUCTURED;
    b.StructureByteStride = 12;
    D3D11_SUBRESOURCE_DATA sub{normalsData.data(), 0, 0};
    check(device->CreateBuffer(&b, &sub, &normalBuffer), "Tail normal buffer");
    D3D11_SHADER_RESOURCE_VIEW_DESC srv{};
    srv.ViewDimension = D3D11_SRV_DIMENSION_BUFFER;
    srv.Buffer.NumElements = b.ByteWidth / 12;
    check(device->CreateShaderResourceView(normalBuffer.Get(), &srv, &normals), "Tail normal view");
    D3D11_SAMPLER_DESC samp{};
    samp.Filter = D3D11_FILTER_ANISOTROPIC;
    samp.AddressU = samp.AddressV = samp.AddressW = D3D11_TEXTURE_ADDRESS_WRAP;
    samp.MaxAnisotropy = 4;
    samp.MaxLOD = D3D11_FLOAT32_MAX;
    check(device->CreateSamplerState(&samp, &sampler), "Texture sampler");
    D3D11_BLEND_DESC bd{};
    auto &bt = bd.RenderTarget[0];
    bt.BlendEnable = TRUE;
    bt.SrcBlend = bt.SrcBlendAlpha = D3D11_BLEND_ONE;
    bt.DestBlend = bt.DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
    bt.BlendOp = bt.BlendOpAlpha = D3D11_BLEND_OP_ADD;
    bt.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    check(device->CreateBlendState(&bd, &blend), "Blend state");
    D3D11_DEPTH_STENCIL_DESC dd{};
    dd.DepthEnable = TRUE;
    dd.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ALL;
    dd.DepthFunc = D3D11_COMPARISON_LESS_EQUAL;
    check(device->CreateDepthStencilState(&dd, &depthWrite), "Depth state");
    dd.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ZERO;
    check(device->CreateDepthStencilState(&dd, &depthRead), "Transparent depth state");
    D3D11_RASTERIZER_DESC rd{};
    rd.FillMode = D3D11_FILL_SOLID;
    rd.CullMode = D3D11_CULL_BACK;
    rd.FrontCounterClockwise = TRUE;
    rd.DepthClipEnable = TRUE;
    rd.MultisampleEnable = samples > 1;
    check(device->CreateRasterizerState(&rd, &raster), "Raster state");
    auto w = bytes(assets / "wood.rgba"), d = bytes(assets / "dfg.rg16f");
    if (w.size() != 128 * 128 * 4 || d.size() != 16 * 16 * 4)
        throw std::runtime_error("Invalid shared textures");
    wood = texture(w.data(), 128, 128, DXGI_FORMAT_R8G8B8A8_UNORM_SRGB, 4);
    dfg = texture(d.data(), 16, 16, DXGI_FORMAT_R16G16_FLOAT, 4);
    scene = Scene::load(assets, "scene");
    sceneGPU = upload(scene);
    selectKeyboard("64");
    resize(440, 360);
}
void Renderer::resize(int w, int h) {
    if (w <= 0 || h <= 0 || (width == w && height == h))
        return;
    context->OMSetRenderTargets(0, nullptr, nullptr);
    overlayTarget.Reset();
    sleepBitmap.Reset();
    brush.Reset();
    rtv.Reset();
    backbuffer.Reset();
    msaa.Reset();
    msaaView.Reset();
    depth.Reset();
    depthTexture.Reset();
    context->Flush();
    check(swap->ResizeBuffers(0, w, h, DXGI_FORMAT_UNKNOWN, 0), "Resize buffers");
    width = w;
    height = h;
    check(swap->GetBuffer(0, IID_PPV_ARGS(&backbuffer)), "Back buffer");
    check(device->CreateRenderTargetView(backbuffer.Get(), nullptr, &rtv), "Render target");
    D3D11_TEXTURE2D_DESC t{};
    backbuffer->GetDesc(&t);
    t.SampleDesc.Count = samples;
    t.SampleDesc.Quality = 0;
    t.BindFlags = D3D11_BIND_RENDER_TARGET;
    if (samples > 1) {
        check(device->CreateTexture2D(&t, nullptr, &msaa), "MSAA texture");
        check(device->CreateRenderTargetView(msaa.Get(), nullptr, &msaaView), "MSAA view");
    }
    t.Format = DXGI_FORMAT_D32_FLOAT;
    t.BindFlags = D3D11_BIND_DEPTH_STENCIL;
    check(device->CreateTexture2D(&t, nullptr, &depthTexture), "Depth texture");
    check(device->CreateDepthStencilView(depthTexture.Get(), nullptr, &depth), "Depth view");
    Com<IDXGISurface> surface;
    check(backbuffer.As(&surface), "D2D surface");
    auto properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96);
    check(d2dFactory->CreateDxgiSurfaceRenderTarget(surface.Get(), &properties, &overlayTarget),
          "Overlay target");
    check(overlayTarget->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &brush), "Overlay brush");
    if (!sleepArtwork)
        createSleepArtwork();
    check(overlayTarget->CreateBitmapFromWicBitmap(sleepArtwork.Get(), nullptr, &sleepBitmap),
          "Sleep icon GPU bitmap");
}
void Renderer::selectKeyboard(const std::string &type) {
    static std::set<std::string> types{"64", "mac", "84", "87", "100", "104", "108"};
    if (!types.count(type))
        throw std::runtime_error("Unknown keyboard");
    auto next = Scene::load(assets, "keyboard-" + type);
    auto gpu = upload(next);
    keyboard = std::move(next);
    keyboardGPU = std::move(gpu);
}
void Renderer::selectSkin(const std::string &id) {
    if (id == "orange") {
        skin.Reset();
        return;
    }
    if (id != "black" && id != "white" && id != "calico")
        throw std::runtime_error("Unknown skin");
    skin = loadPNG(assets / "appearance" / (id + ".png"));
}
std::pair<float, float> Renderer::project(V3 p, const M4 &c) const {
    auto v = c.point(p);
    return {(v.x * .5f + .5f) * width, (.5f - v.y * .5f) * height};
}
void Renderer::draw(Pose &pose, int components, const std::vector<Overlay> &overlays, bool present) {
    pose.frame.camera = camera(float(width) / height);
    pose.frame.skin = skin ? 1 : 0;
    Frame frame = pose.frame;
    if (external && external->armCurves()) {
        frame.rightArm = (*external->armCurves())[0];
        frame.leftArm = (*external->armCurves())[1];
    }
    updateBuffer(frameBuffer.Get(), &frame, sizeof(frame));
    float clear[4] = {};
    auto output = samples > 1 ? msaaView.Get() : rtv.Get();
    context->ClearRenderTargetView(output, clear);
    context->ClearDepthStencilView(depth.Get(), D3D11_CLEAR_DEPTH, 1, 0);
    context->OMSetRenderTargets(1, &output, depth.Get());
    D3D11_VIEWPORT vp{0, 0, float(width), float(height), 0, 1};
    context->RSSetViewports(1, &vp);
    context->OMSetBlendState(blend.Get(), nullptr, 0xffffffff);
    context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ID3D11Buffer *cbs[] = {frameBuffer.Get(), transformBuffer.Get()};
    context->VSSetConstantBuffers(0, 2, cbs);
    context->PSSetConstantBuffers(0, 1, cbs);
    ID3D11SamplerState *sm = sampler.Get();
    context->PSSetSamplers(0, 1, &sm);
    ID3D11ShaderResourceView *n = normals.Get();
    context->VSSetShaderResources(4, 1, &n);
    for (bool transparent : {false, true}) {
        context->VSSetShader(vs.Get(), nullptr, 0);
        context->PSSetShader(ps.Get(), nullptr, 0);
        context->IASetInputLayout(layout.Get());
        context->RSSetState(raster.Get());
        context->OMSetDepthStencilState(transparent ? depthRead.Get() : depthWrite.Get(), 0);
        for (int k = 0; k < 2; k++) {
            auto &s = k ? keyboard : scene;
            auto &gpu = k ? keyboardGPU : sceneGPU;
            auto &matrices = k ? pose.keys : pose.body;
            updateBuffer(transformBuffer.Get(), matrices.data(), matrices.size() * sizeof(M4));
            UINT stride = sizeof(Vertex), offset = 0;
            auto vb = gpu.vertices.Get();
            context->IASetVertexBuffers(0, 1, &vb, &stride, &offset);
            context->IASetIndexBuffer(gpu.indices.Get(), DXGI_FORMAT_R32_UINT, 0);
            ID3D11ShaderResourceView *textures[] = {gpu.legends.Get(), wood.Get(), dfg.Get(),
                                                    skin ? skin.Get() : wood.Get()};
            context->PSSetShaderResources(0, 4, textures);
            uint32_t start = transparent ? s.opaque : 0,
                     end = transparent ? uint32_t(s.indices.size()) : s.baseOpaque;
            if (!k && !transparent && external) {
                auto range = s.manifest.at("characterRange");
                uint32_t from = range.at("start"), count = range.at("count");
                if (from > start)
                    context->DrawIndexed(from - start, start, 0);
                if (from + count < end)
                    context->DrawIndexed(end - from - count, from + count, 0);
            } else if (end > start)
                context->DrawIndexed(end - start, start, 0);
            if (!transparent && !k && !external && components)
                for (auto &p : s.parts)
                    if (p.count &&
                        (p.name == "headphones" || (components == 2 && p.name == "headphones-boom")))
                        context->DrawIndexed(p.count, p.start, 0);
        }
        drawExternal(transparent);
    }
    context->OMSetRenderTargets(0, nullptr, nullptr);
    if (samples > 1)
        context->ResolveSubresource(backbuffer.Get(), 0, msaa.Get(), 0, DXGI_FORMAT_B8G8R8A8_UNORM);
    if (!overlays.empty()) {
        overlayTarget->BeginDraw();
        overlayTarget->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
        for (auto &o : overlays) {
            if (o.artwork == OverlayArtwork::SleepIcon) {
                float radius = o.extent / 2;
                auto rect = D2D1::RectF(o.x - radius, o.y - radius, o.x + radius, o.y + radius);
                overlayTarget->DrawBitmap(sleepBitmap.Get(), rect, o.alpha,
                                          D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
                continue;
            }
            if (o.artwork == OverlayArtwork::DragHandle || o.artwork == OverlayArtwork::DragButton) {
                auto r = D2D1::RectF(o.x - o.boxWidth / 2, o.y - o.boxHeight / 2, o.x + o.boxWidth / 2,
                                     o.y + o.boxHeight / 2);
                brush->SetColor(
                    D2D1::ColorF(o.artwork == OverlayArtwork::DragButton ? .94f : .98f, .94f, .90f, .96f));
                overlayTarget->FillRoundedRectangle(D2D1::RoundedRect(r, 5, 5), brush.Get());
                brush->SetColor(D2D1::ColorF(.26f, .15f, .13f));
                overlayTarget->DrawText(o.text.c_str(), UINT32(o.text.size()), textFormat.Get(), r,
                                        brush.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
                continue;
            }
            if (o.artwork == OverlayArtwork::MusicNote) {
                drawMusicNote(o);
                continue;
            }
            overlayTarget->SetTransform(D2D1::Matrix3x2F::Scale(o.scale, o.scale) *
                                        D2D1::Matrix3x2F::Translation(o.x, o.y));
            auto rect = D2D1::RectF(-o.boxWidth / 2, -o.boxHeight / 2, o.boxWidth / 2, o.boxHeight / 2);
            for (int i = 4; i >= 0; i--) {
                float spread = i * .75f;
                auto shadow = rect;
                shadow.left -= spread;
                shadow.right += spread;
                shadow.top += 2 - spread;
                shadow.bottom += 2 + spread;
                brush->SetColor(D2D1::ColorF(66.f / 255, 38.f / 255, 33.f / 255, o.alpha * .0376f));
                overlayTarget->FillRoundedRectangle(D2D1::RoundedRect(shadow, 10 + spread, 10 + spread),
                                                    brush.Get());
            }
            brush->SetColor(D2D1::ColorF(1, 242.f / 255, 220.f / 255, o.alpha));
            overlayTarget->FillRoundedRectangle(D2D1::RoundedRect(rect, 10, 10), brush.Get());
            brush->SetColor(D2D1::ColorF(193.f / 255, 150.f / 255, 116.f / 255, o.alpha));
            overlayTarget->DrawRoundedRectangle(D2D1::RoundedRect(rect, 10, 10), brush.Get(), 1);
            rect.left += 9;
            rect.right -= 9;
            rect.top += 4;
            rect.bottom -= 4;
            Com<IDWriteTextLayout> title;
            check(writeFactory->CreateTextLayout(o.text.c_str(), UINT32(o.text.size()), textFormat.Get(),
                                                 std::max(1.f, rect.right - rect.left),
                                                 std::max(15.f, rect.bottom - rect.top), &title),
                  "Bubble title");
            title->SetWordWrapping(DWRITE_WORD_WRAPPING_CHARACTER);
            title->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, 15, 12);
            brush->SetColor(D2D1::ColorF(66.f / 255, 38.f / 255, 33.f / 255, o.alpha));
            overlayTarget->DrawTextLayout(D2D1::Point2F(rect.left, rect.top), title.Get(), brush.Get(),
                                          D2D1_DRAW_TEXT_OPTIONS_CLIP);
            overlayTarget->SetTransform(D2D1::Matrix3x2F::Identity());
        }
        check(overlayTarget->EndDraw(), "Draw overlay");
    }
    if (present)
        check(swap->Present(1, 0), "Present frame");
}
void Renderer::snapshot(const fs::path &file) {
    D3D11_TEXTURE2D_DESC d{};
    backbuffer->GetDesc(&d);
    d.Usage = D3D11_USAGE_STAGING;
    d.BindFlags = 0;
    d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    d.MiscFlags = 0;
    Com<ID3D11Texture2D> copy;
    check(device->CreateTexture2D(&d, nullptr, &copy), "Snapshot buffer");
    context->CopyResource(copy.Get(), backbuffer.Get());
    D3D11_MAPPED_SUBRESOURCE m{};
    check(context->Map(copy.Get(), 0, D3D11_MAP_READ, 0, &m), "Read snapshot");
    std::vector<uint8_t> pixels(size_t(width) * height * 4);
    for (int y = 0; y < height; y++) {
        auto src = static_cast<uint8_t *>(m.pData) + size_t(y) * m.RowPitch;
        auto dst = pixels.data() + size_t(y) * width * 4;
        for (int x = 0; x < width; x++) {
            unsigned a = src[x * 4 + 3];
            for (int c = 0; c < 3; c++)
                dst[x * 4 + c] = a ? uint8_t(std::min(255u, unsigned(src[x * 4 + c]) * 255 / a)) : 0;
            dst[x * 4 + 3] = uint8_t(a);
        }
    }
    context->Unmap(copy.Get(), 0);
    Com<IWICStream> stream;
    check(wic->CreateStream(&stream), "Snapshot stream");
    check(stream->InitializeFromFilename(file.c_str(), GENERIC_WRITE), "Snapshot file");
    Com<IWICBitmapEncoder> encoder;
    check(wic->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder), "PNG encoder");
    check(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache), "PNG init");
    Com<IWICBitmapFrameEncode> frame;
    check(encoder->CreateNewFrame(&frame, nullptr), "PNG frame");
    check(frame->Initialize(nullptr), "PNG frame init");
    check(frame->SetSize(width, height), "PNG dimensions");
    WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
    check(frame->SetPixelFormat(&format), "PNG format");
    check(frame->WritePixels(height, width * 4, UINT(pixels.size()), pixels.data()), "PNG pixels");
    check(frame->Commit(), "PNG commit");
    check(encoder->Commit(), "PNG save");
}
} // namespace cat

#include "renderer.hpp"
namespace cat {
V2 Renderer::bubbleSize(const std::wstring &text, float available) const {
    Com<IDWriteTextLayout> layout;
    check(writeFactory->CreateTextLayout(text.c_str(), UINT32(text.size()), textFormat.Get(), 10000, 10000,
                                         &layout),
          "Measure bubble");
    layout->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    DWRITE_TEXT_METRICS metrics;
    check(layout->GetMetrics(&metrics), "Bubble metrics");
    float width = std::ceil(std::min(available - 8, metrics.widthIncludingTrailingWhitespace + 18));
    layout->SetMaxWidth(std::max(1.f, width - 18));
    layout->SetWordWrapping(DWRITE_WORD_WRAPPING_CHARACTER);
    layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, 15, 12);
    check(layout->GetMetrics(&metrics), "Wrapped bubble metrics");
    return {width, std::max(15.f, std::ceil(metrics.height)) + 8};
}
namespace {
class OutlinedText final : public IDWriteTextRenderer {
    ID2D1Factory *factory;
    ID2D1RenderTarget *target;
    ID2D1SolidColorBrush *brush;
    float alpha, size;
    V3 ink;

  public:
    OutlinedText(ID2D1Factory *f, ID2D1RenderTarget *t, ID2D1SolidColorBrush *b, float a, float s, V3 c)
        : factory(f), target(t), brush(b), alpha(a), size(s), ink(c) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **out) override {
        if (!out)
            return E_POINTER;
        *out = nullptr;
        if (id == __uuidof(IUnknown) || id == __uuidof(IDWritePixelSnapping) ||
            id == __uuidof(IDWriteTextRenderer)) {
            *out = this;
            return S_OK;
        }
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return 1; }
    ULONG STDMETHODCALLTYPE Release() override { return 1; }
    HRESULT STDMETHODCALLTYPE IsPixelSnappingDisabled(void *, BOOL *out) override {
        *out = TRUE;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetCurrentTransform(void *, DWRITE_MATRIX *out) override {
        D2D1_MATRIX_3X2_F m;
        target->GetTransform(&m);
        memcpy(out, &m, sizeof(m));
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetPixelsPerDip(void *, FLOAT *out) override {
        *out = 1;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DrawGlyphRun(void *, FLOAT x, FLOAT y, DWRITE_MEASURING_MODE,
                                           const DWRITE_GLYPH_RUN *run, const DWRITE_GLYPH_RUN_DESCRIPTION *,
                                           IUnknown *) override {
        Com<ID2D1PathGeometry> path;
        HRESULT hr = factory->CreatePathGeometry(&path);
        if (FAILED(hr))
            return hr;
        Com<ID2D1GeometrySink> sink;
        hr = path->Open(&sink);
        if (FAILED(hr))
            return hr;
        hr = run->fontFace->GetGlyphRunOutline(run->fontEmSize, run->glyphIndices, run->glyphAdvances,
                                               run->glyphOffsets, run->glyphCount, run->isSideways,
                                               run->bidiLevel % 2, sink.Get());
        if (FAILED(hr))
            return hr;
        hr = sink->Close();
        if (FAILED(hr))
            return hr;
        D2D1_MATRIX_3X2_F original;
        target->GetTransform(&original);
        target->SetTransform(D2D1::Matrix3x2F::Translation(x, y) * original);
        brush->SetColor(D2D1::ColorF(1, .95f, .86f, alpha));
        target->DrawGeometry(path.Get(), brush, size * .11f);
        brush->SetColor(D2D1::ColorF(ink.x, ink.y, ink.z, alpha));
        target->FillGeometry(path.Get(), brush);
        target->SetTransform(original);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DrawUnderline(void *, FLOAT, FLOAT, const DWRITE_UNDERLINE *,
                                            IUnknown *) override {
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DrawStrikethrough(void *, FLOAT, FLOAT, const DWRITE_STRIKETHROUGH *,
                                                IUnknown *) override {
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DrawInlineObject(void *, FLOAT, FLOAT, IDWriteInlineObject *, BOOL, BOOL,
                                               IUnknown *) override {
        return S_OK;
    }
};
} // namespace
void Renderer::drawMusicNote(const Overlay &o) {
    const V3 inks[] = {{.52f, .35f, .68f}, {.73f, .39f, .34f}, {.27f, .55f, .50f}, {.56f, .43f, .73f}};
    Com<IDWriteTextLayout> title;
    check(writeFactory->CreateTextLayout(o.text.c_str(), UINT32(o.text.size()), textFormat.Get(),
                                         o.extent * 1.8f, o.extent * 1.35f, &title),
          "Music note");
    title->SetFontSize(o.extent, {0, UINT32(o.text.size())});
    title->SetFontWeight(DWRITE_FONT_WEIGHT_SEMI_BOLD, {0, UINT32(o.text.size())});
    overlayTarget->SetTransform(D2D1::Matrix3x2F::Scale(o.scale, o.scale) *
                                D2D1::Matrix3x2F::Translation(o.x, o.y));
    OutlinedText outline(d2dFactory.Get(), overlayTarget.Get(), brush.Get(), o.alpha, o.extent,
                         inks[o.symbol % 4]);
    check(title->Draw(nullptr, &outline, -o.extent * .9f, -o.extent * .675f), "Outline music glyph");
    overlayTarget->SetTransform(D2D1::Matrix3x2F::Identity());
}
void Renderer::createSleepArtwork() {
    const auto path = assets.parent_path() / "ui" / "sleep-z.png";
    Com<IWICBitmapDecoder> decoder;
    check(wic->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnLoad,
                                         &decoder),
          "Load shared sleep icon");
    Com<IWICBitmapFrameDecode> frame;
    check(decoder->GetFrame(0, &frame), "Sleep icon frame");
    Com<IWICFormatConverter> converter;
    check(wic->CreateFormatConverter(&converter), "Sleep icon converter");
    check(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, nullptr,
                                0, WICBitmapPaletteTypeCustom),
          "Sleep icon format");
    check(wic->CreateBitmapFromSource(converter.Get(), WICBitmapCacheOnLoad, &sleepArtwork),
          "Cache shared sleep icon");
}
void Renderer::setOpacity(float opacity) {
    opacity = std::clamp(opacity, 0.f, 1.f);
    if (std::abs(opacity - compositionOpacity) < 1e-6f)
        return;
    check(opacityEffect->SetOpacity(opacity), "Pet composition opacity");
    check(composition->Commit(), "Pet fade commit");
    compositionOpacity = opacity;
}
std::vector<Overlay> Renderer::sleepOverlays(SleepIcons &icons, const Pose &pose, double time,
                                             float scale) const {
    if (pose.frame.sleep != 1) {
        icons.clear();
        return {};
    }
    V2 anchor;
    if (external)
        anchor = {width * .72f, height * .71f};
    else {
        auto ear = pose.body[scene.slot("left ear")].point({.16f, .57f, .06f});
        auto tip = project(ear, camera(float(width) / height));
        anchor = {tip.first + width * .042f, height - tip.second + height * .018f};
    }
    anchor.x /= scale;
    anchor.y /= scale;
    auto glyphs = icons.update(anchor, time, width / scale, height / scale);
    std::vector<Overlay> overlays;
    for (auto &glyph : glyphs) {
        Overlay overlay{L"", glyph.center.x * scale, height - glyph.center.y * scale, glyph.alpha};
        overlay.artwork = OverlayArtwork::SleepIcon;
        overlay.extent = glyph.extent * scale;
        overlays.push_back(overlay);
    }
    return overlays;
}
std::vector<Overlay> Renderer::musicNoteOverlays(MusicNotes &notes, const Pose &pose, int components,
                                                bool playing, double time, float scale) const {
    std::optional<std::array<V3, 2>> positions;
    if (pose.frame.sleep == 0) {
        if (external)
            positions = external->musicNotePositions();
        else if (components) {
            const auto &anchors = scene.manifest.at("musicNoteAnchors");
            const auto &headphones = pose.body[scene.slot("headphones")];
            positions = std::array{headphones.point(vector3(anchors[0])), headphones.point(vector3(anchors[1]))};
        }
    }
    if (!positions) {
        notes.clear();
        return {};
    }
    const auto projection = camera(float(width) / height);
    std::vector<V2> anchors;
    for (const auto &position : *positions) {
        auto [x, y] = project(position, projection);
        if (!std::isfinite(x) || !std::isfinite(y)) {
            notes.clear();
            return {};
        }
        anchors.push_back({x / scale, (height - y) / scale});
    }
    if (external && anchors[0].x > anchors[1].x)
        std::swap(anchors[0], anchors[1]);
    const wchar_t *symbols[] = {L"♪", L"♫", L"♩", L"♫"};
    std::vector<Overlay> overlays;
    for (const auto &note : notes.update(anchors, playing, time, width / scale, height / scale)) {
        Overlay overlay{symbols[note.symbol], note.center.x * scale, height - note.center.y * scale,
                        note.alpha, note.scale * scale, false};
        overlay.artwork = OverlayArtwork::MusicNote;
        overlay.extent = note.extent;
        overlay.symbol = note.symbol;
        overlays.push_back(overlay);
    }
    return overlays;
}
} // namespace cat

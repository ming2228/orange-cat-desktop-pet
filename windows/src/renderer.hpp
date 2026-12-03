#pragma once
#include "scene.hpp"
#include "external.hpp"
#include "effects.hpp"
#include <d3d11.h>
#include <dxgi1_2.h>
#include <dcomp.h>
#include <d2d1.h>
#include <dwrite.h>
#include <wincodec.h>
namespace cat {
enum class OverlayArtwork { Text, SleepIcon, DragHandle, DragButton, MusicNote };
struct Overlay {
    std::wstring text;
    float x, y, alpha = 1, scale = 1;
    bool bubble = true;
    OverlayArtwork artwork = OverlayArtwork::Text;
    float extent = 0;
    float boxWidth = 0, boxHeight = 0;
    int symbol = 0;
};
class Renderer {
    Com<ID3D11Device> device;
    Com<ID3D11DeviceContext> context;
    Com<IDXGISwapChain1> swap;
    Com<IDCompositionDevice> composition;
    Com<IDCompositionTarget> target;
    Com<IDCompositionVisual> visual;
    Com<IDCompositionEffectGroup> opacityEffect;
    Com<ID3D11RenderTargetView> rtv;
    Com<ID3D11Texture2D> backbuffer, depthTexture, msaa;
    Com<ID3D11RenderTargetView> msaaView;
    Com<ID3D11DepthStencilView> depth;
    Com<ID3D11VertexShader> vs;
    Com<ID3D11PixelShader> ps;
    Com<ID3D11InputLayout> layout;
    Com<ID3D11Buffer> frameBuffer, transformBuffer, normalBuffer;
    Com<ID3D11ShaderResourceView> normals, wood, dfg, skin;
    Com<ID3D11SamplerState> sampler;
    Com<ID3D11BlendState> blend;
    Com<ID3D11DepthStencilState> depthWrite, depthRead;
    Com<ID3D11RasterizerState> raster;
    Com<IWICImagingFactory> wic;
    Com<ID2D1Factory> d2dFactory;
    Com<IDWriteFactory> writeFactory;
    Com<ID2D1RenderTarget> overlayTarget;
    Com<IDWriteTextFormat> textFormat;
    Com<ID2D1SolidColorBrush> brush;
    Com<IWICBitmap> sleepArtwork;
    Com<ID2D1Bitmap> sleepBitmap;
    float compositionOpacity = 1;
    void createSleepArtwork();
    void drawMusicNote(const Overlay &);
    struct MeshGPU {
        Com<ID3D11Buffer> vertices, indices;
        Com<ID3D11ShaderResourceView> legends;
    };
    MeshGPU sceneGPU, keyboardGPU;
    fs::path assets;
    int width = 0, height = 0;
    UINT samples = 1;
    struct ExternalGPU {
        Com<ID3D11Buffer> vertices, indices, deltas;
        Com<ID3D11ShaderResourceView> deltaView;
    };
    std::vector<ExternalGPU> externalGPU;
    std::vector<Com<ID3D11ShaderResourceView>> modelImagesLinear, modelImagesSRGB;
    std::vector<Com<ID3D11SamplerState>> modelSamplers;
    Com<ID3D11VertexShader> modelVS;
    Com<ID3D11PixelShader> modelPS;
    Com<ID3D11InputLayout> modelLayout;
    Com<ID3D11Buffer> modelPalette, modelWeights, modelLayoutBuffer, surfaceBuffer;
    Com<ID3D11ShaderResourceView> paletteView, weightsView;
    Com<ID3D11RasterizerState> modelRaster;
    void drawExternal(bool);
    MeshGPU upload(const Scene &);
    Com<ID3D11ShaderResourceView> texture(const void *, int, int, DXGI_FORMAT, int);
    Com<ID3D11ShaderResourceView> loadPNG(const fs::path &);
    Com<ID3D11ShaderResourceView> makeLegends(const json &);
    void updateBuffer(ID3D11Buffer *, const void *, size_t);

  public:
    Scene scene, keyboard;
    std::unique_ptr<ExternalPet> external;
    Renderer(HWND, const fs::path &resources);
    void resize(int, int);
    void selectKeyboard(const std::string &);
    void selectSkin(const std::string &);
    void selectModel(const fs::path &folder);
    void clearModel();
    void updateModel(const Pose &, float dt, float sleep, bool music);
    void draw(Pose &, int components, const std::vector<Overlay> &, bool present = true);
    void snapshot(const fs::path &);
    void setOpacity(float);
    V2 bubbleSize(const std::wstring &, float maxWidth) const;
    std::vector<Overlay> sleepOverlays(SleepIcons &, const Pose &, double time, float displayScale = 1) const;
    std::vector<Overlay> musicNoteOverlays(MusicNotes &, const Pose &, int components, bool playing,
                                          double time, float displayScale = 1) const;
    std::pair<float, float> project(V3, const M4 &) const;
};
} // namespace cat

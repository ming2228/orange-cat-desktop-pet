#define UNICODE
#define NOMINMAX
#include <windows.h>
#include <wrl/client.h>
#include <wincodec.h>
#include <filesystem>
#include <vector>
#include <iostream>
#include <stdexcept>
#include <algorithm>
using Microsoft::WRL::ComPtr;
namespace fs = std::filesystem;
void check(HRESULT hr) {
    if (FAILED(hr))
        throw std::runtime_error("PNG decoding failed");
}
std::vector<BYTE> decode(IWICImagingFactory *wic, const fs::path &path, UINT expectedWidth = 440,
                         UINT expectedHeight = 360) {
    ComPtr<IWICBitmapDecoder> decoder;
    check(wic->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnLoad,
                                         &decoder));
    ComPtr<IWICBitmapFrameDecode> frame;
    check(decoder->GetFrame(0, &frame));
    UINT w, h;
    check(frame->GetSize(&w, &h));
    if (w != expectedWidth || h != expectedHeight)
        throw std::runtime_error("Unexpected screenshot dimensions");
    ComPtr<IWICFormatConverter> converter;
    check(wic->CreateFormatConverter(&converter));
    check(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone, nullptr,
                                0, WICBitmapPaletteTypeCustom));
    std::vector<BYTE> pixels(w * h * 4);
    check(converter->CopyPixels(nullptr, w * 4, UINT(pixels.size()), pixels.data()));
    return pixels;
}
int main(int argc, char **argv) {
    try {
        if (argc != 2)
            throw std::runtime_error("Expected screenshot directory");
        check(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED));
        ComPtr<IWICImagingFactory> wic;
        check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)));
        fs::path dir(argv[1]);
        int images = 0;
        for (auto &file : fs::directory_iterator(dir)) {
            if (file.path().extension() != L".png")
                continue;
            auto p = decode(wic.Get(), file.path());
            size_t empty = 0, opaque = 0, partial = 0;
            for (size_t i = 0; i < p.size(); i += 4) {
                BYTE a = p[i + 3];
                if (!a) {
                    empty++;
                    if (p[i] || p[i + 1] || p[i + 2])
                        throw std::runtime_error("Color leaked into zero-alpha pixels");
                } else if (a == 255)
                    opaque++;
                else
                    partial++;
            }
            if (empty < 440 * 360 / 3 || opaque < 5000 || partial < 100 || p[3] != 0)
                throw std::runtime_error("Invalid scene coverage or alpha channel");
            images++;
        }
        if (images != 20)
            throw std::runtime_error("Expected 20 render states");
        for (auto pair : {std::pair{"idle", "input"},
                          {"idle", "sleep"},
                          {"skin-orange", "skin-black"},
                          {"skin-white", "skin-calico"},
                          {"headphones", "headset"},
                          {"external-idle", "external-input"},
                          {"external-idle", "external-sleep"}}) {
            auto a = decode(wic.Get(), dir / (std::string(pair.first) + ".png")),
                 b = decode(wic.Get(), dir / (std::string(pair.second) + ".png"));
            size_t differences = 0;
            for (size_t i = 0; i < a.size(); i++)
                differences += a[i] != b[i];
            if (differences < 100)
                throw std::runtime_error("Render states unexpectedly identical");
        }
        std::cout << "PASS 20 PNG alpha/coverage checks and 7 state comparisons\n";
        auto dogIdle = decode(wic.Get(), dir / "yellow-dog" / "idle.png");
        for (auto name : {"input", "sleep", "accessories"})
            if (decode(wic.Get(), dir / "yellow-dog" / (std::string(name) + ".png")) == dogIdle)
                throw std::runtime_error("Yellow Dog visual state did not change");
        std::cout << "PASS Yellow Dog input, sleep and accessory renders\n";
        auto clean = decode(wic.Get(), dir / "effects" / "sleep-cleared.png");
        for (auto name : {"sleep-036", "sleep-142", "sleep-247"}) {
            auto image = decode(wic.Get(), dir / "effects" / (std::string(name) + ".png"));
            size_t changed = 0, purple = 0;
            for (size_t i = 0; i < image.size(); i += 4)
                if (!std::equal(image.begin() + i, image.begin() + i + 4, clean.begin() + i)) {
                    changed++;
                    if (image[i] > image[i + 1] + 10 && image[i + 2] > image[i] + 10 && image[i + 3] > 0)
                        purple++;
                }
            if (changed < 30 || purple < 10)
                throw std::runtime_error("Missing purple bitmap sleep artwork");
        }
        if (decode(wic.Get(), dir / "effects" / "sleep-036.png") ==
            decode(wic.Get(), dir / "effects" / "sleep-142.png"))
            throw std::runtime_error("Sleep image animation did not advance");
        std::cout << "PASS 3 bitmap sleep artwork frames and 1 animation comparison\n";
        for (UINT width : {160u, 440u, 900u, 1200u}) {
            auto pixels =
                decode(wic.Get(), dir / "sizes" / (std::to_string(width) + ".png"), width, width * 360 / 440);
            size_t empty = 0, opaque = 0;
            for (size_t i = 3; i < pixels.size(); i += 4) {
                empty += pixels[i] == 0;
                opaque += pixels[i] == 255;
            }
            if (empty < pixels.size() / 4 / 3 || opaque < pixels.size() / 4 / 30 || pixels[3])
                throw std::runtime_error("Resize lost alpha or scene coverage");
        }
        if (decode(wic.Get(), dir / "effects" / "bubble-W.png") ==
            decode(wic.Get(), dir / "effects" / "bubble-Backspace.png"))
            throw std::runtime_error("Bubble width or title did not vary");
        std::cout << "PASS 4 resized alpha frames and bubble content comparison\n";
        return 0;
    } catch (const std::exception &e) {
        std::cerr << "FAIL: " << e.what() << "\n";
        return 1;
    }
}

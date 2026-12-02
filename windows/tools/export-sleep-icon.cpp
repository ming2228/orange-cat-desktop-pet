#include "common.hpp"
#include <d2d1.h>
#include <wincodec.h>
#include <iostream>
using namespace cat;
static Com<IWICBitmap> makeArtwork(IWICImagingFactory* wic,ID2D1Factory* d2dFactory) {
Com<IWICBitmap> sleepArtwork;
    // The cached 96x96 bitmap, path, rotation, stroke widths and colours match SleepIcon.swift.
    check(wic->CreateBitmap(96, 96, GUID_WICPixelFormat32bppPBGRA, WICBitmapCacheOnLoad, &sleepArtwork),
          "Sleep artwork bitmap");
    Com<ID2D1RenderTarget> canvas;
    auto properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_SOFTWARE,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96);
    check(d2dFactory->CreateWicBitmapRenderTarget(sleepArtwork.Get(), properties, &canvas),
          "Sleep artwork canvas");
    Com<ID2D1PathGeometry> path;
    check(d2dFactory->CreatePathGeometry(&path), "Sleep artwork path");
    Com<ID2D1GeometrySink> sink;
    check(path->Open(&sink), "Sleep artwork geometry");
    sink->BeginFigure(D2D1::Point2F(-5.4f, 5), D2D1_FIGURE_BEGIN_HOLLOW);
    sink->AddLine(D2D1::Point2F(5, 5));
    sink->AddQuadraticBezier(
        D2D1::QuadraticBezierSegment(D2D1::Point2F(6.2f, 5), D2D1::Point2F(5.25f, 3.95f)));
    sink->AddLine(D2D1::Point2F(-5.6f, -4.15f));
    sink->AddQuadraticBezier(
        D2D1::QuadraticBezierSegment(D2D1::Point2F(-6.8f, -5.2f), D2D1::Point2F(-5.15f, -5.2f)));
    sink->AddLine(D2D1::Point2F(5.55f, -5.2f));
    sink->EndFigure(D2D1_FIGURE_END_OPEN);
    check(sink->Close(), "Sleep artwork geometry close");
    D2D1_STROKE_STYLE_PROPERTIES stroke{};
    stroke.startCap = stroke.endCap = stroke.dashCap = D2D1_CAP_STYLE_ROUND;
    stroke.lineJoin = D2D1_LINE_JOIN_ROUND;
    stroke.miterLimit = 10;
    stroke.dashStyle = D2D1_DASH_STYLE_SOLID;
    Com<ID2D1StrokeStyle> rounded;
    check(d2dFactory->CreateStrokeStyle(stroke, nullptr, 0, &rounded), "Sleep artwork rounded stroke");
    Com<ID2D1SolidColorBrush> ink;
    check(canvas->CreateSolidColorBrush(D2D1::ColorF(1, .96f, .91f, 1), &ink), "Sleep artwork brush");
    float c = std::cos(pi / 15), s = std::sin(pi / 15);
    // Convert Core Graphics' upward Y axis into Direct2D's downward Y axis.
    canvas->BeginDraw();
    canvas->Clear(D2D1::ColorF(0, 0, 0, 0));
    canvas->SetTransform(D2D1::Matrix3x2F(4 * c, -4 * s, -4 * s, -4 * c, 48, 48));
    canvas->DrawGeometry(path.Get(), ink.Get(), 7.1f, rounded.Get());
    ink->SetColor(D2D1::ColorF(.62f, .46f, .79f, 1));
    canvas->DrawGeometry(path.Get(), ink.Get(), 4.8f, rounded.Get());
    ink->SetColor(D2D1::ColorF(.88f, .77f, .97f, .86f));
    canvas->DrawLine(D2D1::Point2F(-5.5f, 6.25f), D2D1::Point2F(.75f, 6.25f), ink.Get(), 1.05f,
                     rounded.Get());
    check(canvas->EndDraw(), "Render sleep artwork");
return sleepArtwork;
}

int wmain(int argc,wchar_t**argv){try{if(argc!=2)return 2;check(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED),"COM");Com<IWICImagingFactory>wic;check(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&wic)),"WIC");Com<ID2D1Factory>factory;check(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,factory.GetAddressOf()),"D2D");auto bitmap=makeArtwork(wic.Get(),factory.Get());Com<IWICStream>stream;check(wic->CreateStream(&stream),"Stream");check(stream->InitializeFromFilename(argv[1],GENERIC_WRITE),"File");Com<IWICBitmapEncoder>encoder;check(wic->CreateEncoder(GUID_ContainerFormatPng,nullptr,&encoder),"Encoder");check(encoder->Initialize(stream.Get(),WICBitmapEncoderNoCache),"Encoder init");Com<IWICBitmapFrameEncode>frame;check(encoder->CreateNewFrame(&frame,nullptr),"Frame");check(frame->Initialize(nullptr),"Frame init");check(frame->SetSize(96,96),"Size");WICPixelFormatGUID format=GUID_WICPixelFormat32bppBGRA;check(frame->SetPixelFormat(&format),"Format");check(frame->WriteSource(bitmap.Get(),nullptr),"Pixels");check(frame->Commit(),"Frame commit");check(encoder->Commit(),"PNG commit");return 0;}catch(const std::exception&e){std::cerr<<e.what();return 1;}}

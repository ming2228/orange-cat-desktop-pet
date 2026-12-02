#pragma once
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <wrl/client.h>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>
#include <map>
#include <set>
#include <stdexcept>
#include "../vendor/json.hpp"
#include "math.hpp"

namespace cat {
namespace fs = std::filesystem;
using json = nlohmann::json;
template <class T> using Com = Microsoft::WRL::ComPtr<T>;
inline void check(HRESULT hr, const char *what) {
    if (FAILED(hr))
        throw std::runtime_error(std::string(what) + " (HRESULT " +
                                 std::to_string(static_cast<unsigned long>(hr)) + ")");
}
inline std::wstring wide(const std::string &s) {
    if (s.empty())
        return {};
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(), int(s.size()), nullptr, 0);
    if (!n)
        throw std::runtime_error("Invalid UTF-8");
    std::wstring r(n, 0);
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(), int(s.size()), r.data(), n);
    return r;
}
inline std::string utf8(const std::wstring &s) {
    if (s.empty())
        return {};
    int n = WideCharToMultiByte(CP_UTF8, 0, s.data(), int(s.size()), nullptr, 0, nullptr, nullptr);
    std::string r(n, 0);
    WideCharToMultiByte(CP_UTF8, 0, s.data(), int(s.size()), r.data(), n, nullptr, nullptr);
    return r;
}
inline std::vector<uint8_t> bytes(const fs::path &p, size_t limit = 256 * 1024 * 1024) {
    std::ifstream f(p, std::ios::binary | std::ios::ate);
    if (!f)
        throw std::runtime_error("Cannot read " + utf8(p.wstring()));
    auto n = f.tellg();
    if (n <= 0 || uint64_t(n) > limit)
        throw std::runtime_error("Invalid file size");
    std::vector<uint8_t> b(static_cast<size_t>(n));
    f.seekg(0);
    if (!f.read(reinterpret_cast<char *>(b.data()), n))
        throw std::runtime_error("Incomplete file");
    return b;
}
inline json readJson(const fs::path &p, size_t limit = 1024 * 1024) {
    auto b = bytes(p, limit);
    return json::parse(b);
}
inline double now() {
    static LARGE_INTEGER frequency = []() {
        LARGE_INTEGER v;
        QueryPerformanceFrequency(&v);
        return v;
    }();
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return double(t.QuadPart) / frequency.QuadPart;
}
inline fs::path executableDir() {
    std::vector<wchar_t> b(32768);
    DWORD n = GetModuleFileNameW(nullptr, b.data(), DWORD(b.size()));
    if (!n || n == b.size())
        throw std::runtime_error("Executable path unavailable");
    return fs::path(std::wstring(b.data(), n)).parent_path();
}
} // namespace cat

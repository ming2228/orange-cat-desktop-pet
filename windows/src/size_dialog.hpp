#pragma once
#include "common.hpp"
#include <optional>
namespace cat {
inline std::optional<int> parsePetWidth(std::wstring value) {
    auto first = value.find_first_not_of(L" \r\n\t"), last = value.find_last_not_of(L" \r\n\t");
    value = first == value.npos ? L"" : value.substr(first, last - first + 1);
    if (!value.empty() && value.front() == L'+')
        value.erase(value.begin());
    if (value.empty() ||
        !std::all_of(value.begin(), value.end(), [](wchar_t c) { return c >= L'0' && c <= L'9'; }))
        return {};
    try {
        int width = std::stoi(value);
        if (width >= 160 && width <= 1200)
            return width;
    } catch (...) {
    }
    return {};
}
struct DialogScreen;
std::optional<int> showSizeDialog(HWND owner, int width, const std::string &language, const DialogScreen &);
} // namespace cat

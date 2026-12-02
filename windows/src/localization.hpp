#pragma once
#include "common.hpp"
namespace cat {
inline std::string resolvedLanguage(const std::string &choice) {
    if (choice != "system")
        return choice;
    ULONG count = 0, length = 0;
    GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &count, nullptr, &length);
    std::vector<wchar_t> names(length ? length : 1);
    if (length && GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &count, names.data(), &length)) {
        for (auto p = names.data(); *p; p += wcslen(p) + 1) {
            std::wstring name = p;
            if (name.starts_with(L"en"))
                return "en";
            if (name.starts_with(L"zh"))
                return name.find(L"Hant") != name.npos || name.find(L"TW") != name.npos ||
                               name.find(L"HK") != name.npos || name.find(L"MO") != name.npos
                           ? "zh-Hant"
                           : "zh-Hans";
        }
    }
    return "en";
}
inline std::wstring localize(const std::wstring &key, const std::string &choice,
                             const std::wstring &fallback = {}) {
    static std::map<std::string, json> catalogs;
    const auto language = resolvedLanguage(choice);
    if (!catalogs.count(language))
        catalogs[language] = readJson(executableDir() / "resources" / "localizations" / (language + ".json"));
    const auto &catalog = catalogs.at(language);
    auto found = catalog.find(utf8(key));
    return found != catalog.end() ? wide(found->get<std::string>()) : fallback.empty() ? key : fallback;
}
inline std::wstring localizedFormat(const std::wstring &key, const std::string &language,
                                    std::initializer_list<std::wstring> values) {
    auto result = localize(key, language);
    size_t cursor = 0;
    for (auto &value : values) {
        size_t a = result.find(L"%@", cursor), b = result.find(L"%ld", cursor), index = std::min(a, b);
        if (index == result.npos)
            break;
        size_t length = index == b ? 3 : 2;
        result.replace(index, length, value);
        cursor = index + value.size();
    }
    return result;
}
} // namespace cat

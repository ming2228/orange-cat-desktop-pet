#pragma once
#include "renderer.hpp"
#include "platform.hpp"
#include <functional>
namespace cat {
inline constexpr char yellowDogModel[] = "yellow-dog";
fs::path modelPackagePath(const fs::path &library, const std::string &id);
void showModelPicker(HWND owner, const fs::path &library, const std::string &current,
                     const Settings &settings, const DialogScreen &screen,
                     std::function<void(const std::string &)> apply,
                     std::function<void()> pump);
}

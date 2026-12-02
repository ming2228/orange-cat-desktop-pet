#pragma once
#include "renderer.hpp"
#include "platform.hpp"
#include <functional>
namespace cat {
void showModelPicker(HWND owner, const fs::path &library, const std::string &current,
                     const Settings &settings, std::function<void(const std::string &)> apply,
                     std::function<void()> pump);
}

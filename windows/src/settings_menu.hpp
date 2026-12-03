#pragma once
#include "common.hpp"
#include <functional>

namespace cat {
UINT showSettingsMenu(HWND owner, POINT cursor, RECT workArea, UINT dismissCommand,
                      const std::function<HMENU()> &build, const std::function<void(UINT)> &select,
                      const std::function<void()> &drawFrame);
}

cmake_minimum_required(VERSION 3.24)
project(OrangeCatWindows VERSION 0.1.1 LANGUAGES CXX RC)
if(NOT WIN32)
  message(FATAL_ERROR "OrangeCatWindows requires Windows")
endif()
add_executable(OrangeCat WIN32
  src/main.cpp src/app.cpp src/platform.cpp src/motion.cpp src/renderer.cpp src/size_dialog.cpp src/settings_menu.cpp src/usage_guide.cpp
  src/external.cpp src/renderer_external.cpp src/renderer_effects.cpp src/model_picker.cpp app.rc)
target_compile_features(OrangeCat PRIVATE cxx_std_20)
target_include_directories(OrangeCat PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_compile_definitions(OrangeCat PRIVATE UNICODE _UNICODE NOMINMAX _WIN32_WINNT=0x0A00)
target_link_libraries(OrangeCat PRIVATE d3d11 dxgi dcomp d3dcompiler d2d1 dwrite windowscodecs
  dwmapi shell32 ole32 oleaut32 uuid comctl32 shlwapi propsys user32 gdi32 advapi32 winmm
  uiautomationcore wtsapi32)
if(MSVC)
  target_compile_options(OrangeCat PRIVATE /W4 /utf-8 /permissive-)
  set_property(TARGET OrangeCat PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
else()
  target_compile_options(OrangeCat PRIVATE -Wall -Wextra -Wno-misleading-indentation)
  target_link_options(OrangeCat PRIVATE -municode -static)
endif()
add_custom_command(TARGET OrangeCat POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/README.md" "${CMAKE_CURRENT_SOURCE_DIR}/PARITY.md" "${CMAKE_CURRENT_SOURCE_DIR}/VALIDATION.md" "$<TARGET_FILE_DIR:OrangeCat>"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_CURRENT_SOURCE_DIR}/../assets/ui" "$<TARGET_FILE_DIR:OrangeCat>/resources/ui"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_CURRENT_SOURCE_DIR}/assets/localizations" "$<TARGET_FILE_DIR:OrangeCat>/resources/localizations"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_CURRENT_SOURCE_DIR}/../assets/orange-cat" "$<TARGET_FILE_DIR:OrangeCat>/resources/orange-cat"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_CURRENT_SOURCE_DIR}/../assets/yellow-dog" "$<TARGET_FILE_DIR:OrangeCat>/resources/yellow-dog"
  COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/shaders/pet.hlsl" "$<TARGET_FILE_DIR:OrangeCat>/resources/pet.hlsl"
  COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/../assets/three-LICENSE.txt" "$<TARGET_FILE_DIR:OrangeCat>/resources/three-LICENSE.txt"
  COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/vendor/json-LICENSE.txt" "$<TARGET_FILE_DIR:OrangeCat>/resources/json-LICENSE.txt"
  COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/vendor/cgltf-LICENSE.txt" "$<TARGET_FILE_DIR:OrangeCat>/resources/cgltf-LICENSE.txt")

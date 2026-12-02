$ErrorActionPreference = 'Stop'
$compiler = Join-Path $PSScriptRoot '.tools\w64devkit\bin\g++.exe'
$build = Join-Path $PSScriptRoot 'build'
New-Item -ItemType Directory -Force $build | Out-Null
& $compiler -std=c++20 -O2 -static -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 ('-I' + (Join-Path $PSScriptRoot 'src')) (Join-Path $PSScriptRoot 'tests\core.cpp') (Join-Path $build 'motion.o') (Join-Path $build 'platform.o') (Join-Path $build 'external.o') -o (Join-Path $build 'core-tests.exe') -lole32 -loleaut32 -luuid -lshell32 -ldwmapi -lgdi32 -luser32 -luiautomationcore
if ($LASTEXITCODE -ne 0) { throw 'Test compilation failed.' }
& (Join-Path $build 'core-tests.exe') (Join-Path $PSScriptRoot '..\assets\orange-cat')
if ($LASTEXITCODE -ne 0) { throw 'Core tests failed.' }
& $compiler -std=c++20 -O2 -static -municode -mwindows -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 ('-I' + (Join-Path $PSScriptRoot 'src')) (Join-Path $PSScriptRoot 'tests\fixture.cpp') -o (Join-Path $build 'test-surface.exe') -lshell32 -lole32 -luuid -lgdi32 -luser32
if ($LASTEXITCODE -ne 0) { throw 'Test fixture compilation failed.' }
$output = Join-Path $PSScriptRoot ('test-output\smoke-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$example = Join-Path $PSScriptRoot '..\examples\cream-bunny-model'
$process = Start-Process -FilePath (Join-Path $PSScriptRoot 'dist\OrangeCat\OrangeCat.exe') -ArgumentList @('--smoke-test',('"' + $output + '"'),('"' + $example + '"')) -WindowStyle Hidden -Wait -PassThru
if ($process.ExitCode -ne 0) { Get-Content (Join-Path $output 'error.txt'); throw 'Rendering smoke test failed.' }
Get-Content (Join-Path $output 'result.json')
& $compiler -std=c++20 -O2 -static (Join-Path $PSScriptRoot 'tests\images.cpp') -o (Join-Path $build 'image-tests.exe') -lole32 -luuid -lwindowscodecs
if ($LASTEXITCODE -ne 0) { throw 'Image test compilation failed.' }
& (Join-Path $build 'image-tests.exe') $output
if ($LASTEXITCODE -ne 0) { throw 'Image validation failed.' }
& node (Join-Path $PSScriptRoot 'tests\menu-parity.mjs') $output
if ($LASTEXITCODE -ne 0) { throw 'Menu parity validation failed.' }
Write-Output "Screenshots: $output"

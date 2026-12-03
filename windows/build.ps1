param([switch]$Release)
$ErrorActionPreference = 'Stop'
$projectDir = $PSScriptRoot
$compiler = Join-Path $projectDir '.tools\w64devkit\bin\g++.exe'
if (-not (Test-Path -LiteralPath $compiler)) {
    $found = Get-Command g++ -ErrorAction SilentlyContinue
    if (-not $found) { throw 'Install w64devkit or run .\bootstrap.ps1 first.' }
    $compiler = $found.Source
}
$binDir = Split-Path $compiler
$buildDir = Join-Path $projectDir 'build'
$outputDir = Join-Path $projectDir 'dist\OrangeCat'
New-Item -ItemType Directory -Force $buildDir,$outputDir | Out-Null
$oldPath = $env:PATH
try {
    $env:PATH = "$binDir;$env:PATH"
    Push-Location $projectDir
    try {
        & (Join-Path $binDir 'windres.exe') app.rc -O coff -o (Join-Path $buildDir 'app.res')
        if ($LASTEXITCODE -ne 0) { throw 'Resource compilation failed.' }
        $flags = @('-std=c++20','-O2','-Wall','-Wextra','-Wno-misleading-indentation','-Wno-missing-field-initializers','-municode','-mwindows','-static','-DUNICODE','-D_UNICODE','-D_WIN32_WINNT=0x0A00','-Isrc','-Ivendor')
        if (-not $Release) { $flags += '-g' }
        $sources = @(Get-ChildItem (Join-Path $projectDir 'src') -Filter '*.cpp' | ForEach-Object FullName)
        $headers = @(Get-ChildItem (Join-Path $projectDir 'src') -Filter '*.hpp') + @(Get-ChildItem (Join-Path $projectDir 'vendor') -Filter '*.h*')
        $newestHeader = ($headers | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc
        $flagsFile = Join-Path $buildDir 'flags.txt'
        $flagsText = $flags -join ' '
        $changedFlags = -not (Test-Path $flagsFile) -or (Get-Content $flagsFile -Raw) -ne $flagsText
        $objects = @()
        foreach ($source in $sources) {
            $objectFile = Join-Path $buildDir (([IO.Path]::GetFileNameWithoutExtension($source)) + '.o')
            $sourceTime = (Get-Item $source).LastWriteTimeUtc
            if ($changedFlags -or -not (Test-Path $objectFile) -or (Get-Item $objectFile).LastWriteTimeUtc -lt $sourceTime -or (Get-Item $objectFile).LastWriteTimeUtc -lt $newestHeader) {
                & $compiler @flags -c $source -o $objectFile
                if ($LASTEXITCODE -ne 0) { throw "C++ compilation failed: $source" }
            }
            $objects += $objectFile
        }
        [IO.File]::WriteAllText($flagsFile,$flagsText)
        & $compiler @flags @objects (Join-Path $buildDir 'app.res') -o (Join-Path $outputDir 'OrangeCat.exe') -ld3d11 -ldxgi -ldcomp -ld3dcompiler -ld2d1 -ldwrite -lwindowscodecs -ldwmapi -lshell32 -lole32 -loleaut32 -luuid -lcomctl32 -lshlwapi -lpropsys -luser32 -lgdi32 -ladvapi32 -lwinmm -luiautomationcore -lwtsapi32
        if ($LASTEXITCODE -ne 0) { throw 'C++ compilation failed.' }
        if ($Release) {
            & (Join-Path $binDir 'strip.exe') --strip-debug (Join-Path $outputDir 'OrangeCat.exe')
            if ($LASTEXITCODE -ne 0) { throw 'Stripping debug information failed.' }
        }
        $resourceDir = Join-Path $outputDir 'resources'
        New-Item -ItemType Directory -Force $resourceDir | Out-Null
        Copy-Item (Join-Path $projectDir '..\assets\orange-cat') $resourceDir -Recurse -Force
        Copy-Item (Join-Path $projectDir '..\assets\yellow-dog') $resourceDir -Recurse -Force
        Copy-Item (Join-Path $projectDir '..\assets\ui') $resourceDir -Recurse -Force
        Copy-Item (Join-Path $projectDir 'assets\localizations') $resourceDir -Recurse -Force
        Copy-Item (Join-Path $projectDir 'shaders\pet.hlsl') $resourceDir -Force
        Copy-Item (Join-Path $projectDir '..\assets\three-LICENSE.txt') $resourceDir -Force
        Copy-Item (Join-Path $projectDir 'vendor\*-LICENSE*') $resourceDir -Force
        foreach ($document in @('README.md','PARITY.md','VALIDATION.md')) { Copy-Item (Join-Path $projectDir $document) $outputDir -Force }
        Write-Output (Join-Path $outputDir 'OrangeCat.exe')
    } finally { Pop-Location }
} finally { $env:PATH = $oldPath }

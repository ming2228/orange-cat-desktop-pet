$ErrorActionPreference = 'Stop'
$toolsDir = Join-Path $PSScriptRoot '.tools'
if (Test-Path (Join-Path $toolsDir 'w64devkit\bin\g++.exe')) { Write-Output 'w64devkit is already available.'; exit 0 }
New-Item -ItemType Directory -Force $toolsDir | Out-Null
$archive = Join-Path $toolsDir 'w64devkit.exe'
Invoke-WebRequest 'https://github.com/skeeto/w64devkit/releases/download/v2.11.0/w64devkit-x64-2.11.0.7z.exe' -OutFile $archive
# The upstream archive is a self-extracting 7-Zip executable. Extract into this project only.
$process = Start-Process -FilePath $archive -ArgumentList @('-y',"-o`"$toolsDir`"") -WindowStyle Hidden -Wait -PassThru
if ($process.ExitCode -ne 0) { throw 'Toolchain extraction failed.' }
if (-not (Test-Path (Join-Path $toolsDir 'w64devkit\bin\g++.exe'))) { throw 'Toolchain was not extracted.' }
Write-Output 'w64devkit 2.11.0 is ready.'

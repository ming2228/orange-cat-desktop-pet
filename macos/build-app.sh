#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root_dir=$(dirname -- "$project_dir")
build_dir="$project_dir/.build"
app_name="猫咪键盘.app"
output="$build_dir/$app_name"
signing_identity=${ORANGE_CAT_SIGNING_IDENTITY:-}
bundler="$root_dir/node_modules/.bin/esbuild"

if [ ! -x "$bundler" ]; then
  printf '%s\n' '找不到模型动作脚本的打包工具。请在项目根目录先运行 npm ci。' >&2
  exit 1
fi

if [ -z "$signing_identity" ]; then
  . "$root_dir/scripts/macos-local-signing.sh"
  orange_cat_require_local_identity
fi

mkdir -p "$build_dir"
export CLANG_MODULE_CACHE_PATH="$build_dir/clang-module-cache"
swift build --package-path "$project_dir" --configuration release "$@"
bin_dir=$(swift build --package-path "$project_dir" --configuration release "$@" --show-bin-path)

staging=$(mktemp -d "$build_dir/bundle.XXXXXX")
publishing=false
cleanup() {
  if [ "$publishing" = true ]; then
    printf '%s\n' "保留中断发布的暂存目录：$staging" >&2
  else
    rm -rf -- "$staging"
  fi
}
trap cleanup EXIT
app="$staging/$app_name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_dir/OrangeCat" "$app/Contents/MacOS/OrangeCat"
cp "$project_dir/Info.plist" "$app/Contents/Info.plist"
cp "$project_dir/Pet.metal" "$app/Contents/Resources/"
cp "$root_dir/assets/CatKeyboard.icns" "$app/Contents/Resources/"
cp -R "$project_dir"/Localizations/*.lproj "$app/Contents/Resources/"
cp -R "$root_dir/assets/orange-cat" "$app/Contents/Resources/"
cp -R "$root_dir/assets/yellow-dog" "$app/Contents/Resources/"
cp -R "$root_dir/assets/ui" "$app/Contents/Resources/"
cp "$root_dir/assets/three-LICENSE.txt" "$app/Contents/Resources/"
"$bundler" "$root_dir/scripts/native-model-rig.mjs" \
  --bundle --platform=neutral --format=iife --minify --log-level=warning \
  --outfile="$app/Contents/Resources/model-rig.js"
if [ -z "$signing_identity" ]; then
  orange_cat_sign_local_bundle "$app" local.orangecat.desktoppet.native
else
  /usr/bin/codesign --force --sign "$signing_identity" "$app"
  /usr/bin/codesign --verify --deep --strict "$app"
fi
publishing=true
/usr/bin/lockf -k "$build_dir/.publish.lock" swift -module-cache-path "$build_dir/swift-module-cache" \
  "$root_dir/scripts/publish-macos-app.swift" "$app" "$output"
publishing=false
printf '%s\n' "$output"

#!/bin/sh
set -eu

if [ "$#" -eq 0 ]; then
  profile=release
elif [ "$#" -eq 1 ] && [ "$1" = "--debug" ]; then
  profile=debug
else
  printf '%s\n' '用法：npm run build:macos:local [-- --debug]' >&2
  exit 1
fi

# Bind every build to the same certificate. A replacement with the same name is a different identity.
identity=1BBAA1EE5C7BF98FC46A17EF976272315086C7D9
identities=$(/usr/bin/security find-identity -v -p codesigning)
if ! printf '%s\n' "$identities" | /usr/bin/grep -Fq "$identity"; then
  printf '%s\n' '钥匙串里找不到此项目原有的本机签名证书和私钥，已停止打包。' >&2
  exit 1
fi

metadata=$(cd src-tauri && cargo metadata --format-version 1 --no-deps)
target_dir=$(printf '%s' "$metadata" | node -p 'JSON.parse(require("node:fs").readFileSync(0, "utf8")).target_directory')
bundle="$target_dir/$profile/bundle/macos/橘猫桌宠.app"
requirement="identifier \"local.orangecat.desktoppet\" and certificate leaf = H\"$identity\""

npm run tauri -- build --no-sign --bundles app "$@"
/usr/bin/codesign --force --options runtime --timestamp=none --sign "$identity" "-r=designated => $requirement" "$bundle"
/usr/bin/codesign --verify --deep --strict "-R=$requirement" "$bundle"
printf '本机签名已验证：%s\n' "$bundle"

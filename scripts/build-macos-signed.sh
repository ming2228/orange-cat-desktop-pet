#!/bin/sh
set -eu

identity=${APPLE_SIGNING_IDENTITY:-}
case "$identity" in
  'Developer ID Application: '*) ;;
  *)
    printf '%s\n' '请将 APPLE_SIGNING_IDENTITY 设为钥匙串中 Developer ID Application 签名身份的完整名称。' >&2
    exit 1
    ;;
esac

identities=$(/usr/bin/security find-identity -v -p codesigning)
if ! printf '%s\n' "$identities" | /usr/bin/grep -Fq -- "\"$identity\""; then
  printf '%s\n' '钥匙串里找不到该 Developer ID Application 签名身份，请确认已安装证书及匹配的私钥。' >&2
  exit 1
fi

exec npm run tauri -- build --bundles app

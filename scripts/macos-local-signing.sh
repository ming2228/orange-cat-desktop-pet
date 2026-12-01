# The existing desktop-pet certificate is pinned by fingerprint across builds.
orange_cat_local_fingerprint=1BBAA1EE5C7BF98FC46A17EF976272315086C7D9

orange_cat_require_local_identity() {
  if ! /usr/bin/security find-identity -v -p codesigning |
    /usr/bin/awk -v fingerprint="$orange_cat_local_fingerprint" '$2 == fingerprint { found = 1 } END { exit !found }'
  then
    printf '%s\n' '钥匙串里找不到桌宠原有的本机签名证书和对应私钥，已停止打包。' >&2
    return 1
  fi
}

orange_cat_sign_local_bundle() (
  bundle=$1
  application_id=$2
  requirement="identifier \"$application_id\" and certificate leaf = H\"$orange_cat_local_fingerprint\""

  /usr/bin/codesign --force --options runtime --timestamp=none --sign "$orange_cat_local_fingerprint" \
    "-r=designated => $requirement" "$bundle"
  /usr/bin/codesign --verify --deep --strict "-R=$requirement" "$bundle"
)

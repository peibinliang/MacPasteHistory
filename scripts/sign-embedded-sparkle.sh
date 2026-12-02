#!/usr/bin/env bash
# 使用当前构建的签名身份重新签名嵌入的 Sparkle.framework 辅助程序。
#
# 原因：Sparkle 通过 SwiftPM 嵌入时，Xcode 只对 framework 顶层执行 Code Sign On Copy，
# 其内部的 Autoupdate、Updater.app 和 XPC 服务仍保持 ad-hoc 签名，Apple 公证会拒绝。
# 顺序遵循 Sparkle 官方文档：先签内部辅助程序，再签 framework；应用本身由 Xcode
# 在所有构建阶段结束后最后签名。
#
# 仅在 Developer ID 签名构建（Release）中生效；Debug 的本机签名保持不变。
set -euo pipefail

case "${CODE_SIGN_IDENTITY:-}" in
    "Developer ID Application"*) ;;
    *)
        echo "Skipping Sparkle re-signing for identity: ${CODE_SIGN_IDENTITY:-none}"
        exit 0
        ;;
esac

signing_identity="${EXPANDED_CODE_SIGN_IDENTITY:-}"
if [[ -z "$signing_identity" ]]; then
    echo "error: EXPANDED_CODE_SIGN_IDENTITY is empty; cannot sign Sparkle helpers" >&2
    exit 1
fi

framework_path="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}/Sparkle.framework"
if [[ ! -d "$framework_path" ]]; then
    echo "error: Sparkle.framework not found at $framework_path" >&2
    exit 1
fi

version_path="$framework_path/Versions/B"

timestamp_flag="--timestamp"
case " ${OTHER_CODE_SIGN_FLAGS:-} " in
    *" --timestamp=none "*)
        timestamp_flag="--timestamp=none"
        ;;
esac

sign_component() {
    /usr/bin/codesign --force "$timestamp_flag" --options runtime --sign "$signing_identity" "$@"
}

sign_component "$version_path/XPCServices/Installer.xpc"
sign_component --preserve-metadata=entitlements "$version_path/XPCServices/Downloader.xpc"
sign_component "$version_path/Autoupdate"
sign_component "$version_path/Updater.app"
sign_component "$framework_path"

echo "Sparkle helpers re-signed with Developer ID identity"

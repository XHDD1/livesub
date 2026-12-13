#!/bin/bash
#
# 一键构建「未签名」IPA（必须在 macOS + Xcode 15/16 环境下运行）
# 用法： bash tools/make_unsigned_ipa.sh
#
set -euo pipefail

cd "$(dirname "$0")/.."

PROJECT="LiveSub.xcodeproj"
TARGET="LiveSub"
OUT_DIR="$(pwd)/build"
IPA_NAME="LiveSub-unsigned.ipa"

echo "==> 清理旧产物"
rm -rf "$OUT_DIR" Payload "$IPA_NAME"
mkdir -p "$OUT_DIR"

echo "==> 编译（不做代码签名）"
xcodebuild \
  -project "$PROJECT" \
  -target "$TARGET" \
  -configuration Release \
  -sdk iphoneos \
  CONFIGURATION_BUILD_DIR="$OUT_DIR" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  ONLY_ACTIVE_ARCH=NO \
  build

APP="$OUT_DIR/LiveSub.app"
if [ ! -d "$APP" ]; then
  echo "!! 没找到 $APP，编译可能失败"
  exit 1
fi

echo "==> 清掉可能残留的签名文件"
rm -rf "$APP/_CodeSignature" "$APP/embedded.mobileprovision"

echo "==> 打包 Payload"
mkdir -p Payload
cp -R "$APP" Payload/
zip -qry "$IPA_NAME" Payload
rm -rf Payload

echo ""
echo "✅ 完成：$(pwd)/$IPA_NAME"
echo "   体积：$(du -h "$IPA_NAME" | cut -f1)"
echo ""
echo "下一步：用 Sideloadly / 爱思助手 / AltStore，把自己的 Apple ID 签进去后安装到 iPhone。"

#!/bin/bash
# Build AudioScribe.ipa on Linux (aarch64) with kabiroberai swift-toolchain-linux + theos iPhoneOS16.5 SDK.
# Paths can be overridden with environment variables (see docs/BUILDING.md); the defaults are the original build host's.
set -e
export LD_LIBRARY_PATH=${TOOLCHAIN_LIBS:-/tmp/libs}
T=${TOOLCHAIN:-/tmp/tc/linux/iphone}; SDK=${IOS_SDK:-/tmp/sdk/sdks-master/iPhoneOS16.5.sdk}
LDID=${LDID:-/tmp/ldid}; export BUILD_DIR=${BUILD_DIR:-/tmp/build}
RT=$T/lib/clang/13.0.0/lib/darwin/libclang_rt.ios.a
# Google ML Kit Translate (on-device Arabic translation). Prebuilt static frameworks + its source-pod deps compiled
# into lib/libmlkdeps.a, and lib/stubs.o which supplies the objc_msgSend$selector stubs newer Xcode objects expect.
MLK=$(cd "$(dirname "$0")" && pwd)/Vendor/MLKit; MF=$MLK/Frameworks
MLKFLAGS="-F $MF -Xlinker -ObjC -Xlinker $MF/MLKitTranslate.framework/MLKitTranslate -Xlinker $MF/MLKitNaturalLanguage.framework/MLKitNaturalLanguage \
  -Xlinker $MF/MLKitCommon.framework/MLKitCommon -Xlinker $MLK/lib/libmlkdeps.a -Xlinker $MLK/lib/stubs.o -lc++ -lz -lsqlite3 -liconv \
  -framework LocalAuthentication -framework CoreTelephony -framework SystemConfiguration -framework Security"
cd "$(dirname "$0")"
B=$BUILD_DIR; rm -rf $B; mkdir -p $B/Payload/AudioScribe.app/PlugIns/AudioScribeWidget.appex
APP=$B/Payload/AudioScribe.app; EXT=$APP/PlugIns/AudioScribeWidget.appex
$T/bin/swiftc -target arm64-apple-ios16.1 -sdk $SDK -resource-dir $T/lib/swift -tools-directory $T/bin -O \
  -module-name AudioScribe -parse-as-library Sources/*.swift Shared/*.swift $MLKFLAGS -Xlinker $RT -o $APP/AudioScribe 2>&1 | grep -v "glibc not found" || true
test -f $APP/AudioScribe
$T/bin/swiftc -target arm64-apple-ios16.1 -sdk $SDK -resource-dir $T/lib/swift -tools-directory $T/bin -O \
  -application-extension -module-name AudioScribeWidget -parse-as-library Widget/*.swift Shared/*.swift \
  -Xlinker -e -Xlinker _NSExtensionMain -Xlinker $RT -framework WidgetKit -framework SwiftUI -o $EXT/AudioScribeWidget 2>&1 | grep -v "glibc not found" || true
test -f $EXT/AudioScribeWidget
echo BUILT
# Package (expects $BASE_IPA_DIR = an unzipped earlier AudioScribe IPA for icons/Info.plist base, and $DEMUCS_DIR = the HTDemucs model checkout)
python3 package.py
rm -rf $APP/MLKitTranslate_resource.bundle; cp -r $MF/MLKitTranslate.framework/MLKitTranslate_resource.bundle $APP/
ENT=$(pwd)/app.entitlements
cd $APP && $LDID -S$ENT PlugIns/AudioScribeWidget.appex/AudioScribeWidget && $LDID -S$ENT AudioScribe
cd $B && rm -f AudioScribe.ipa && zip -qr -9 AudioScribe.ipa Payload && ls -la AudioScribe.ipa

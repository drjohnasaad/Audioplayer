#!/bin/bash
# Compiles ML Kit's source-pod dependencies into libmlkdeps.a (see docs/BUILDING.md).
# Paths can be overridden with environment variables; the defaults are the original build host's.
export LD_LIBRARY_PATH=${TOOLCHAIN_LIBS:-/tmp/libs}
T=${TOOLCHAIN:-/tmp/tc/linux/iphone}/bin; SDK=${IOS_SDK:-/tmp/sdk/sdks-master/iPhoneOS16.5.sdk}
MLK_WORK=${MLK_WORK:-/tmp/mlk}
S=${MLK_SRC:-$MLK_WORK/src}; O=$MLK_WORK/obj; I=$MLK_WORK/inc
rm -rf $O $I; mkdir -p $O $I
fl(){ mkdir -p $I/$1; shift; for f in "$@"; do ln -sf $f $I/$(basename $(dirname $I/x))/ 2>/dev/null; done; }
lnk(){ d=$I/$1; mkdir -p $d; shift; find "$@" -name "*.h" -not -path "*Tests*" -not -path "*TestApp*" -exec ln -sf {} $d/ \; ; }
lnk GoogleUtilities $S/GU/GoogleUtilities $S/GU/third_party
lnk GoogleDataTransport $S/GDT/GoogleDataTransport/GDTCORLibrary/Public
lnk FBLPromises $S/Promises/Sources/FBLPromises/include
lnk PromisesObjC $S/Promises/Sources/FBLPromises/include
lnk nanopb $S/nanopb/pb.h $S/nanopb/pb_common.h $S/nanopb/pb_encode.h $S/nanopb/pb_decode.h
lnk GTMSessionFetcher $S/GTMSessionFetcher/Sources/Core
lnk GoogleToolboxForMac $S/GTM/GTMDefines.h $S/GTM/Foundation $S/GTM/DebugUtils
lnk GoogleUtilitiesComponents $S/fb/GoogleUtilitiesComponents/Sources
lnk SSZipArchive $S/SSZipArchive/SSZipArchive
CF="-target arm64-apple-ios15.0 -isysroot $SDK -O2 -fmodules -I$I -I$S/GU -I$S/GDT -I$S/nanopb -I$S/GTM -I$S/GTM/Foundation -I$S/GTM/DebugUtils -I$I/GoogleUtilities -I$I/FBLPromises -I$I/GTMSessionFetcher -I$I/GoogleUtilitiesComponents -I$S/SSZipArchive/SSZipArchive -I$S/SSZipArchive/SSZipArchive/minizip -DPB_FIELD_32BIT=1 -DPB_NO_PACKED_STRUCTS=1 -DPB_ENABLE_MALLOC=1 -DGDTCOR_VERSION=9.4.1 -DHAVE_ARC4RANDOM_BUF -DHAVE_INTTYPES_H -DHAVE_PKCRYPT -DHAVE_STDINT_H -DHAVE_WZAES -DHAVE_ZLIB -DZLIB_COMPAT -Wno-everything"
fail=0
cc(){ arc=$1; f=$2; o=$O/$(echo $f | md5sum | cut -c1-8)_$(basename $f).o
  $T/clang $CF $arc -c "$f" -o $o 2>>$O/err.log || { echo "FAIL $f"; fail=1; }; }
ARC=-fobjc-arc; NOARC=-fno-objc-arc
for f in $(find $S/GU/GoogleUtilities/{Environment,Logger,UserDefaults} $S/GU/third_party/IsAppEncrypted -name "*.m"); do cc $ARC $f & done; wait
for f in $(find $S/GDT/GoogleDataTransport/GDTCORLibrary $S/GDT/GoogleDataTransport/GDTCCTLibrary -name "*.m" -o -name "*.c" | grep -v Test); do cc $ARC $f & done; wait
for f in $S/nanopb/pb_common.c $S/nanopb/pb_encode.c $S/nanopb/pb_decode.c; do cc "" $f & done; wait
for f in $(find $S/Promises/Sources/FBLPromises -name "*.m"); do cc $ARC $f & done; wait
for f in $(find $S/GTMSessionFetcher/Sources/Core -name "*.m"); do cc $ARC $f & done; wait
cc $NOARC $S/GTM/Foundation/GTMLogger.m & cc $ARC "$S/GTM/Foundation/GTMNSData+zlib.m" & cc $ARC "$S/GTM/Foundation/GTMNSDictionary+URLArguments.m" & cc $NOARC "$S/GTM/Foundation/GTMNSString+URLArguments.m" & cc $NOARC $S/GTM/Foundation/GTMStringEncoding.m & cc $NOARC $S/GTM/DebugUtils/GTMDebugSelectorValidation.m & wait
for f in $(find $S/fb/GoogleUtilitiesComponents/Sources -name "*.m"); do cc $ARC $f & done; wait
for f in $S/SSZipArchive/SSZipArchive/*.m $S/SSZipArchive/SSZipArchive/minizip/*.c; do cc $ARC "$f" & done; wait
ls $O/*.o | wc -l
rm -f $MLK_WORK/libmlkdeps.a; $T/ar rcs $MLK_WORK/libmlkdeps.a $O/*.o && ls -la $MLK_WORK/libmlkdeps.a

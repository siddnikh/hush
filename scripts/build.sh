#!/bin/sh
# Builds universal (arm64 + x86_64) binaries with plain swiftc into dist/.
# SwiftPM is avoided on purpose: several Command Line Tools releases ship a
# PackageDescription that does not link against the bundled compiler.
set -eu
cd "$(dirname "$0")/.."
MIN_MACOS=13.0
OUT=dist
mkdir -p "$OUT/obj"

EXTRA=""
# Some CLT installs ship both module.modulemap and bridging.modulemap defining
# SwiftBridging, which breaks every Foundation import. Mask the duplicate.
INC=/Library/Developer/CommandLineTools/usr/include/swift
if [ -f "$INC/module.modulemap" ] && [ -f "$INC/bridging.modulemap" ] \
   && grep -q SwiftBridging "$INC/module.modulemap" 2>/dev/null; then
  : > "$OUT/obj/empty.modulemap"
  cat > "$OUT/obj/overlay.yaml" <<YAML
{ "version": 0, "case-sensitive": false, "roots": [ { "type": "directory", "name": "$INC", "contents": [ { "type": "file", "name": "bridging.modulemap", "external-contents": "$PWD/$OUT/obj/empty.modulemap" } ] } ] }
YAML
  EXTRA="-vfsoverlay $OUT/obj/overlay.yaml -Xcc -ivfsoverlay -Xcc $OUT/obj/overlay.yaml"
fi

ARCHS="${ARCHS:-arm64 x86_64}"

build() { # name, sources...
  name=$1; shift
  slices=""
  for arch in $ARCHS; do
    # shellcheck disable=SC2086
    swiftc -O $EXTRA -target "$arch-apple-macos$MIN_MACOS" -module-name "$name" \
      "$@" -o "$OUT/obj/$name-$arch"
    slices="$slices $OUT/obj/$name-$arch"
  done
  # shellcheck disable=SC2086
  lipo -create $slices -output "$OUT/$name"
}

CORE=$(find Sources/HushCore -name '*.swift')
# shellcheck disable=SC2046,SC2086
build hush $CORE $(find Sources/hush -name '*.swift')
# shellcheck disable=SC2046,SC2086
build HushBar $CORE $(find Sources/HushBar -name '*.swift')
echo "built: $OUT/hush $OUT/HushBar"

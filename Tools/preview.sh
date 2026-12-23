#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --target libwebp
bin=$(swift build --show-bin-path)
if [[ -f "$bin/libwebp.o" ]]; then
  webp=( -Xcc "-fmodule-map-file=$PWD/.build/out/Intermediates.noindex/GeneratedModuleMaps/libwebp.modulemap" "$bin/libwebp.o" )
else
  webp=( -Xcc "-fmodule-map-file=$bin/libwebp.build/module.modulemap" )
  while IFS= read -r -d '' object; do webp+=("$object"); done < <(find "$bin/libwebp.build" -name '*.o' -print0)
fi
sources=()
for source in Sources/ClipRoll/*.swift; do
  [[ "$source" == Sources/ClipRoll/ClipRoll.swift ]] || sources+=("$source")
done
swiftc -swift-version 6 -target "$(uname -m)-apple-macos26.0" -parse-as-library \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Tools/Info.plist \
  "${webp[@]}" "${sources[@]}" Tools/Preview.swift -o .build/preview
.build/preview

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

case "${1:-app}" in
  test)
    plugin_dir="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
    flags=()
    if [[ -d "$plugin_dir" ]]; then
      flags=(-Xswiftc -plugin-path -Xswiftc "$plugin_dir")
    fi
    exec swift test --disable-xctest ${flags[@]+"${flags[@]}"}
    ;;
  app|install) ;;
  *) printf 'usage: bash build.sh [app|test|install]\n' >&2; exit 1 ;;
esac

# CLIPROLL_ARCHS="arm64 x86_64" builds a universal binary; the default is this Mac's architecture.
read -r -a archs <<< "${CLIPROLL_ARCHS:-$(uname -m)}"
bins=()
for arch in "${archs[@]}"; do
  swift build -c release --triple "$arch-apple-macosx26.0"
  # Some SwiftPM build systems share one product path across triples: copy before the next build.
  cp "$(swift build -c release --triple "$arch-apple-macosx26.0" --show-bin-path)/ClipRoll" ".build/ClipRoll-$arch"
  bins+=(".build/ClipRoll-$arch")
done
app="$PWD/dist/ClipRoll.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/ClipRoll.iconset
lipo -create "${bins[@]}" -output "$app/Contents/MacOS/ClipRoll"
cp Tools/Info.plist "$app/Contents/Info.plist"
webp=.build/checkouts/libwebp-Xcode
# SwiftPM checkouts are read-only. Don't carry those modes into a reusable build directory.
install -m 0644 "$webp/LICENSE" "$app/Contents/Resources/libwebp-Xcode-LICENSE.txt"
install -m 0644 "$webp/libwebp/COPYING" "$app/Contents/Resources/libwebp-LICENSE.txt"
install -m 0644 "$webp/libwebp/PATENTS" "$app/Contents/Resources/libwebp-PATENTS.txt"
swiftc -parse-as-library Sources/ClipRoll/Artwork.swift Tools/DrawIcon.swift -o .build/draw-icon
.build/draw-icon .build/ClipRoll.iconset
iconutil -c icns .build/ClipRoll.iconset -o "$app/Contents/Resources/ClipRoll.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --verbose "$app"
printf 'Built %s (%s)\n' "$app" "$(lipo -archs "$app/Contents/MacOS/ClipRoll")"

if [[ ${1:-app} == install ]]; then
  target="$HOME/Applications/ClipRoll.app"
  mkdir -p "$HOME/Applications"
  if [[ -e "$target" || -L "$target" ]]; then
    [[ ! -L "$target" && "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == local.cliproll.ClipboardManager ]] || {
      printf 'Not replacing an unrecognized application.\n' >&2; exit 1;
    }
    codesign --verify --strict "$target"
  fi
  stage=$(mktemp -d "$HOME/Applications/.ClipRoll-update.XXXXXXXX")
  ditto "$app" "$stage/ClipRoll.app"
  codesign --verify --strict "$stage/ClipRoll.app"
  if [[ -d "$target" ]]; then
    # Swap whole bundles. Never overwrite the executable mapped by a running session.
    previous=$(mktemp -d "$PWD/.build/previous.XXXXXXXX")
    swift -e 'import Darwin; if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) != 0 { perror("App swap"); exit(1) }' "$stage/ClipRoll.app" "$target"
    mv "$stage/ClipRoll.app" "$previous/ClipRoll-backup"
  else
    mv "$stage/ClipRoll.app" "$target"
  fi
  rmdir "$stage"
  codesign --verify --strict --verbose "$target"
  cmp "$app/Contents/MacOS/ClipRoll" "$target/Contents/MacOS/ClipRoll"
  printf 'Installed ClipRoll %s\n' "$(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist")"
  "$target/Contents/MacOS/ClipRoll" --launch-at-login status
  if [[ -n ${previous:-} ]]; then
    "$target/Contents/MacOS/ClipRoll" --activate-update
  fi
fi

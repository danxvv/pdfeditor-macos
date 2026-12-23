#!/bin/sh
# Download the PDFium build this app is written against (the same one the Windows version
# uses, chromium/8125), check it, and put it in vendor/pdfium. Safe to run again.
set -eu

release="chromium%2F8125"
archive="pdfium-mac-arm64.tgz"
sha256="4939bd935ac83ddc09a3a4f038bc43a19cea1660316a3667f26cb07a070e139d"
url="https://github.com/bblanchon/pdfium-binaries/releases/download/$release/$archive"

root=$(cd "$(dirname "$0")/.." && pwd -P)
dest="$root/vendor/pdfium"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pdfium.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

curl -fsSL -o "$tmp/$archive" "$url"
echo "$sha256  $tmp/$archive" | shasum -a 256 -c - >/dev/null || {
    echo "checksum mismatch for $archive" >&2
    exit 1
}
mkdir "$tmp/x"
tar -xzf "$tmp/$archive" -C "$tmp/x"

mkdir -p "$dest/licenses"
cp "$tmp/x/licenses/"* "$dest/licenses/"
cp "$tmp/x/lib/libpdfium.dylib" "$dest/libpdfium.dylib"
cp "$tmp/x/LICENSE" "$dest/LICENSE-pdfium.txt"
cp "$tmp/x/VERSION" "$dest/VERSION"

# Programs look for a library under its install name. The archive's is "./libpdfium.dylib",
# which only works from one folder, so record the full path here: that is what development
# and test builds load. tools/bundle.sh points the finished app at its own copy instead.
# Run this script again after moving the project.
install_name_tool -id "$dest/libpdfium.dylib" "$dest/libpdfium.dylib" 2>/dev/null
# Changing the file broke its signature, and arm64 refuses unsigned code.
codesign --force --sign - "$dest/libpdfium.dylib" 2>/dev/null
echo "PDFium is in $dest"

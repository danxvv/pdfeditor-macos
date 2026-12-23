#!/bin/sh
# Build the release app: "build/PDF Editor.app", with its own copy of PDFium. Signed ad hoc,
# which is enough for this Mac; to give it to others, sign it with a Developer ID
# (SIGN_AS="Developer ID Application: ...") and notarize it.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$root"
version="0.1.0"
app="build/PDF Editor.app"
library="vendor/pdfium/libpdfium.dylib"

[ -f "$library" ] || tools/fetch-pdfium.sh
mkdir -p build
blood build -o build/pdf_editor

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources/licenses"
cp build/pdf_editor "$app/Contents/MacOS/pdf_editor"
cp "$library" "$app/Contents/Frameworks/libpdfium.dylib"
cp vendor/pdfium/LICENSE-pdfium.txt vendor/pdfium/licenses/* "$app/Contents/Resources/licenses/"

# Make the program load the library that's inside the app.
linked=$(otool -D "$library" | tail -1)
install_name_tool -id "@rpath/libpdfium.dylib" "$app/Contents/Frameworks/libpdfium.dylib" 2>/dev/null
install_name_tool -change "$linked" "@executable_path/../Frameworks/libpdfium.dylib" "$app/Contents/MacOS/pdf_editor" 2>/dev/null
if otool -L "$app/Contents/MacOS/pdf_editor" | grep -q "$root"; then
    echo "the app still loads files from $root" >&2
    exit 1
fi

# The icon, in every size macOS asks for.
icons="build/icon.iconset"
rm -rf "$icons"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    double=$((size * 2))
    sips -s format png -z $size $size resources/icon.svg --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -s format png -z $double $double resources/icon.svg --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/icon.icns"
rm -rf "$icons"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>PDF Editor</string>
    <key>CFBundleDisplayName</key><string>PDF Editor</string>
    <key>CFBundleIdentifier</key><string>local.pdfeditor</string>
    <key>CFBundleExecutable</key><string>pdf_editor</string>
    <key>CFBundleIconFile</key><string>icon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>PDF document</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key><array><string>com.adobe.pdf</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"

sign_as=${SIGN_AS:--}
codesign --force --sign "$sign_as" "$app/Contents/Frameworks/libpdfium.dylib" 2>/dev/null
codesign --force --sign "$sign_as" "$app" 2>/dev/null
codesign --verify --deep --strict "$app"
echo "Built $app"

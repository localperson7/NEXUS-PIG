#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="${1:-1.1.0}"
BUNDLE_DIR="$ROOT_DIR/build/linux/x64/release/bundle"
APPDIR="$ROOT_DIR/build/linux/AppDir"
DIST_DIR="$ROOT_DIR/dist"
OUT_APPIMAGE="$DIST_DIR/NEXUS-PIG-${VERSION}-linux-x86_64.AppImage"

if [ ! -x "$BUNDLE_DIR/nexus_pig" ]; then
  echo "Missing release bundle at $BUNDLE_DIR. Run: flutter build linux --release" >&2
  exit 1
fi

APPIMAGETOOL="${APPIMAGETOOL:-}"
if [ -z "$APPIMAGETOOL" ]; then
  if command -v appimagetool >/dev/null 2>&1; then
    APPIMAGETOOL="$(command -v appimagetool)"
  elif [ -x "$HOME/.local/bin/appimagetool" ]; then
    APPIMAGETOOL="$HOME/.local/bin/appimagetool"
  else
    echo "appimagetool not found in PATH or ~/.local/bin/appimagetool" >&2
    exit 1
  fi
fi

rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$DIST_DIR"

cp -a "$BUNDLE_DIR/nexus_pig" "$APPDIR/usr/bin/nexus_pig"
cp -a "$BUNDLE_DIR/lib" "$APPDIR/usr/bin/lib"
cp -a "$BUNDLE_DIR/data" "$APPDIR/usr/bin/data"
chmod +x "$APPDIR/usr/bin/nexus_pig"

cat > "$APPDIR/AppRun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "${0}")")"
export LD_LIBRARY_PATH="${HERE}/usr/bin/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "${HERE}/usr/bin/nexus_pig" "$@"
EOF
chmod +x "$APPDIR/AppRun"

cp "$ROOT_DIR/packaging/linux/nexus_pig.desktop" "$APPDIR/nexus_pig.desktop"
ICON_SRC="$ROOT_DIR/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png"
if [ ! -f "$ICON_SRC" ]; then
  ICON_SRC="$ROOT_DIR/web/icons/Icon-512.png"
fi
cp "$ICON_SRC" "$APPDIR/nexus_pig.png"
ln -sf nexus_pig.png "$APPDIR/.DirIcon"

ARCH=x86_64 "$APPIMAGETOOL" --appimage-extract-and-run "$APPDIR" "$OUT_APPIMAGE"
chmod +x "$OUT_APPIMAGE"

(cd "$DIST_DIR" && sha256sum "$(basename "$OUT_APPIMAGE")" > "$(basename "$OUT_APPIMAGE").sha256")
ls -lh "$OUT_APPIMAGE"
cat "$OUT_APPIMAGE.sha256"

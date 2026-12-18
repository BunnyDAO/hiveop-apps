#!/bin/sh
# Build HiveOp Computer Helper (ADR-0062) as one universal binary into
# helper/dist, where both `npm run dev` and electron-builder (mac.extraFiles
# → Contents/Helpers) take it. macOS only; signing happens with the app.
set -eu
cd "$(dirname "$0")/../helper"
[ "$(uname)" = Darwin ] || { echo "helper: macOS only, skipped"; exit 0; }
swift build -c release --arch arm64 --arch x86_64
mkdir -p dist
cp ".build/apple/Products/Release/HiveOp Computer Helper" "dist/HiveOp Computer Helper"
cp ".build/apple/Products/Release/HiveOp Listener" "dist/HiveOp Listener"
lipo -info "dist/HiveOp Computer Helper"
lipo -info "dist/HiveOp Listener"

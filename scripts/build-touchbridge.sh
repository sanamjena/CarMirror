#!/bin/bash
#
#  build-touchbridge.sh
#  CarMirror
#
#  Developer: Sanam Jena
#  Date: 30 November 2026
#
#  Purpose:
#  Builds TouchBridge (Rust, TouchBridge/) as a static library for the iPhone into
#  TouchBridge/build/, for "Touch in the car". Then add this line to Config/Secrets.xcconfig:
#      #include? "TouchBridge.xcconfig"
#  Needs rustup with the aarch64-apple-ios target:
#      brew install rustup && rustup toolchain install stable --profile minimal --target aarch64-apple-ios
#  Adapted from DashMirror (MIT), see THIRD_PARTY_NOTICES.md.
#
set -euo pipefail
cd "$(dirname "$0")/../TouchBridge"

# Homebrew's rustup is keg-only: put it in front of any Homebrew rustc, for this script only.
if [ -x /opt/homebrew/opt/rustup/bin/rustup ]; then
    export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
fi
command -v rustup >/dev/null || { echo "rustup missing (see the top of this script)." >&2; exit 1; }
export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-stable}"
# Same minimum iOS as the app (project.yml).
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}"

rustup target add aarch64-apple-ios >/dev/null
cargo build --release --target aarch64-apple-ios
mkdir -p build
cp target/aarch64-apple-ios/release/libtouchbridge.a build/libtouchbridge.a
echo "Built: $(pwd)/build/libtouchbridge.a ($(du -h build/libtouchbridge.a | cut -f1))"

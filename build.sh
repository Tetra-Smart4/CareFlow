#!/usr/bin/env bash
set -e

if ! command -v flutter &> /dev/null; then
  if [ ! -d "flutter" ]; then
    git clone https://github.com/flutter/flutter.git -b stable --depth 1
  fi
  export PATH="$PATH:$(pwd)/flutter/bin"
fi

flutter config --enable-web
flutter pub get
flutter build web --release --base-href "/" --no-wasm-dry-run
flutter build web -t lib/main_admin.dart --release --base-href "/admin/" -o build/web/admin --no-wasm-dry-run

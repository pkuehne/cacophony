#!/usr/bin/env bash
# Installs the pinned Flutter from its official repository.
set -euo pipefail
dir="$RUNNER_TEMP/flutter"
[ -x "$dir/bin/flutter" ] || git clone --quiet --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$dir"
echo "$dir/bin" >> "$GITHUB_PATH"
"$dir/bin/flutter" config --no-analytics > /dev/null
"$dir/bin/flutter" --version
cd host_app
"$dir/bin/flutter" pub get
"$dir/bin/dart" run tool/bundle.dart

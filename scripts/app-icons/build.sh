#!/bin/bash
# Rebuilds Sources/AndrossCore/Resources/app-icons.jar from AppIcons.java.
# Needs only a Java runtime; the tools are fetched, pinned and checked here.
# The output is the same bytes every time, so a diff means the source changed.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/../../Sources/AndrossCore/Resources/app-icons.jar"
work="${1:-$(mktemp -d)}"
cd "$work"

fetch() { # file, sha256, url
  [ -f "$1" ] || curl -fsSL -o "$1" "$3"
  echo "$2  $1" | shasum -a 256 -c - >/dev/null || { echo "✗ $1 does not match its checksum"; exit 1; }
}
fetch ecj.jar 3f3b20eb897228435ed74d7f15de7a2ca637af3156a46e1000a61230bde70562 \
  https://repo1.maven.org/maven2/org/eclipse/jdt/ecj/3.47.0/ecj-3.47.0.jar
fetch r8.jar 1b6a1ae2e088c7821256c71e1e5df7b0d0b1e4ed397bede779bfe116754895ac \
  https://dl.google.com/dl/android/maven2/com/android/tools/r8/9.6.3/r8-9.6.3.jar
fetch platform.zip b8349ff89d0bc40d26c712dcc5eb36ee60f40e203d7589bd4599b9237e98329a \
  https://dl.google.com/android/repository/platform-34-ext12_r01.zip

unzip -o -q -j platform.zip '*/android.jar'
java -jar ecj.jar -8 -nowarn -bootclasspath android.jar -d classes "$here/AppIcons.java"
java -cp r8.jar com.android.tools.r8.D8 --release --min-api 26 --lib android.jar --output . classes/AppIcons.class
touch -t 202001010000 classes.dex
rm -f app-icons.jar
TZ=UTC zip -q -X app-icons.jar classes.dex
cp app-icons.jar "$out"
shasum -a 256 "$out"

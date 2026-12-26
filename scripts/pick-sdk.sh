#!/bin/bash
# Sourced, not run. `andross_pick_sdk` leaves SDKROOT naming an SDK that this
# Mac's Swift can build SwiftUI with, or says why there is none.
#
# Why this exists. From macOS 27 the SDK declares SwiftUI's @State and its
# kin as macros, and the compiler plugin that expands them comes with Xcode,
# not with the Command Line Tools. With the tools alone the default SDK
# cannot build a SwiftUI app; the older SDK the same tools carry can. Seen on
# macOS 27.3 with Command Line Tools 27.3: MacOSX27.3.sdk fails ("plugin for
# module 'SwiftUIMacros' not found"), MacOSX26.5.sdk builds.
#
# It asks the compiler, not a version number: a three-line SwiftUI view is
# type-checked, first as things are, then against each SDK of the selected
# developer folder, newest first. The first check on a Mac can take a minute
# while the compiler fills its caches; after that it is under a second.
#
# An SDKROOT that is already set is somebody's choice: it is checked, never
# replaced.

andross_pick_sdk() {
  local dir probe sdk developer
  dir="$(mktemp -d "${TMPDIR:-/tmp}/andross-sdk.XXXXXX")" || return 1
  probe="$dir/probe.swift"
  printf '%s\n' \
    'import SwiftUI' \
    'struct Probe: View {' \
    '    @State private var count = 0' \
    '    var body: some View { Text("\(count)") }' \
    '}' > "$probe"

  if swiftc -typecheck "$probe" >/dev/null 2>&1; then
    rm -f "$probe"; rmdir "$dir"
    return 0
  fi

  if [[ -n "${SDKROOT:-}" ]]; then
    echo "✗ SwiftUI does not build against SDKROOT=$SDKROOT with this Swift" >&2
    rm -f "$probe"; rmdir "$dir"
    return 1
  fi

  developer="$(xcode-select -p 2>/dev/null)"
  while IFS= read -r sdk; do
    # The versioned folders themselves, not the links that point at them.
    [[ -d "$sdk" && ! -L "$sdk" ]] || continue
    if swiftc -typecheck -sdk "$sdk" "$probe" >/dev/null 2>&1; then
      export SDKROOT="$sdk"
      echo "  • building against ${sdk##*/}: the default SDK needs a SwiftUI compiler plugin that only Xcode carries"
      rm -f "$probe"; rmdir "$dir"
      return 0
    fi
  done < <(ls -d "$developer"/SDKs/MacOSX[0-9]*.sdk 2>/dev/null | sort -rV)

  rm -f "$probe"; rmdir "$dir"
  echo "✗ SwiftUI does not build with this Swift against any SDK in $developer/SDKs" >&2
  echo "  Install Xcode and select it (sudo xcode-select -s /Applications/Xcode.app), or" >&2
  echo "  set SDKROOT to an SDK that carries what this compiler needs." >&2
  return 1
}

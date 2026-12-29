# 🤖 andross

A lightweight, native Android container for macOS on Apple Silicon (M1/M2/M3/M4).

andross gives you a clean Android phone that lives inside a Mac window — no
physical device required. Use it to run isolated accounts for any app that ties
one account to one device (LINE, messengers, games…), or to safely try out
`.apk` files. It deliberately skips the multi-gigabyte Android Studio install
and drives Google's official emulator engine directly through
`Hypervisor.framework`.

> **Status: v0.1.0 — early, GUI-only.** The app builds and runs; the
> identity lifecycle on an existing virtual phone (boot, sandboxes, install,
> clone, storage stats, uninstall an app) is exercised by an integration test.
> The in-window phone screen streams over scrcpy — hardware H.264, live touch,
> ~60fps on an Apple-silicon host — and the phone's audio streams with it
> (with a mute switch). Not yet signed/notarized for distribution.

---

## ✨ Features

* **Nothing to install first** — no Android Studio, no Homebrew, no Java.
  andross downloads Android from Google itself (about 2 GB, checked against
  Google's own checksums) the first time it is needed. A first phone needs about
  15 GB free to begin with, most of it room the emulator insists on having
  before a first start and then leaves unused. How much a phone can hold
  (8, 16 or 32 GB) is chosen when it is made.
* **Native acceleration** — the emulator runs on `Hypervisor.framework`,
  mapping straight onto the M-series silicon.
* **Profiles** — two copies of the same app, each with its own login, data and
  photos, both running at once. Android runs one extra profile beside the
  first, so a phone has two, and andross makes no third.
* **Android with Google Play** — the phones andross makes have the Play
  Store, so apps come from where their makers publish them. An `.apk` dropped
  on andross is installed too. An Android without Google is not something
  andross sets up; the code is open for whoever wants one.

---

## 🚀 Quick start

### 1. Build andross.app (no Xcode required)

```bash
./scripts/build-app.sh
```

This produces a double-clickable app at `/Applications/andross.app`. On first
launch macOS may warn it is unsigned — right-click → Open.

### 2. Do everything inside the app

* **Home** — your apps, grouped under the profile each belongs to once there is
  more than one. Click one to open it. The **+** beside a profile's name adds an
  app another profile already has, with its own login. On a Mac with no Android
  yet, home is where you start. Drop an `.apk` anywhere in the window to install.
  Closing the window leaves Android on, so notifications keep coming; click the
  Dock icon to get it back. Quitting andross (⌘Q) turns it off, properly shut
  down, and opening andross turns it on again.
* **Android** (dock) — Android's own screen; starts it if it is off.
* **Profiles** (dock) — add a profile, give any of them the name you know it
  by, or erase one.
* **Play Store** (dock) — get more apps. A phone that has no Play Store, made
  by an earlier andross or by hand, opens the store it has instead, or asks
  for an `.apk` file.
* **Typing** — the Mac's keyboard types into the phone. With an input method
  that composes (Chinese, Japanese), a text field opens over the phone's
  keyboard: compose there, Return sends it to the phone, Esc cancels. That text
  goes in over the phone's clipboard, so andross turns off Android's "pasted
  from your clipboard" notice ("Show clipboard access", among Android's privacy
  settings). With it off, Android is also silent when any other app reads the
  clipboard. It stays off until you turn it on in Android, and andross turns it
  off again the next time it shows the phone's screen and uses the clipboard.
* **Settings** (dock) — show the phone's notifications on the Mac, open andross at
  login, and see the
  space phones take. **Advanced** holds the rest: the phones themselves (add,
  start, shut down, delete), window preferences, installed Android versions,
  recent activity, and an uninstaller that removes what andross downloaded.

---

## 🛠 Development

```bash
./scripts/test.sh              # hermetic preflight + release build + unit tests
ANDROSS_IT_AVD=scratch ./scripts/test.sh integration
                               # boots that phone headless and walks the identity
                               # lifecycle — it creates and erases profiles, so
                               # name a throwaway phone (needs the SDK); with
                               # ANDROSS_IT_MAKE=1 a phone of that name is made
                               # first and moved to the Trash afterwards
./scripts/check-hermetic.sh    # build-prerequisite preflight (run on a new Mac)
./scripts/make-icon.sh         # regenerate the app icon (assets/andross.icns)
```

CI runs `./scripts/test.sh` on every push and pull request, then packages the
app with `./scripts/build-app.sh` and runs its `--verify-resources` self-check.

### Reproducible build on a fresh Apple-silicon Mac

andross builds from a clean checkout with **no Xcode and no Android Studio** —
only Apple's Command Line Tools. The build is reproducible because the single
external dependency (the [Signet](https://github.com/CVERInc/signet) design
system) is pinned to a fixed revision in `Package.resolved`; SwiftPM resolves
that exact commit rather than whatever `main` happens to be.

Prerequisites on a brand-new machine:

1. **Apple silicon (arm64).** The emulator runs on `Hypervisor.framework` and
   maps onto M-series silicon.
2. **Command Line Tools** — `xcode-select --install` (provides `swift`). Full
   Xcode is *not* required. On macOS 27 the tools' newest SDK cannot build a
   SwiftUI app without a compiler plugin that only Xcode carries; the scripts
   notice and build against the older SDK the same tools include. A bare
   `swift build` does not: run the scripts, or set `SDKROOT` yourself.
3. **Network, once.** The first build fetches the pinned Signet revision from
   GitHub into `.build/checkouts/`. After that the build is offline-capable.

Verify them before building:

```bash
./scripts/check-hermetic.sh    # exits non-zero if a prerequisite is missing
./scripts/build-app.sh         # → /Applications/andross.app
```

Android itself (Google's `emulator`, `platform-tools` and a system image) is
**not** a build dependency and is never baked into the build. The app downloads
it from Google the first time a phone is created, after showing Google's terms,
into `~/Library/Application Support/andross/Android`. A Mac where an earlier
version had Homebrew put it under `/opt/homebrew/share/android-commandlinetools`
keeps using that copy.

andross tells adb's background helper not to look at USB (`ADB_USB=0`): it uses
no phone on USB, and a helper that looks can make macOS ask whether "andross"
may "access files on a removable volume" (seen with a card reader on USB). So a
helper andross started does not list a phone plugged into USB. To use adb with
one: quit andross, run `adb kill-server` and then your own adb command (`adb
devices`), then open andross again, which uses the helper it finds. With
andross open, `adb kill-server` does not do it: andross runs adb every few
seconds and starts its own again.

---

## 📌 Honest boundaries

* Registering for services like LINE **still requires a phone number that can
  receive a verification code** — andross removes the need for an extra
  *handset*, not the phone number itself.
* A phone has two profiles. Earlier versions of andross made further ones,
  which took turns in front. This one makes none and does not list one that is
  already on a phone; nothing of it is removed, and the version that made it
  still opens it.
* LINE allows only one logged-in device per account. andross is for running
  **new/secondary** accounts, not for migrating an account off your existing
  phone.

---

## License

MIT © CVER Inc. See [LICENSE](LICENSE).

Vendors [scrcpy-server](https://github.com/Genymobile/scrcpy) (Apache License
2.0) to stream the embedded device screen — see
[Third-Party/scrcpy](Third-Party/scrcpy).

<div align="center">

  <img src="LOGO.png" width="128" alt="KBPulse icon" />

  <h1>KBPulse</h1>

  <p><b>Pulse the backlight on your Mac keyboard.</b></p>

  <p>
    Play animated light shows on the backlit keyboard of a MacBook.<br/>
    Menu-bar app, visual theme editor, typing reactions and hooks.
  </p>

  <p>
    <a href="https://github.com/wiggly-sheets/KBPulse/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/wiggly-sheets/KBPulse/ci.yml?branch=main&label=build" alt="Build status" /></a>
    <a href="https://github.com/wiggly-sheets/KBPulse/blob/main/LICENSE"><img src="https://img.shields.io/github/license/wiggly-sheets/KBPulse?color=blue" alt="License: MIT" /></a>
    <a href="https://github.com/wiggly-sheets/KBPulse/releases/latest"><img src="https://img.shields.io/github/v/release/wiggly-sheets/KBPulse?label=latest&color=red" alt="Latest release" /></a>
    <a href="https://github.com/wiggly-sheets/KBPulse/releases"><img src="https://img.shields.io/github/downloads/wiggly-sheets/KBPulse/total?label=downloads&color=orange" alt="Total downloads" /></a>
    <a href="https://github.com/wiggly-sheets/KBPulse/stargazers"><img src="https://img.shields.io/github/stars/wiggly-sheets/KBPulse?color=yellow" alt="GitHub stars" /></a>
  </p>

  <p>
    <a href="https://github.com/wiggly-sheets/KBPulse/releases/latest"><b>Download</b></a>
    &nbsp;·&nbsp;
    <a href="#installation">Install guide</a>
    &nbsp;·&nbsp;
    <a href="#build-from-source">Build from source</a>
    &nbsp;·&nbsp;
    <a href="#fork-and-attribution">Fork and attribution</a>
    &nbsp;·&nbsp;
    <a href="https://www.youtube.com/watch?v=0plJtiXuT0U">Demo</a>
  </p>

</div>

---

Your MacBook keyboard already has a backlight. KBPulse makes it a light show: a short animation on wake, a soft pulse when your agent finishes, a bump of light on every key you type.

Themes are plain JSON files, so one can be written by hand, edited in the app, exported and shared. KBPulse reads them with the same schema at every entry point: the editor, the import flow and the `kbpulse` CLI.

> [!NOTE]
> KBPulse drives the backlight through the private `CoreBrightness.framework`. That framework is not supported API and may change in a future macOS release. The app is ad-hoc signed and not notarized, so the first launch needs a right-click and **Open**.

---

## Features

### Theme library

- 23 bundled themes, reachable from **Themes → Add Theme → Browse Bundled Themes…**
- 13 animated themes, including Sunrise, Heartbeat, Sonar, Morse, Rain and Disco
- 10 typing-reactive themes, including Typewriter, Thunder, Neon and Deep Work
- Themes are seeded once on first launch and never recreated after a delete

### Theme editor

- Split view with a searchable theme sidebar and a live preview
- Drag to reorder, duplicate or insert an animation, with undo and redo
- Animation timeline strips, brightness sliders and inline validation
- Design / Reactions / Info sections for the whole document
- Import failures list every validation issue instead of the first one
- Changes are measured against a saved snapshot, so a load never shows a false dirty state

### Typing reactions and haptics

- Separate bumps for normal keys, Space, Enter and modifiers, with per-key decay curves
- Ambient blend and idle dim, so dense typing settles into a steady glow
- Optional trackpad haptics: a global switch, per-theme opt-in and an intensity control

### Hooks

- Map system events to effects: agent attention and exit, app launch, quit and frontmost, wake, download completion, screen lock and unlock, idle threshold, volume changes, music playback

### Menu bar and CLI

- Menu-bar app with a resizable Settings window
- An embedded `kbpulse` CLI that shares the app theme directory and schema

---

## Compatibility

KBPulse needs a MacBook with a backlit keyboard running macOS 15 or later. (The private `CoreBrightness.framework` it drives exists since macOS 10.13.)

The app is tested on a 2020 M1 MacBook Pro 13" with a Touch Bar. `CoreBrightness` is a high-level framework, so it is expected to work on every backlit MacBook regardless of hardware.

Trackpad haptics need a Force Touch trackpad: a 2015 or newer MacBook, or a Magic Trackpad 2 or newer. Haptics are off by default. Magic Trackpad support is unverified.

---

## Installation

### Install with Homebrew

```bash
brew install --cask wiggly-sheets/tap/kbpulse
```

`brew upgrade --cask kbpulse` updates it later and keeps your themes.

### Build and install from the command line

```sh
make run
```

`make run` builds the app and the embedded `kbpulse` CLI, signs the bundle ad-hoc, installs the slice of this machine into `/Applications` and launches it.

```sh
make test      # changelog check and the Xcode test suite
make verify    # both bundles, their embedded CLIs, version and signature
make app       # build/KBPulse-arm64.app and build/KBPulse-x86_64.app
```

KBPulse ships one bundle per architecture: `arm64` for Apple silicon and `x86_64` for Intel. `make app-arm` and `make app-intel` build one of them.

### Install a release

1. Download `KBPulse-<version>-arm64.dmg` or `KBPulse-<version>-x86_64.dmg` from the [releases page](https://github.com/wiggly-sheets/KBPulse/releases/latest)
2. Optionally check it against `checksums.txt`:

```sh
cd ~/Downloads
shasum -a 256 -c checksums.txt
```

3. Open the disk image and drag KBPulse to Applications
4. Right-click KBPulse and choose **Open** on the first launch, because the build is ad-hoc signed

---

## Build from source

### Requirements

- macOS with Xcode
- Xcode command-line tools

### Xcode

The private header files are already in the repository. Open `KBPulse.xcodeproj`, select the `kbpulse` scheme and press ⌘R.

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen); the generated project is committed so a clone builds without the tool. Run `make project` (`brew install xcodegen`) after changing the project structure.

### Command line

```sh
make build     # the app and the embedded CLI
make install   # copy the bundle of this machine into /Applications
```

You can also open the build products folder and copy the binary to a directory of your choice instead of using `make install`.

---

## Running the CLI

The embedded `kbpulse` CLI uses the same themes directory as the app: `~/Library/Application Support/KBPulse`.

```sh
$ kbpulse help
$ kbpulse list
$ kbpulse validate <file>
$ kbpulse set <profile>
$ kbpulse flash
$ kbpulse off
```

Run `kbpulse` with no command to animate `Yawn.json` directly.

The commands that touch the backlight talk to the running app, so start KBPulse first. An unknown profile is logged as a no-op; a missing app exits with status 1.

---

## Configuration

Configuration files (.json) live in `~/Library/Application Support/KBPulse`. Themes are seeded on first launch. Deleting a theme does not recreate it. Use the editor to create one, or install one from the bundled gallery. The animation array is not limited to two entries; add as many as you like.

A theme is a plain JSON document:

```json
{
  "Author" : "EthanRDoesMC",
  "Version" : "1.0.0",
  "Homepage" : "https:\/\/ethanrdoesmc.com\/",
  "Preview Image URL" : " ",
  "Animations" : [
    {
      "Description" : "Fades the keyboard to full brightness",
      "Name" : "Fade In",
      "Fade Duration" : 2500,
      "Brightness" : 1,
      "Delay" : 0
    },
    {
      "Description" : "Fades the keyboard to off",
      "Name" : "Fade Out",
      "Fade Duration" : 2500,
      "Brightness" : 0,
      "Delay" : 0
    }
  ],
  "Name" : "Yawn (default)",
  "Description" : "A calm, breath-like animation that somewhat resembles the sleep indicator on older MacBooks."
}
```

Two optional sections extend it:

```json
"Haptics": true,
"Reactive": {
  "Enabled": true,
  "Bump": 0.7,
  "Decay Duration": 400,
  "Floor": 0,
  "Space Bump": 0.9,
  "Enter Bump": 0.9,
  "Modifier Bump": 0.5
}
```

`Haptics` opts the theme into trackpad taps; the global **Trackpad haptics** switch must also be on. `Reactive` replaces the animation loop with keystroke-driven brightness. Both sections are optional. Animation steps also accept `Haptic`, `Repeat` and `Jitter`; reactive mode accepts extra key bumps, `Blend` and `Idle Dim`.

The full schema, field by field, is in [PROFILES.md](PROFILES.md).

---

## Haptics

Haptics tap the trackpad at animation beats or typing bumps. The Settings switch is the master control and each theme opts in separately. The intensity slider maps to the usable actuator range.

KBPulse uses the private `MultitouchSupport` actuator so taps land while KBPulse is in the background. That API is unsupported and may change. If the private path is unavailable, the app falls back to `NSHapticFeedbackManager`, which may stay silent when no finger rests on the trackpad.

---

## Hooks

The **Hooks** tab maps system events to effects.

| Trigger | Effect |
|---------|--------|
| Agent attention and exit | Quick flash, Pulse, Hold, Fade out, Breathe with theme, Activate theme |
| App launch, quit, frontmost | any of the above |
| Wake, download completion, screen lock, screen unlock | any of the above |
| Idle threshold, volume change, music playback | any of the above |

Agent and app events match a command name or an app name. The other events use their own trigger fields.

---

## Releases

Cut a release with the shared target:

```sh
make release VERSION=1.2.3
git push origin main v1.2.3
```

`make release` moves `[Unreleased]` in `CHANGELOG.md` to the version, runs the tests, builds and verifies the artifacts, commits the bump and creates the annotated tag. It never pushes. Pushing the tag starts `.github/workflows/release.yml`, which publishes `KBPulse-<version>-arm64.dmg`, `KBPulse-<version>-x86_64.dmg` and `checksums.txt`. Builds are ad-hoc signed and not notarized.

`checksums.txt` holds one line per disk image, in the shape that `shasum -a 256 -c checksums.txt` verifies.

This checkout's `origin` is the upstream repository, which is not where the fork publishes. Add the fork as a remote and name it on the release:

```sh
make release VERSION=1.2.3 REMOTE=fork
```

The target then prints `git push fork main` and `git push fork v1.2.3`.

---

## Architecture

The app and the embedded `kbpulse` CLI are Swift. A small Objective-C shim wraps the private frameworks: `CoreBrightness`, `OSD` and `MultitouchSupport`. The app icon is an Icon Composer document (`KBPulseApp/AppIcon.icon`) with Liquid Glass layers and light, dark and tinted appearances, compiled by `actool` into the bundle.

---

## Fork and attribution

KBPulse was created by [Ethan Chaffin (EthanRDoesMC)](https://github.com/EthanRDoesMC/KBPulse) and is released under the MIT License. This fork keeps the original idea, the `CoreBrightness` playback path and the profile format, and adds:

- A Swift rewrite of theme playback, animation scheduling, volume monitoring and the app lifecycle
- Trackpad haptics through a private actuator, with an AppKit fallback
- A split-view visual theme editor with timelines, undo and redo, validation and a preview session
- A bundled gallery of 23 themes, 10 of them typing-reactive
- Typing reactions with per-key bumps, ambient blend and idle dim
- A hooks system for system events and coding agents
- The `kbpulse` CLI, sharing the app theme schema and directory
- Per-architecture bundles, a shared Makefile interface, DMG packaging with checksums and a GitHub release workflow
- Native Liquid Glass on macOS 26/27, and a layered Icon Composer app icon
- Themes and configuration moved to `~/Library/Application Support/KBPulse`

The upstream project remains the origin remote of this checkout.

---

## License

KBPulse is released under the [MIT License](LICENSE). Copyright (c) 2021 Ethan Chaffin. You are free to use, read, modify and distribute it.

---

<div align="center">

**KBPulse** · a fork of [EthanRDoesMC/KBPulse](https://github.com/EthanRDoesMC/KBPulse)

</div>

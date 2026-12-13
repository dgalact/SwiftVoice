# SwiftVoice

[![macOS CI](https://github.com/dgalact/SwiftVoice/actions/workflows/ci.yml/badge.svg)](https://github.com/dgalact/SwiftVoice/actions/workflows/ci.yml)

> A minimal, fast, and 100% private local Push-to-Talk voice dictation app for macOS powered by `whisper.cpp` and Apple Metal GPU acceleration.

🌐 **Language:** [English](README.md) | [Українська](README_UK.md) | [Русский](README_RU.md)

---

> **How it works:** Hold Hotkey (e.g. Right ⌥ or ⌘B) → Floating Live Waveform HUD → Release → `whisper.cpp` → Text injected

Audio recording and speech recognition take place entirely on your Mac. SwiftVoice uses no external network APIs, stores no dictation history, and does not listen to your microphone in the background.

## 📸 Screenshots

<div align="center">
  <img src="docs/images/settings_general.png" width="48%" alt="General Settings" />
  <img src="docs/images/settings_dictionary.png" width="48%" alt="Dictionary Settings" />
  <br/><br/>
  <img src="docs/images/settings_recognition.png" width="48%" alt="Model & Recognition Settings" />
  <img src="docs/images/settings_about.png" width="48%" alt="About SwiftVoice" />
  <br/><br/>
  <img src="docs/images/dictation_hud.png" width="45%" alt="Floating Dictation HUD Overlay" />
</div>

---

## ✨ Features

- **Parakeet engine (default)**: NVIDIA Parakeet TDT 0.6B v3 / Ultra, or [Fluid Speech Pro](https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-coreml) by FluidVoice Labs (CC BY 4.0, a more accurate Parakeet v3 fine-tune), via [FluidAudio](https://github.com/FluidInference/FluidAudio) runs on the Apple Neural Engine and stays loaded between dictations, so a phrase is recognized in tens of milliseconds. 25 European languages including Russian, Ukrainian and English; whisper.cpp stays available as an alternative engine and is still used for system-audio Live Text and file transcription.
- **Fixed dictation language**: Auto, Russian, Ukrainian or English, to avoid Russian/Ukrainian mix-ups on short phrases.
- **Clipboard paste insertion**: Text is pasted with ⌘V and your previous clipboard is restored (character typing remains available as an option).
- **Text cleanup**: Hesitations (um, uh, э) and accidental repeats are removed. Optional AI cleanup with the on-device Apple Intelligence model also drops fillers and fixes punctuation; its output is accepted only if it keeps your words and language, otherwise the original text is used.
- **Quiet feedback**: Start/stop sounds, and recognition problems are shown in the HUD instead of modal alerts.
- **Push-to-Talk Dictation**: Hold your hotkey to record audio, release to transcribe and automatically type text into whichever application is currently focused.
- **Continuous Dictation**: Press a separately configurable hotkey to record hands-free, then press it again or Escape to stop and transcribe.
- **System Audio Live Text**: Record Mac audio from videos, courses, or media while short pause-aware fragments are transcribed into a floating Live Text window. Stop with the configurable hotkey or Escape to copy the combined result automatically.
- **On-Device Live Translation**: Choose any target language supported by Apple Translation while the source language is detected automatically. Accumulated Live Text is retranslated as new context arrives, and the final translation is copied automatically when recording stops.
- **Copy Last Text**: Copy the most recent successful dictation from the menu bar at any time during the current app session.
- **Audio File Transcription**: Choose or drop a WAV, M4A, MP3, or AAC file, transcribe it locally without the personal dictation dictionary, then edit, copy, or save the result as UTF-8 text.
- **Floating Dictation HUD Overlay**: Glassmorphic pill window near the top of the display with real-time audio level waveform animations during dictation (can be toggled in Settings).
- **In-App Whisper Model Selector & Downloader**: Easily switch between 6 official Whisper models (`Tiny`, `Base`, `Small`, `Medium`, `Large v3`, `Large v3 Turbo`) or custom files. Download missing models directly inside Settings with progress tracking.
- **Self-Contained Recognition Engine**: The pinned `whisper.cpp v1.9.2` CLI and its runtime libraries are signed inside the app bundle. Installed recognition no longer depends on the source checkout.
- **Custom Hotkey Recorder**: Bind any single modifier (`Right ⌥`, `Left ⌃`, `Fn`) or key combination (`⌘B`, `⌥Space`, `⌃Shift+V`) with real-time macOS system conflict detection.
- **Dictionary Import & Export**: Full **JSON** and **CSV/TXT** import and export support for backing up, sharing, or restoring custom vocabulary terms and aliases.
- **Acoustic Echo Cancellation (AEC)**: Apple Native Voice Processing automatically filters out background media (YouTube, Spotify, video players) playing through Mac speakers during dictation without modifying system volume.
- **Seamless AirPods & Headset Support**: Instant dictation activation with 0ms audio dropouts, zero background music playback stutter, and full support for closed MacBook lid (clamshell mode) with external displays.
- **Dynamic Microphone Route Recovery**: CoreAudio route monitoring automatically updates active microphone routes when plugging or unplugging AirPods, headsets, or USB microphones.
- **Multi-Language UI**: Full localization support for English, Russian, Ukrainian, and System Default with instant UI/menu updates.
- **Native macOS Experience**: Built natively using Swift 6 & SwiftUI. Features menu bar status indicator, microphone device switcher, native launch-at-login (`SMAppService`), and About window.

---

## 📋 Requirements

- macOS 27 or newer, Apple Silicon.
- A Mac with Apple Silicon.

---

## 🚀 Install the Ready-to-Run App

1. Download the latest `SwiftVoice-<version>-macOS-arm64.zip` from [GitHub Releases](https://github.com/dgalact/SwiftVoice/releases/latest).
2. Extract the archive and move `SwiftVoice.app` to `/Applications`.
3. On first launch, Control-click the app and choose **Open**. The current release is ad-hoc signed and is not notarized with an Apple Developer ID.
4. Grant Microphone and Accessibility permissions, then download a Whisper model in **Settings → Recognition**.

The ready-to-run app supports Apple Silicon Macs and does not require Xcode, CMake, Git, or the source checkout.

## 🧑‍💻 Build from Source

Building is only required for development. Install Xcode Command Line Tools, CMake, and Git first.

1. Clone the repository:
   ```bash
   git clone --recurse-submodules https://github.com/dgalact/SwiftVoice.git
   cd SwiftVoice
   ```

2. Run setup:
   ```bash
   chmod +x scripts/*.sh
   ./scripts/setup.sh
   ```
   *The `setup.sh` script automatically compiles `whisper.cpp` with Metal acceleration, builds SwiftVoice, and installs it to `/Applications/SwiftVoice.app`. You can select or download your preferred Whisper model directly inside the app Settings.*

3. Launch SwiftVoice:
   ```bash
   open "/Applications/SwiftVoice.app"
   ```

4. Grant macOS Permissions when prompted:
   - **Microphone**: Required for audio capture during dictation.
   - **Accessibility**: Required to inject recognized text into active applications.

---

## 🛠️ Development Scripts

### Build Application
```bash
./scripts/build-app.sh
open "dist/SwiftVoice.app"
```

### Install Application
```bash
./scripts/install-app.sh
open "/Applications/SwiftVoice.app"
```

### Package a Release
```bash
./scripts/package-release.sh
```
Creates and verifies an arm64 ZIP plus SHA-256 checksum under `release/`.

Published releases are built automatically on GitHub's Apple Silicon Xcode 27 runner. Update `CFBundleShortVersionString` in `Resources/Info.plist`, commit and push the change, then push the matching tag (for example, `v1.5.0`). GitHub verifies that the tag and application version match, creates the ZIP and checksum, and publishes the GitHub Release. Ordinary commits never publish a release.

### Bootstrap `whisper.cpp`
```bash
./scripts/bootstrap-whisper.sh
```
*Uses the verified `whisper.cpp` release `v1.9.2` at its pinned commit, then cleanly removes `vendor/whisper.cpp/build` before configuring CMake. New upstream versions are never pulled implicitly.*

---

## ⚙️ Configuration

Open Settings via the Menu Bar icon, `Command+,`, or by opening `SwiftVoice.app` again.

- **General**: Interface Language picker, separate Push-to-Talk and continuous-recording hotkeys, Floating Dictation Overlay toggle, Launch-at-Login toggle, and active microphone selector.
- **System Audio hotkey**: A third shortcut starts and stops system-audio-only recording. macOS asks for Screen & System Audio Recording permission on first use.
- **Dictionary**: Custom domain terminology, alias replacements, and **Import/Export** buttons (JSON & CSV).
- **Recognition**: Bundled `whisper.cpp v1.9.2` engine, in-app model selector and downloader, custom model selection, automatic language detection, and privacy information.
- **Transcription**: Local WAV/M4A/MP3/AAC file transcription with an editable result, Copy, and Save TXT actions. The personal dictation dictionary is intentionally not applied.
- **About**: Version information, license details, and project repository links.

The dictionary file is stored at:
```text
~/Library/Application Support/SwiftVoice/dictionary.json
```

Downloaded model files are stored independently from the source checkout at:
```text
~/Library/Application Support/SwiftVoice/models/
```

---

## 📄 License

Distributed under the [MIT License](LICENSE). The ready-to-run application bundle includes the SwiftVoice and bundled `whisper.cpp` MIT license notices under `Contents/Resources/Licenses/`.

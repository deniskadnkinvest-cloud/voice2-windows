# TinyASR streaming experiment

Choose TinyASR or Whisper in the speech recognition settings. If no choice has been
saved yet, VoiceTuT tries TinyASR first. If the helper is missing, VoiceTuT uses Whisper. The helper receives audio during recording and returns the final
text when recording stops. A missing, failed, or empty helper result uses Whisper.
This experiment starts recognition in Russian. It is available on macOS with a local
helper and does not require a Telegram account.

## Build the optional helper

Use Rust (Cargo), a C compiler, Git, and curl. Check out the TinyASR revision listed
below. A sparse checkout keeps the other language models off disk.

```sh
git clone --filter=blob:none --sparse https://github.com/dkaraush/tinyasr.git
git -C tinyasr checkout 70dc7786290e6481693242ab9f296b6e446576e1
git -C tinyasr sparse-checkout set include src
./tools/tinyasr/build.sh tinyasr "$HOME/Library/Application Support/VoiceTuT/tinyasr"
```

Run the build on the same operating system and architecture as the app. For Linux
testing, point the build at an isolated output directory instead. Move the helper
out of the application support directory to disable the experiment.

The upstream library and model files carry GPL-3.0-or-later terms. The helper and
models are set up separately from the VoiceTuT installer.


## Update this Mac's existing installation

For a Voice2Dev-signed VoiceTuT installation with the TinyASR helper and Whisper
Large V3 Turbo already present, run `bash build.sh --update-installed`. This
validates both paths, builds and verifies a signed candidate, and restores the
original app if the update fails to launch. Existing downloaded models and
preferences stay in place.


## Dictation context

Enable window context to use accessible text in the window receiving the
dictation. VoiceTuT uses recent terminal lines in cmux and macOS Accessibility
text in other apps. It applies matching spellings on the Mac after optional
cloud polishing. This setting is disabled by default.

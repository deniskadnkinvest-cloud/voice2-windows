# TinyASR streaming experiment

Choose TinyASR or Whisper in the speech recognition settings. If no choice has been
saved yet, VoiceTuT selects TinyASR when all three local helper files are present. The helper receives audio during recording and returns the final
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

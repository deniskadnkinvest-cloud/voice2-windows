# Local TinyASR on macOS

VoiceTuT runs TinyASR as a separate process over standard input and output.
It sends mono float PCM to that process during recording and reads committed words.
The macOS disk image includes the helper and the English, Russian, and Ukrainian model.
Audio, dictation, and context are processed on the Mac.

## Build the helper from source

Use Cargo with Rust 1.85 or newer, a C compiler, Git, and curl. For the corresponding
source archive published with the disk image, extract it and run
`bash build.sh tinyasr /path/to/runtime` from the extracted directory.

For a checkout of the repository, run:

```sh
git clone --filter=blob:none --sparse https://github.com/dkaraush/tinyasr.git
git -C tinyasr checkout 70dc7786290e6481693242ab9f296b6e446576e1
git -C tinyasr sparse-checkout set include src
bash tools/tinyasr/build.sh tinyasr /path/to/runtime
```

Build on the target operating system and architecture. The TinyASR library and model
files are GPL-3.0-or-later. The helper includes the Silero VAD model under the MIT license.
The release publishes the helper's corresponding source separately beside the disk image.

## Build VoiceTuT for macOS

Use an Apple Silicon Mac with the Xcode command-line tools. Run
`VOICETUT_TINYASR_DIR=/path/to/runtime bash build-dmg.sh VoiceTuT-Installer.dmg`
to build the disk image. The build embeds the checked-out Git commit in the app.
A signing identity can be selected with `VOICETUT_CODESIGN_IDENTITY`.

To update an existing local installation with its Voice2Dev signature, run
`VOICETUT_TINYASR_DIR=/path/to/runtime bash build.sh --update-installed`.
The updater verifies the candidate, tests the local helper and restores the previous
app if the new one fails to launch.

## Context and vocabulary

Enable window context to use text available from the active window at the start of
dictation. cmux provides recent terminal lines. Other apps can provide accessible text
or a single window image if screen access is granted. The app uses the focused window
at the end of dictation as the paste destination. Strong repeated context matches can
build the local vocabulary. Close matches and manual history corrections can be reviewed
in Vocabulary. Image-derived terms are used for the current dictation.

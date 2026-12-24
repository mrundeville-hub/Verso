# Production Readiness

## Done

- **Import.** FB2, EPUB and TXT with covers, paragraphs and chapters: from headings in TXT, from the
  table of contents in single-file EPUBs. Very long chapters are cut at 80 000 characters. Broken
  entities in FB2 are repaired. Checked on a real library of 124 books.
- **Voicing.** One audio file per chapter, stored as AAC. Can be stopped and resumed. A chapter that
  fails is marked and skipped; three failures in a row, or a voice that is not set up, stop the
  book. Regenerating keeps the old audio until the new one is ready.
- **Playback.** Speed, sleep timer, resume position per chapter, word highlight.
- **Library.** Schema version, a backup of the last good file. A damaged library is set aside and
  restored from the backup; one written by a newer version is left untouched.
- **Packaging.** Icon, `.app` bundle, release DMG and notarization in `script/build_and_run.sh`.

## Left before a public release

- A Developer ID certificate: without one the app is signed ad hoc and other Macs refuse to open it.
- The neural voices are installed by hand from [VOICES.md](VOICES.md). Silero's Russian models are
  licensed for non-commercial use, so they cannot ship with a paid app.
- The whole library is one JSON file, rewritten on every save (110 MB for 124 books).
- Each chapter starts the voice from scratch, which costs about a fifth of the time with Silero.
- App Sandbox is off: it would move the library into a container and block the voices in `.tools/`.
  Turning it on needs a migration of both.

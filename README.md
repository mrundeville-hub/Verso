<p align="center">
  <img src="docs/assets/icon.png" width="128" height="128" alt="Verso app icon: VER SO in bold white type on black, the left half seen through ribbed glass">
</p>

<h1 align="center">Verso</h1>

<p align="center">
  <b>Your books, read aloud. On your Mac.</b><br>
  Verso turns FB2, EPUB and TXT books into audiobooks with voices that run on your own machine,<br>
  then reads them to you while the sentence being spoken moves across the page in [brackets].
</p>

<p align="center">
  <a href="https://mrundeville-hub.github.io/Verso/"><b>[website]</b></a>&nbsp;&nbsp;&nbsp;
  <a href="#build"><b>[build it]</b></a>&nbsp;&nbsp;&nbsp;
  <a href="docs/VOICES.md"><b>[voices]</b></a>
</p>

<p align="center">
  <img src="docs/assets/hero.svg" width="100%" alt="Animated read-along: the spoken sentence in black inside square brackets, heard text fading to grey">
</p>

<img src="docs/assets/reading.webp" width="100%" alt="Verso reading a book: the cover on the left, half of it still behind ribbed glass, and the page on the right with the spoken sentence in brackets">

<br>

## Read along

The page you are hearing stays still while the brackets walk down it, sentence by sentence. What you have heard fades, what is coming waits, and when the voice reaches the last line the next page fades in. Click any word and the audio jumps there.

The cover stands beside the page behind ribbed glass, and comes out from behind it as the chapter plays. A few seconds into reading it dims; move the mouse and it is back.

## A window in the colours of the book

Verso takes its colours from the cover of the book you are with. The library opens on that book with one button to carry on, and the shelf below it shows what is ready, what is being voiced and what is not voiced yet. Prefer to flip through covers? Cover Flow is in the same menu as sorting.

<img src="docs/assets/library.webp" width="100%" alt="The library: the current book large at the top over its cover behind ribbed glass, and a shelf of covers below">

<img src="docs/assets/book.webp" width="100%" alt="A partly voiced book: listen now, or pick a voice and voice the rest">

## Voices that live on your Mac

<img src="docs/assets/voices.webp" width="100%" alt="The Voices screen: every installed voice with a button to hear a sample and a mark on the chosen one">

| Engine | Where it runs | Voices |
| --- | --- | --- |
| **Piper** | Offline, neural | Denis, Dmitri, Irina, Ruslan, or any `.onnx` voice you drop in |
| **Silero** | Offline, neural | Best at Russian stress; the default once it is installed |
| **Edge voices** | Online, via `edge-tts` | Svetlana, Dmitry |
| **macOS** | Offline | Every system voice you have installed |
| **Command** | Your call | Any CLI that reads `{text_file}` and writes `{output}` |

Preview a voice before you commit a book to it. Books are voiced chapter by chapter: the first one unlocks in moments and you can start listening while the rest are made. Stop, quit, come back, and it carries on where it left off. Setup and quality notes: [`docs/VOICES.md`](docs/VOICES.md).

## Keep the page beside your work

<table>
  <tr>
    <td width="42%"><img src="docs/assets/floating.webp" alt="The floating reading window: a tall narrow page with the current sentence in brackets"></td>
    <td>
      <b>The floating window</b> puts the page in a tall window that stays on top of other apps, with its own play, pause and skip. Read along in the corner of your screen while you work, or let it run and glance over when a line catches your ear.<br><br>
      <kbd>⇧</kbd><kbd>⌘</kbd><kbd>O</kbd> opens and closes it.
    </td>
  </tr>
</table>

## Listening, counted quietly

<img src="docs/assets/listening.svg" width="100%" alt="Five weeks of listening as a dot grid, a dot a day and bigger when you listened longer, with month, year and streak totals">

## Everything else

- **Formats:** FB2, EPUB and TXT, with covers and chapters.
- **One player everywhere:** chapters, speed from 0.75× to 2× and a sleep timer that stops after some minutes or at the end of the chapter, on every screen.
- **Finished a book?** Delete its audio and keep the book: the space comes back, the shelf stays as it was.
- **Private:** no account and no cloud. Books, audio and stats stay on your Mac, unless you pick the online Edge voices.
- **Updates:** Verso ▸ Check for Updates… asks GitHub for a newer release and installs it. It never looks on its own.

| Keys | |
| --- | --- |
| <kbd>space</kbd> | play / pause |
| <kbd>esc</kbd> | back to the library |
| <kbd>⌘</kbd><kbd>1</kbd> <kbd>⌘</kbd><kbd>2</kbd> <kbd>⌘</kbd><kbd>3</kbd> <kbd>⌘</kbd><kbd>4</kbd> | library / reading / voices / stats |
| <kbd>⌘</kbd><kbd>F</kbd> | search |
| <kbd>⌘</kbd><kbd>O</kbd> | add a book |
| <kbd>⇧</kbd><kbd>⌘</kbd><kbd>O</kbd> | floating window |

## Build

Ready-made for Macs with Apple silicon: [download Verso.zip](https://github.com/mrundeville-hub/Verso/releases/latest/download/Verso.zip). The app is not notarized, so the first time allow it in System Settings ▸ Privacy & Security ▸ Open Anyway.

To build it yourself you need macOS 15 or later and a Swift toolchain (Xcode or the command-line tools).

```bash
git clone https://github.com/mrundeville-hub/Verso.git
cd Verso
script/build_and_run.sh      # builds dist/Verso.app and opens it
```

`swift build` and `swift test` work as usual. `script/build_and_run.sh --zip` packs `dist/Verso.zip`, the file Check for Updates looks for in a GitHub release tagged `v` and the version in the script. The neural voices are set up separately, see [`docs/VOICES.md`](docs/VOICES.md).

## License

MIT

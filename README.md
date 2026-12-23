# PDF Editor (Blood, macOS)

A native macOS PDF text editor written in [Blood](https://github.com/anomalyco/blood), ported
from a Windows editor written in Rust. It draws pages with PDFium, lets you edit, add, move and
delete the text on them, and saves a real PDF.

## Build and run

You need an Apple silicon Mac with macOS 15 or later, Blood 0.0.19 and Apple's command line tools.

```sh
tools/fetch-pdfium.sh     # once: downloads PDFium (chromium/8125) and checks it
tools/bundle.sh           # makes "build/PDF Editor.app"
open "build/PDF Editor.app"
```

The app has its own copy of PDFium and is signed for this Mac only. To give it to others, sign it
with a Developer ID (`SIGN_AS="Developer ID Application: ..." tools/bundle.sh`) and notarize it.

While working on it:

```sh
blood test                                 # everything, with the real PDFium, no window on screen
blood check && blood lint
blood build -o build/pdf_editor            # the default output name clashes with the app/ folder
PDF_EDITOR_SHOTS=dir blood test app        # also saves pictures of the window
PDF_EDITOR_SAMPLE=file.pdf blood test app  # also edits, saves and reopens your own PDF
```

## Using it

| | |
|---|---|
| Open, Save, Save As | Cmd+O, Cmd+S, Shift+Cmd+S; or drop a PDF on the window |
| Edit text | Click it. Enter applies, Shift+Enter adds a line, Esc cancels |
| Move text | Drag it. Shift keeps it straight, Cmd turns snapping off |
| Undo, redo | Cmd+Z, Shift+Cmd+Z; while typing, these undo typing |
| Find and replace | Cmd+F, then Cmd+G and Shift+Cmd+G |
| Zoom | Cmd++, Cmd+-, Cmd+0, pinch, or Cmd+scroll |
| Rulers, guides | Cmd+R, Cmd+; |

## Layout

| Folder | What's in it |
|---|---|
| `app/` | The window. `state.blood` has the messages and `update`; the `draw_*` files only draw; `window.blood` and `main.blood` talk to macOS |
| `document/` | The open PDF. Every change is an `Op`; undo reloads the file and replays the ops |
| `fonts/` | Which font to use when text changes |
| `guides/`, `geom/` | Units, rulers, snapping; points and rectangles |
| `pdfium/` | The PDFium C API |
| `mac/` | The parts of AppKit the UI toolkit doesn't cover: alerts, opening files from Finder, drops, the title bar |

## What an edit does to the rest of the page

PDFium can't change one object: it writes the page's content out again. `document/rewriting.blood`
and `Page.regenerate` keep what they can (colors, and which subset of a font each text uses).
PDFium can't write back letter and word spacing, gradients, inline images, Type 3 fonts or text
used for clipping. The editor tries each edit on a copy first, and warns in the status bar when
something else on the page would change. Undo brings it back.

## Differences from the Windows version

- Calibri and Segoe UI aren't offered, since macOS doesn't have them. PDFs that use them get Helvetica
  when the original font can't be kept.
- Asking for a password, and asking to save, are standard macOS alerts.
- Colors are picked from swatches or typed as hex. Number fields have − and + instead of dragging.
- Toolbar help shows in the status bar. The window is at least 910 points wide.
- New: undo while typing, pinch to zoom, and the protection described above.

## License

[MIT](LICENSE). PDFium, which `tools/fetch-pdfium.sh` downloads, has its own licenses; the built
app includes them.

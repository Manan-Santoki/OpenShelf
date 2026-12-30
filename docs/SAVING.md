# How OpenShelf saves files

OpenShelf never changes or replaces the file you started with. Every result is
a new file.

## Where results go

Next to the original, in the same folder. A few folders aren't meant for new
files, so results go elsewhere:

| The original is | The result goes to |
|---|---|
| A screenshot or recording, dragged from its floating thumbnail | Where macOS saves your screenshots, or the Desktop |
| Dragged from Photos, Mail or Safari | The Desktop |
| Inside another app's private storage, or a temporary folder | The Desktop |

If the Desktop can't be written to, Downloads is used. When a result goes
somewhere else, the "Saved" card names the folder.

### Saving in the folder you drag over

With **Settings → Output → Save in the folder you drag over** on, converted
files can go somewhere else: drag the file over another Finder window, or the
desktop, and then open the Convert wheel. The result is saved in the folder that
window shows, and the "Saved" card names it.

- Over anything else, or in the window the drag started in, the result goes next
  to the original as usual. So it does over Recents or a search, which aren't
  folders, and when the folder can't be saved in; the card says so then.
- Only the window counts, not a folder icon in it.
- It's for conversions. Tools and the keyboard wheel save next to the original.
- macOS asks once whether OpenShelf may control Finder, to learn which folder
  the window shows.

## When a name is taken

Nothing is overwritten. OpenShelf adds a number: `Photo.jpg`, then
`Photo 2.jpg`, then `Photo 3.jpg`.

Tools add a word that says what they did, such as `Photo Cropped.jpg` or
`Report Compressed.pdf`. Using the same tool again gives
`Photo Cropped 2.jpg`, not `Photo Cropped Cropped.jpg`. Very long names are
shortened to fit, and the word at the end is kept.

## What OCR keeps

OCR runs on your Mac and offers two results:

- **Searchable PDF** (`Name OCR.pdf`): looks the same as the original, with
  invisible text on top, so you can search, select and copy it.
- **Text** (`Name OCR.txt`): the words only.

| | Searchable PDF | Text |
|---|---|---|
| Line breaks | As on the page | Kept: one line for each line found |
| Page breaks | Kept | An empty line between pages |
| Tables | Look the same; copied text isn't a table | Not kept: every cell is its own line, read left to right and row by row |
| Columns | Look the same | Lines at the same height are read left to right, so columns can mix |
| Fonts, sizes, pictures | Look the same | Not kept |

PDF pages that already have text keep it and aren't read again.

## How PDF compression works

Compress PDF makes the pictures in a PDF smaller, by lowering their resolution
and saving them as JPEG. Text stays text: it's still sharp, and you can still
select it.

| Level | Resolution | JPEG quality | Longest side |
|---|---|---|---|
| Light | 220 dpi | 85% | 4000 px |
| Balanced | 144 dpi | 70% | 2400 px |
| Strong | 96 dpi | 45% | 1600 px |

Scans and PDFs full of photos shrink the most. A PDF that's mostly text may not
shrink at all. If the copy wouldn't be smaller, OpenShelf says so and saves
nothing. The window shows the size before you save.

**Compared with other tools:** OpenShelf uses the PDF engine built into macOS,
with nothing to install and nothing uploaded. Dedicated tools such as
Ghostscript or Acrobat can do more than shrink pictures, for example trimming
embedded fonts and removing unused data, so they may do better on PDFs that are
mostly text.

## Quality for each format

Choose these in **Settings → Output**, or hold **⌥ Option** as you drop to
choose for one conversion. Automatic is the default for all of them.

| Result | What you can choose | Automatic |
|---|---|---|
| JPEG, HEIC, AVIF | 40–100%, each format its own | 90% |
| WebP | 40–100% | 88% |
| PDF pages as JPEG | Follows JPEG's quality | 92% |
| PNG, TIFF, BMP | Nothing: no quality is lost | |
| MP4, MOV, MKV | Codec, quality or bitrate, largest size, sound bitrate | Close to the original |
| WebM, AVI, WMV | Quality or bitrate, largest size, sound bitrate | Close to the original |
| MP3, M4A, OGG, Opus, WMA | 96–320 kb/s | Follows the original |
| WAV, AIFF, FLAC | Nothing: no quality is lost | |
| GIF from video | Width and frame rate | 720 px wide, 12 frames a second |

**Keep metadata**, also in Settings → Output, decides whether converted images
keep the camera, date and location.

The [product spec](SPEC.md) has the exact encoder settings.

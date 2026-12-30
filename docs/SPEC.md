# OpenShelf — Product Spec

OpenShelf is an open-source macOS menu-bar utility that turns any file drag into
a launcher: tap a modifier key mid-drag and a radial **wheel** appears under the
pointer; drop the files on a wedge to act on them. One of those actions puts the
files on a **shelf** — a small floating window that holds files so you can drag
them out again later.

This document describes behaviour only. OpenShelf is written from scratch from
this spec; it does not contain or derive from any other app's code or assets.

## 1. Drag detection

- Works system-wide (Finder, Desktop, browsers, any app that drags file URLs
  or file promises) without Accessibility or Input Monitoring permissions.
- A drag is recognised when the primary mouse button is down and the system drag
  pasteboard has changed since the button went down and carries at least one
  file: file URLs, or file promises (`NSFilePromiseReceiver`'s types, which
  Photos, Mail attachments and Safari images use) that decode to a file other
  than a link or plain text. File URLs win when there are both, except that a
  URL into another app's private storage (a `.photoslibrary` package,
  `~/Library/Containers`, `~/Library/Group Containers`, `~/Library/Mail`) that
  comes with a promise is ignored for the promise: Photos' URL points at a
  reduced-size copy inside the library. Finder drags carry no promise and are
  used as they always were.
- Promised files don't exist until they're dropped, so the wheel is built from
  their promised types. At the drop (on a wedge, or the mouse-up the wheel
  catches after Return) they're received into their own folder under
  `~/Library/Application Support/OpenShelf/Promised`, with a cancellable toast
  if that takes a moment (an iCloud original), and the wedge then runs on
  them. If only some arrive, a toast says how many before the rest run; if
  none do, it says so in words ("Photos didn't hand over the photo"). Files
  given to the Actions wheel or dropped on a shelf are moved to
  `From Other Apps` beside it; at launch, folders there older than a day that
  no shelf holds are deleted. Everything else received is deleted once the
  batch, editor or tool given those files lets go of them, and at launch.
- Results are never written inside another app's private storage (as above),
  the folders files are received into, or the system's `TemporaryItems`
  folders: they go to the Desktop instead (Downloads if the Desktop can't be
  written to), and the toast says so ("Saved", "to Desktop"). Results for a
  screenshot or recording dragged from its floating thumbnail (in
  `TemporaryItems/NSIRD_screencaptureui_*`) go to the screenshot location
  (§3.1) first.
- While a file drag is in progress, pressing a configured modifier combination
  opens the matching wheel at the pointer. A *tap* is enough: the wheel stays
  open until the drag ends (drop anywhere, or Esc).
- Each wheel has its own configurable modifier combination (see §5).
- Following starts on any primary-button press (or, if that press was never
  seen, on its first drag movement; a once-a-second check catches the rest).
  The "before" change count is the one from after the previous press, kept
  current once a second while the button is up, so a pasteboard written a
  little after the button goes down still counts and one written just after
  it comes up doesn't.

## 2. The wheel

- Circular overlay centred on the pointer: a hub in the middle and N wedges
  ("petals") around it, wedge 0 at 12 o'clock, clockwise.
- Hovering a wedge highlights it (with a haptic tick on Force Touch trackpads)
  and shows its name in the hub; the hub otherwise shows the dragged file's size
  ("1.2 MB"), or count and total size for several files ("3 · 4.2 MB").
- Optional click (Settings → Wheels, default off) each time the highlight moves
  to a different wedge, by pointer or keys. Silent when leaving the wheel or
  coming back to the same wedge, and for a wedge the wheel highlights itself
  (opening, switching wheels, searching). Clicks are at least 70 ms apart and
  play off the main thread. It's a sound that ships with macOS (the Slow Keys
  tick, else Tink) played as an interface sound with
  `AudioServicesPlaySystemSoundWithCompletion`: the system sound server uses
  the alert volume and skips it while "Play user interface sound effects" is
  off.
- Dropping on a wedge runs its action with all dragged files. Dropping on the
  hub or outside the wheel does nothing.
- Keyboard, while still dragging: ←/↑ and →/↓ move the highlight round the
  wheel (repeating when held), Return runs it, Esc cancels. After Return the
  wheel hides but quietly catches the eventual mouse-up, so the files aren't
  also dropped wherever the pointer happens to be.
- Blooms out from the pointer with a spring, petals staggered; shrinks away
  after a drop. Respects Reduce Motion.
- Actions confirm themselves with a small toast next to the pointer ("Copied
  path", "Moved 2 files to Desktop"), announced to VoiceOver. Actions that open
  their own UI (shelf, Share, Terminal) don't toast; a share service that
  fails (not one the user cancels) says so in a toast, as does an image that
  couldn't be cleaned for sharing.
- Stays on top of everything, on every Space, including full-screen apps.

- Without a drag: a global shortcut (default ⌃⌥Space, set or turned off in
  Settings → Wheels; registered with Carbon hot keys, so no Accessibility
  permission) opens the Convert wheel at the pointer for the files selected in
  Finder (read over Apple Events, which asks for Automation permission once), or
  the focused shelf. If OpenShelf is frontmost with no focused shelf selection,
  the most recently used shelf’s selection is used before Finder.
  Holding Command shows number badges: ⌘1–⌘7 run the numbered wedge, ⌘0
  opens More or Back; numbers restart on each page. ⌘⌥number requests output
  options. Other Command shortcuts remain available to the app.
  Arrows move the highlight (starting on the first wedge), Return runs it,
  clicking a wedge runs it, ⌥Return or ⌥-click opens a format's output options
  (§2.3.1; keys still held from the shortcut itself don't count), Tab / ⇧Tab or
  tapping a wheel's trigger keys switches wheels (the label above names the
  wheel), Esc or clicking elsewhere closes. On a Convert wheel with options the
  opening hint reads "Return runs · ⌥Return for options · Tab switches wheel"
  to fit above the wheel. Starting a drag closes it. If no shelf selection is
  available and Finder is not in front or has no selection, a toast says
  "Select files in Finder first".
- *Repeat Last Conversion: JPG*, in the menu-bar menu and as a global shortcut
  (without keys until recorded), converts the same selection to the last format
  chosen on a wheel or in an options window, with that conversion's own ⌥
  options if it had any, else Settings → Output (`RepeatConversion`). Files that
  aren't offered the format, or are in it already, are skipped and counted
  ("3 saved · 1 skipped"); when all are, a toast says so. One video to GIF opens
  the trimmer as from the wheel. Tools, watched folders and Shortcuts don't
  count as the last conversion, and it's forgotten when OpenShelf quits.
- From the Services menu: *Open OpenShelf Wheel* (`NSServices` in Info.plist,
  message `openWheel`, `public.item` files and folders only) opens the same
  keyboard wheel at the pointer for the files Finder, or another app, sends.
  macOS opens OpenShelf first when it's closed. The provider
  (`WheelService`) is registered at the end of launch, reads only file URLs
  that exist, returns at once and opens the wheel after; a request never does
  anything to a file by itself. Needs no Automation permission. When a request
  opened OpenShelf, the tour waits for the next launch and Sparkle's updater
  (and its question) starts a minute later (`FirstRunWindows`). Where the item
  appears is up to macOS; it's switched in System Settings → Keyboard →
  Keyboard Shortcuts… → Services → Files and Folders.
- Search, in a keyboard wheel only (⌃⌥Space, or a wheel held open after a
  drop on More or Back): those have the keyboard. A wheel shown during a drag
  never receives keys, so no permission is involved. A plain letter or digit
  opens a search bar in place of the label and filters wedges from every page
  of every available wheel kind, each labelled with its wheel ("DOCX ·
  Convert"). Matching is a fuzzy subsequence score (word starts, runs,
  prefixes; case and accents folded); a format also matches its file
  extension, "jpeg" and "markdown". Ties go to wedges run this launch, then
  wheel order. Matches page like any wheel; arrows, Return, clicks and ⌘number
  work on them. ⌘F selects the query so typing replaces it. Backspace to empty
  or Esc restores the wheel's wedges, page and highlight; a second Esc closes.
  While searching, modifier taps don't switch wheels; Tab ends the search and
  switches. After the opening hint, the label says "Type to search · ⌘F".
- Wedge names wrap at spaces onto two lines and shrink only if they still
  don't fit, to no less than 75% of their size; the second line has 8 pt less
  room. The label and search bar above the wheel are cut to fit the panel,
  always keeping the wedge's name whole: the wheel's name is cut in the
  middle, the search path from its end, then the query from its start.

### 2.1 Wheels

| Wheel | Default trigger | Contents |
|---|---|---|
| Convert | ⇧ Shift | Output formats for the dragged files (§2.3) |
| Tools | ⇧⌥ Shift-Option | Image tools that open an editor (§2.4) |
| Actions | ⌃ Control | File actions and shelves (§2.2) |

Adding a key mid-drag switches wheels in place (⇧ → ⇧⌥ swaps Convert for Tools).
If a wheel has nothing for the dragged files, a toast says so instead.

### 2.2 Actions wheel

| Action | Behaviour |
|---|---|
| Shelf | Put the files on a new shelf next to the pointer |
| Add to Shelf | Add the files to the most recently used shelf (only shown when one exists) |
| Share | Open the system share picker (Messages, Mail, AirDrop, …) at the pointer once the mouse button is up |
| Copy | Put the files on the clipboard (paste in Finder to copy them) |
| Move | Ask for a destination folder and move the files there. The picker opens on the last folder Move put files in (kept as a bookmark; the first file's folder if that one is gone, in the Trash or on an ejected disk). A name already taken asks: Keep Both (default; numbers the moved one, "Report 2.pdf"), Replace (the existing item, a folder whole, goes to the Trash) or Skip (Esc), with "Apply to all" when more clashes follow. Moving into the same folder does nothing. Shelves follow moved files |
| Copy Path | Copy POSIX paths, one per line |
| Terminal | Open Terminal at the file's folder (or the folder itself) |

The Actions wheel stays within one page of seven wedges, so it never shows
More mid-drag. AirDrop is reached through Share (first in the picker) rather
than a wedge of its own. The picker is anchored to a tiny invisible panel at
the pointer because the wheel's panel has gone by the time a wedge runs.

With Settings → Output → Remove metadata "When sharing" on (off by default),
Share, here and in a shelf's menu, hands the picker clean copies of images made
as Clean Metadata does, under the originals' names, in a temporary "OpenShelf
Shared" folder; an image with nothing to remove is copied too, without its
extended attributes. A format macOS can't write (RAW) goes as PNG, and an SVG
as it is. Other files, folders included, are shared as they are. If any image
can't be cleaned, nothing is shared and a toast names it. A "Removing metadata"
toast with × shows after 0.3 s. Copies are deleted a day later, at launch or at
the next share.

### 2.3 Convert wheel

Wedges are chosen by file type; only formats every dragged file supports are
offered, and the file's own format is left out. Results are saved beside the
original and never overwrite (`Name.jpg`, `Name 2.jpg`, …). A progress toast by
the pointer shows "Converting to JPG · 1 of 3 saved" with a cancel button.

When anything was written, by a conversion, a one-click tool or an editor, the
closing toast has two buttons, also when the rest failed or was cancelled:

- **Reveal** selects the new files in Finder.
- **Undo** moves them to the Trash and takes them off any shelf they're on. Each
  file's identity, size and date are noted as it's saved (for an extracted
  folder, everything in it, bar .DS_Store); one that has changed, moved or gone
  since is left alone and counted ("1 changed or moved since"). Originals are
  never touched, and on a disk without a Trash the files stay (`SavedFiles`).

With Settings → Output → *Copy converted files to the clipboard* (default off),
or its box in the ⌥ options for one conversion, results are also put on the
clipboard as files, and the toast says so ("Saved · copied"). Only conversions
do this, archives included, not tools, watched folders or Shortcuts, and only
when the whole batch went through: after a failure or Cancel the clipboard keeps
what it had. Undo empties the clipboard if the files are still what's on it.

With Settings → Output → *Save in the folder you drag over* (default off), the
Convert wheel saves in the folder of the Finder window, or the desktop, under
the pointer when the trigger was pressed. The window the drag started in doesn't
count (its files may be further down a list or column view), nor does anything
but a Finder window. The window is noted at the trigger from the window list,
which needs no permission; its folder is asked for by Apple Event after the drop,
since Finder doesn't answer during its own drag. Where there's no folder, or it
can't be saved in, results go next to the originals; the toast says so when the
folder is read-only or Automation access was refused (`DropPlace`).

Such a toast stays 5 s, and while the pointer is on it (30 s at most). Its
buttons don't activate OpenShelf. It has none for a watched folder's own
conversions, or while the mouse button is down, so it can't get in the way of a
drag.

| Input | Outputs | Engine |
|---|---|---|
| Image (incl. SVG) | PNG, JPG, WEBP†, HEIC, TIFF, AVIF, BMP, PDF, DOCX, ICNS, ICO, ZIP | ImageIO, PDF context, hand-built DOCX; ICNS through an .iconset and `/usr/bin/iconutil` (16–512 pt at 1x and 2x), ICO through ImageIO (16, 24, 32, 48, 64, 256 px; ImageIO writes at most six), the picture fitted in a transparent square (`IconConversion`) |
| PDF | DOCX, JPG, PNG, TXT, MD, EPUB, PPTX, XLSX, ZIP | PDFKit (pages at 300 dpi; scanned PDFs become image DOCX/EPUB/PPTX; TXT/MD/XLSX refuse scans); hand-built EPUB 3, PresentationML (one picture per slide) and SpreadsheetML (one sheet per page, cells split at tabs/wide gaps) |
| Text / RTF / RTFD / DOCX / DOC / ODT / HTML | PDF, DOCX, TXT, MD, EPUB, HTML, RTF, PAGES¶, ZIP | NSAttributedString, AppKit printing, Core Text; Markdown and EPUB from detected headings, lists, bold/italic and links. DOCX/DOC/ODT/RTF → PDF through LibreOffice‡ when installed; DOCX/ODT/HTML → MD and EPUB through Pandoc§ |
| Markdown | PDF, DOCX, TXT, EPUB, HTML, RTF, ZIP | Built-in parser (CommonMark, GitHub tables/task lists/strikethrough, Pandoc footnotes, definition lists, simple and multi-line tables, line blocks, math, smart punctuation, YAML title) rendered to AppKit rich text (PDF, RTF), hand-built WordprocessingML with Word styles, numbering, tables, footnotes and pictures (DOCX), XHTML (HTML, EPUB) and plain text (TXT). Pandoc§ for DOCX/HTML/EPUB/RTF, and PDF when it has a typesetter |
| CSV / TSV / XLSX | XLSX, CSV, TSV, PDF, ODS‡, NUMBERS¶, ZIP | Built-in RFC 4180 parser, SpreadsheetML writer/reader, Core Text table PDF (landscape, repeated header) |
| XLS / ODS | XLSX, CSV, PDF, ODS‡, NUMBERS¶ (XLS), ZIP | LibreOffice‡ |
| PPTX / PPT / ODP | PDF‡, JPG‡, PNG‡, KEY¶ (PPTX, PPT), ZIP | LibreOffice‡ → PDF → page images ("Name Slide 2.jpg") |
| Pages | PDF, DOCX‡, RTF‡, TXT‡, JPG, PNG, ZIP | LibreOffice‡ (libetonyek), → PDF → page images; without it, the Quick Look preview inside the package (see below) |
| Numbers | PDF, XLSX‡, CSV‡, ODS‡, JPG, PNG, ZIP | as Pages |
| Keynote | PDF, PPTX‡, JPG, PNG, ZIP | as Pages; images are "Name Slide 2.jpg" |
| Audio | MP3†, M4A, WAV, AIFF, FLAC, OGG†, OPUS†, WMA†, ZIP | AVFoundation, afconvert; ffmpeg† for MP3/OGG/Opus/WMA and for sources macOS can't decode (OGG, Opus, WMA, MKA, APE, AC3) |
| Video | MP4, MOV, M4A, GIF†, MP3†, MKV†, WEBM†, AVI†, WMV†, ZIP | AVFoundation; ffmpeg† (H.264/AAC, VP9/Opus, MPEG-4/MP3, WMV2/WMA2; MKV copies streams when it can) and for sources macOS can't open (MKV, WebM, AVI, WMV, FLV, MPEG, …) |
| SRT / VTT | TXT, SRT, VTT, ASS†, TTML†, ZIP | built in; ffmpeg† for ASS and TTML |
| ASS / SSA† | SRT, VTT, TXT, ASS, TTML, ZIP | ffmpeg (TXT through SRT and the built-in parser); without ffmpeg ZIP only. SSA is read, not written: ffmpeg's SSA writer gives ASS's v4.00+ dialect. TTML is written, not read |
| ZIP / TAR / GZ / XZ / 7Z / RAR | Unzip into a folder | ditto, bsdtar, gzip |
| Folders, other files | ZIP, TAR, TAR.GZ, TAR.XZ, 7Z | zip / bsdtar (`-cJf` for xz, `--format 7zip`). No TAR.ZST: bsdtar runs an external `zstd` for it, which macOS lacks |

† Needs ffmpeg: OpenShelf's own copy from Settings → Extra Formats (§5), or one
from Homebrew, MacPorts or the PATH; hidden when not installed. WebP uses
`cwebp` when found, otherwise an ffmpeg built with libwebp (Homebrew's isn't).
OGG uses Vorbis when ffmpeg has libvorbis, otherwise Opus in an Ogg container.
Silent videos never offer audio outputs (MP4/MOV checked directly, other
containers with ffprobe).
‡ Needs LibreOffice: OpenShelf's own copy from Settings → Extra Formats (§5,
in `~/Applications`), or one in `/Applications` (e.g. `brew install --cask
libreoffice`). Run headless with a private profile and a 120-second limit;
hidden when not installed.

§ Pandoc is used when found (Homebrew, MacPorts, PATH, or OpenShelf's own copy
from Settings → Extra Formats: the newest GitHub release's zip for this Mac,
checked against the SHA-256 digest GitHub lists and the Developer ID of team
5U2WKE6DES), with a 180-second limit. Its PDFs need a typesetter, found in the
same places and `/Library/TeX/texbin`: XeLaTeX, LuaLaTeX, Tectonic, Typst,
pdfLaTeX, WeasyPrint or wkhtmltopdf, in that order. If Pandoc or LibreOffice
fails, the built-in conversion runs instead.

Pages, Numbers and Keynote files (`IWorkConversion`) are zip files, or folder
packages in older and synced copies; `FileKind` classifies both by extension
as document, spreadsheet and presentation. With LibreOffice they convert
through it, falling back to the preview if it fails. Without it, the preview
saved inside for Quick Look is used: `QuickLook/Preview.pdf` (iWork '09: every
page) gives PDF, JPG and PNG; `preview.jpg` (current versions) or
`QuickLook/Thumbnail.jpg` gives JPG and PNG of the first page. Zip entries are
found by reading the central directory (`ZipDirectory`), so the wheel never
unpacks anything; the preview is extracted with `unzip -p` when converting.
With no preview and no LibreOffice the wheel is ZIP-only, so the "Keynote
needs LibreOffice" toast shows instead, and a conversion that still runs says
to install it in Settings → Extra Formats.

¶ PAGES, NUMBERS and KEY (`IWorkExport`) are offered only when Pages, Numbers
or Keynote is in /Applications or ~/Applications (checked by bundle identifier:
`com.apple.Pages` etc. for current "… Creator Studio" versions,
`com.apple.iWork.Pages` etc. for older ones), for files that app opens: DOCX, DOC, RTF, RTFD
and TXT for Pages; XLSX, XLS, CSV and TSV for Numbers (on spreadsheet wheels);
PPTX and PPT for Keynote (on slide wheels, even without LibreOffice). The app
does the work over Apple Events: `osascript` opens the file, `save … in` writes
the new document next to the original, then it's closed and the app quit if
it wasn't already running (300-second limit). Paths are passed as script
arguments, never spliced into the script. Each of these wedges shows the
installed app's icon above its label. Denied Automation access (-1743) ends
the batch with "Allow OpenShelf to control …" and opens Privacy & Security →
Automation, like the keyboard shortcut does for Finder. (macOS lets the app
open the file without that access, so it's left open with the document.)
Wheels hold at most 12 wedges (the largest, a GIF with WebP available, has
exactly 12: ICNS and ICO follow DOCX on page 2, so no earlier format moves).

Settings → Wheels → Convert wheel hides formats per kind of file (images,
PDFs, documents, spreadsheets, presentations, videos, audio, subtitles,
books; `HiddenWheelFormats`, stored as JSON under
`hiddenConvertWheelFormats`, e.g. `{"image":["avif","bmp"]}`). The wheel
leaves out a format hidden for any kind among the dragged files, before
`WheelOrdering`. ZIP, TAR, TAR.GZ, TAR.XZ, 7Z and UNZIP can't be hidden; the last shown
choice for a kind can't be unticked; and if what a file would be offered (it
depends on the tools installed) is all hidden, its wheel shows everything
rather than ZIP alone. Shortcuts and watched folders ignore the setting.

The same section's **Tools wheel** choice hides tools for images, PDFs, videos
and audio (`HiddenWheelTools`, JSON under `hiddenToolsWheelTools`). A wheel
never loses its last tool, and watched folders still offer hidden ones.

Under every wheel, a ring names Convert, Tools and Actions with their keys
(`WheelRing`). Resting a drag on a section for 150 ms switches to that wheel in
place; dropping on one keeps its wheel open to finish with a click. Wheels with
nothing for the files are dimmed and don't open.

#### 2.3.1 Output settings

Settings → Output (§5) chooses how conversions encode; each batch takes a copy
when it starts. Every setting defaults to Automatic, which converts exactly as
before: MP4/MOV through AVFoundation's Highest Quality preset (or an ffmpeg
stream copy), M4A through the Apple M4A preset, ffmpeg's x264 at CRF 20, VP9 at
CRF 32, MPEG-4/WMV2 at q 4, lossy audio at `AudioBitRate`'s rate, JPEG/HEIC/
AVIF at 0.9 with metadata (WebP 88, PDF pages 0.92), GIFs 720 px wide at 12 fps.

| Setting | Native (AVFoundation) | ffmpeg |
|---|---|---|
| Video codec: Automatic / H.264 / HEVC (MP4, MOV, MKV) | Any video or fixed audio setting re-encodes MP4/MOV like Compress (AVAssetReader/Writer, `VideoCompressionPlan`); Automatic is H.264. HDR always stays 10-bit HEVC | libx264; HEVC with libx265, else `hevc_videotoolbox` (falling back to the next encoder if it fails), else libx264; `-tag:v hvc1` in MP4/MOV. HDR keeps HEVC once any video setting is chosen |
| Quality: Automatic / Best / Balanced / Smaller / Constant quality (CRF) / Custom bitrate Mb/s | 1.5×, 2×, 1× and 0.5× Compress's High bitrate; Automatic and Best capped at the source's own rate, Balanced and Smaller at 80% of it; Custom is used as is. CRF never runs natively: MP4/MOV with it go through ffmpeg, and without ffmpeg fail with "Constant quality (CRF) needs ffmpeg: install it in Extra Formats." | x264 CRF 20/18/23/28 (x265 +5; VideoToolbox q 65/75/55/40); VP9 CRF 32/28/33/38; MPEG-4/WMV2 q 4/2/5/8; Custom is `-b:v` (with `-maxrate` 1.5× and `-bufsize` 2× for H.264/HEVC). Constant quality (15–35, default 23) is `-crf N` as chosen for x264 and x265 (HDR still 10-bit x265); VideoToolbox, used only when ffmpeg lacks x265, gets the nearest `-q:v` (65 − 3 × (N − 25), 1–100); VP9, MPEG-4 and WMV2 keep Automatic's values |
| Largest size: Original / 4K / 1080p / 720p / 480p | Fitted inside 3840×2160, 1920×1080, 1280×720 or 854×480 either way round, never enlarged, even sides | The same as a `scale` filter |
| Audio bitrate: Automatic / 96–320 kb/s | AAC at that rate for every sound track (mono at most 256 kb/s); M4A is written with AVAssetWriter instead of the preset | `-b:a` for MP3, AAC, Opus, Vorbis and WMA (mono Opus at most 256, mono Vorbis 192) |
| Image quality, one per format (JPEG, HEIC, AVIF, WebP): Automatic / 100, 98, 95, 90, 85, 80, 75, 70, 60, 50, 40% | Each format at its own; PDF pages as JPEG follow JPEG's (Automatic keeps their 0.92). Stored as `{"qualities": {"jpeg": 0.9, …}}`; an older single `"quality"` is read as that value for every format | cwebp `-q`, ffmpeg `-quality` for WebP, from WebP's |
| Remove metadata: When converting (off) | On writes image outputs without the source's properties, then checks the file as Metadata does; anything left fails the conversion. Orientation is baked in; colour profile and transparency stay where the format has them. Stored inverted, as `keepsMetadata` (true) | WebP never has any |
| GIF width 480 / 720 / 1080 / original up to 1920 px; 10 / 12 / 15 / 24 fps | `VideoGIF.plan` | `fps=…,scale='min(…,iw)':-2` |

One video dropped on GIF (or run from the keyboard wheel) opens "Convert to
GIF" first (`GIFTrimView`): Trim's preview, filmstrip and time fields, with the
whole video selected, and the GIF's width, frame rate and "Use as default",
filled in from Settings → Output. Return converts, even before the video has
been read (then all of it); Reset selects everything again at 720 px and 12
fps. Settings → Output → "Choose start and end first" (on by default) turns the
window off; ⌥ opens it either way, in place of the options window below.
Several videos never open it, and Shortcuts and watched folders convert
straight away. Natively the part is read with the asset reader's time range;
ffmpeg seeks to at most 30 s before the start and stops reading at the end, so
the palette comes from the part alone.

Stream copies (MP4/MOV remux, MKV copy-all) are skipped when video or audio
settings ask for a re-encode.

Holding ⌥ as a format's wedge runs (drop, click or Return) opens a small window
first, for lossy outputs only: MP4, MOV, MKV, WebM, AVI, WMV (video and audio
rows; the codec only for MP4/MOV/MKV), M4A, MP3, OGG, Opus, WMA (audio), JPEG,
HEIC, AVIF (that format's quality and metadata; JPEG from PDF pages, quality only), WebP
(quality) and GIF from several videos (width, frame rate). It's prefilled from Settings
→ Output; video shows an estimated size (summed over the files, "Estimating…"
while they're read; with constant quality "Size varies with constant
quality", or that it needs ffmpeg). Settings → Output and the ⌥ window
offer constant quality only with ffmpeg installed (the menu item reads
"Constant quality (CRF): needs ffmpeg" and is disabled otherwise). Convert uses the choices once; "Use as default" also
saves the rows shown, leaving the rest of Settings → Output as it was. Other
formats convert at once.

### 2.4 Tools wheel

Tools depend on the dragged files. Editors open in a small window that zooms
out of the drop point; saving writes a suffixed copy beside the original
("Name Cropped.jpg") and closes with a toast, so results can be dragged straight
back into a wheel. One-click tools run with the progress toast instead.

Every editor takes several files. With one file it looks exactly as it does
alone; with several, a filmstrip under the canvas ("2 of 5 · name", thumbnails,
‹ ›, a dot on files with an edit waiting) moves between them, and the button
counts the files that would change ("Crop 3 Images"); untouched files are left
alone and counted in the closing toast ("2 cropped · 1 not cropped").

- **Same for all** applies one edit to every file; turning it on copies the
  shown file's settings to the rest, off lets each keep its own. On by default
  for Crop, Edit, Add BG, video Crop, Rotate, PDF Split and PDF Images; off by default for
  Trim and Split (clips differ in length). Crops are kept as fractions of each
  file's size, so "the top half" stays the top half on files of any size.
- **Annotate, Redact, Remove BG and PDF Pages** have no switch: marks, cutouts
  and page edits belong to one file, and each keeps its own undo history.
- With Same for all, Trim cuts the same seconds from the start and end of each
  file, Split uses the same times or parts where they fall inside a file, and
  PDF Split and PDF Images read ranges against the longest PDF and cut them to
  each one.

**OCR (images and PDFs, including mixed selections):** choose Searchable PDF
or Text. Vision recognition stays on this Mac and uses supported preferred system
languages. PDF pages with existing text keep their content; scanned pages are
rendered and released individually. Closing cancels between recognition operations;
a cancelled or failed PDF save leaves no partial output. Copies are saved next to
the originals with an OCR suffix. No extra tools or permissions are required.

**Images:** Compress · Metadata · Edit · Annotate · Add BG · Crop · Resize ·
Split · Remove BG · Redact · Read QR · OCR · Clean Metadata, except for GIFs
(+ Combine for several files, + Loop for GIFs, both last so no other tool moves:
page 3)

- **Crop:** dimmed outside area, 8 handles, aspect presets (Free, 1:1, 16:9,
  9:16, 4:3, 3:4), live W × H fields in px. Reset / Apply. **Crop to Subject**
  (viewfinder button beside the size fields): the subject is every object
  Vision's objectness saliency finds, together, or, without any, a focused
  attention-saliency region (one covering half the picture or more isn't a
  subject); the crop holds it with a tenth of room around it, as tight as the
  chosen ratio allows, or the largest of that ratio when the ratio can't hold
  it. With Same for all on, each image is cropped around its own subject and
  Same for all turns off. Without a clear subject the crop is unchanged and a
  status line says so (naming how many images, in a batch). Vision runs off
  the main thread.
- **Add BG:** gradient and solid swatches, custom image and colour; Padding,
  Corners and Shadow sliders in px; ratio Auto, 1:1, 16:9, 4:5. Saves PNG.
- **Annotate:** draw, arrow, box, highlight, text, numbered callouts; colours
  and stroke width; select, move, delete; full undo/redo.
- **Redact:** drag regions; black box, pixelate or blur; strips metadata;
  undo/redo.
- **Edit:** exposure, brightness, contrast, saturation, warmth, vibrance,
  sharpness, vignette; rotate and flip.
- **Compress:** quality or target size, JPEG/HEIC, max dimension; estimated
  result size; several images at once.
- **Metadata:** grouped EXIF/GPS/camera details with a location warning; remove
  all metadata into a clean copy; several images at once. The copy is checked
  through ImageIO and by reading the file's own bytes (PNG chunks, JPEG
  segments, GIF blocks, TIFF tags, WebP chunks, and a C2PA box in HEIC/AVIF),
  so Content Credentials, text chunks or an EXIF thumbnail can't survive;
  anything that can't be removed stops the copy with a message. Animations
  and multi-page TIFFs keep every frame, their timing and loop count.
- **Clean Metadata** (one click): the same clean copy, "Name Clean", without
  the editor; orientation and colour profile are always kept. Images with
  nothing to remove are left alone and counted ("3 cleaned · 1 already
  clean"). Not offered when every file is a GIF, which has no camera, date or
  location.
- **Resize:** by percent, longest side (presets 1080, 1920, 3840 px) or exact
  W × H with proportions locked or free; never enlarges unless "Allow
  enlarging" is on; Lanczos scaling; same format, metadata kept with the new
  dimensions; several images at once ("Name Resized.jpg").
- **Split:** cuts each image into horizontal strips. Dropping on it makes two
  ("Name Top", "Name Bottom"); resting on it opens a small wheel of 2, 4, 6 and
  8 with Back in the last wedge ("Name 1 of 4", …). Leftover rows are spread
  across the strips; same format, metadata kept with the new dimensions.
- **Remove BG:** Vision foreground segmentation cuts out the subject(s);
  before/after preview on a checkerboard; saves a transparent PNG ("Name No
  Background.png"); explains when no clear subject is found.
- **Read QR** (one click): decodes QR and other 2D codes and copies the text.
- **Loop** (GIFs): plays forever, once, 2, 3 or 5 times; ImageIO copies every
  frame and its delay and sets `kCGImagePropertyGIFLoopCount` (total plays;
  the file's NETSCAPE repeat count is one fewer, and a single play has no loop
  block). Saved as "Name Loop Forever.gif" / "Name Plays 3×.gif"; GIFs that
  already play that often are counted as unchanged. A Tools wheel entry, not
  an Output setting: Output settings only shape what the Convert wheel
  writes, and a GIF's Convert wheel has no GIF.

**PDFs:** Combine (PDFs and images, one click) · Pages (reorder, rotate,
delete) · Split (every page, every N pages, or ranges) · Images · Compress
(light, balanced, strong) · Metadata (edit or remove).

- **Images** ("Save Pages as Images"): a Pages field ("1-3, 7"; empty for
  every page), read with Split's range parser, each page once and in order;
  PNG or JPEG; 72, 150, 300 (default) or 600 dpi. A summary gives the image
  count and the first chosen page's size in pixels (points × dpi ÷ 72,
  rounded). Each page is saved beside the PDF as "Name Page 3.png" (JPEGs
  ".jpg", at Settings → Output's JPEG quality, else the PDF-page usual of
  92%), with its resolution recorded. Pages are drawn and written one at a
  time (`PDFConversion.renderPage`, shared with the Convert wheel), and a page
  over 150 million pixels at the chosen resolution (A1 and larger at 600 dpi)
  is drawn smaller in proportion to stay within about 600 MB. Several PDFs: a
  filmstrip, one page list for all (Same for all, on by default) or one each;
  password-protected PDFs and PDFs with none of the pages are left out and
  counted. The Convert wheel's PDF → PNG/JPG still saves every page at 300
  dpi. From David NeSmith's fork (f6ab6eb).

**Video:** Trim · Speed (0.25×–4×, optional pitch keeping) · Crop · Rotate
(left, right, 180° without re-encoding; flip re-encodes) · Split · Compress
(resolution and quality) · Fit Size† · Mute (one click) · Still Frame ·
Volume† · Metadata† (one click). **Audio:** Trim · Speed · Split · Volume† ·
Mono† (one click) · Tags† · Fit Size†. † Needs ffmpeg and ffprobe.
With ffmpeg, MKV, WebM and AVI get the video tools too (without it they still
say "Convert to MP4 first"; WMV, FLV and the like always do).

- **Wheel pages:** with ffmpeg, one video has 11 tools on two pages (Trim,
  Compress, Fit Size, Crop, Rotate, Split; then Speed, Mute, Still, Volume,
  Metadata) and several videos, with Merge, fill both pages. One audio file's
  seven tools fit on one page; several, with Merge, page after Volume, Tags,
  Split and Speed, leaving Mono and Fit Size for the second (`WheelOrdering`).
- **Keep format:** edits (Trim, Split, Speed, Crop, Rotate, Mute, Volume,
  Mono, Metadata, Tags) save in the source's container and codecs
  (`KeepFormat`). Audio: MP3 with libmp3lame at
  the source's bitrate (VBR at matching quality when the average isn't an MP3
  constant rate), AAC or ALAC in M4A, WAV/AIFF at their own PCM depth, FLAC,
  CAF, Ogg (Vorbis, Opus or FLAC), Opus, WMA, at the source's sample rate;
  formats AVFoundation can't write go through ffmpeg, and lossy sound kept in
  its own format is cut by stream copy, re-encoded only as a fallback. Video:
  MP4, M4V, MOV kept (3GP becomes MOV); AVFoundation picks its preset from the
  source codec (HEVC and ProRes 422/4444 stay themselves, others H.264); ProRes
  HQ, LT, Proxy and 4444 XQ go through ffmpeg to keep the profile; ffmpeg
  re-encodes H.264, HEVC, ProRes (MOV) and MPEG-4 in their own codec and pixel
  format, VP9/VP8/AV1 in MKV and WebM; sound is copied when the container holds
  its codec. MKV, WebM and AVI are edited only through ffmpeg (AVI has no
  rotation tag, so a turn re-encodes). When a format can't be kept (no ffmpeg,
  or a codec OpenShelf doesn't write), the saved toast says so in one line
  ("Saved as M4A: MP3 needs ffmpeg", "Saved as H.264: can't write VP9").
  Convert, Compress, Fit Size and Merge choose their format on purpose.
- **Still Frame:** a preview, a slider and a time field pick the moment
  (a second in by default); PNG or JPEG at full size beside the video ("Name
  Frame 12.5s.png"), exact to the frame (AVAssetImageGenerator with zero
  tolerance; ffmpeg for files AVFoundation can't read). Several videos: a
  filmstrip, each with its own moment, or one time for all, kept inside each
  video (past the end takes the last frame).
- **Fit Size:** 10, 25 or 50 MB presets or any whole number of MB (1 MB =
  1,000,000 bytes). Bitrate = size × 8 × 0.95 ÷ length. Video: two-pass
  libx264 in MP4 with 128/96/64 kbps AAC (none for a silent video), scaled to
  at most 1080/720/480/360p as the video bitrate drops below 4/2/1/0.5 Mbit/s;
  audio: AAC in M4A up to 320 kbps. The written copy is measured; one over the
  size is made once more aiming lower, and is never saved over it. Files
  already under the size are left alone ("1 fitted · 1 already under 25 MB");
  too long to fit says the smallest size that works. Saved as "Name 25MB.mp4".
- **Volume:** one setting for every file. **Louder or Quieter**: −20 to +20 dB
  in 1 dB steps (ffmpeg `volume`, then `alimiter` holding peaks at −1 dBFS
  without auto-levelling), saved as "Name Louder" / "Name Quieter". **Even
  Out**: one-pass `loudnorm` to −16 LUFS (TP −1.5, LRA 11), resampled back to
  the track's rate, saved as "Name Normalized". Every sound track is filtered
  and re-encoded in the file's own format; a video's picture is copied; an
  audio file keeps its tags and its cover where the format holds one. A file
  without sound says so.
- **Metadata** (video, one click): picture and sound streams copied into
  "Name Clean.<ext>" with no container, stream or chapter tags, cover art,
  data tracks (timed metadata, where phones keep location) or encoder tag;
  subtitles are left out.
- **Mono** (audio, one click): the first sound track mixed to one channel in
  the file's own format, tags and cover kept ("Name Mono"); Vorbis written by
  ffmpeg's own stereo-only encoder becomes M4A, and the toast says so. A mono
  file says it already is.
- **Tags** (audio): Title, Artist, Album, Album Artist, Track, Disc, Year,
  Genre, Comment, read with ffprobe (file tags, then the sound stream's, where
  Ogg keeps them) and written by ffmpeg as a stream copy, only the fields that
  change (Ogg and Opus on the stream; MP3 as ID3v2.3). Several files show
  "Mixed" in a field they disagree on, left alone unless typed over. Cover
  (MP3, M4A, FLAC): the current one for a single file, Choose… (JPEG or PNG)
  or Remove. Remove All empties every field and the cover; saving then strips
  everything as Metadata does ("Name Clean"). A copy beside each file ("Name
  Tagged") by default; **Change the original files** writes the changed file
  in a temporary folder on the same volume and swaps it in with
  `FileManager.replaceItemAt`, so the original is never overwritten in place
  and a failure leaves it as it was. Unchanged files are counted
  ("2 tagged · 1 unchanged").

- **Split:** into 2–20 equal parts, every N seconds or minutes, or at chosen
  times ("0:30, 1:15"); shows the parts before exporting; each part is
  exported without re-encoding where the container allows ("Name Part 1.mp4").
- **Merge** (several videos, or several audio files): reorder by dragging,
  remove entries; videos join into "Merged.mp4" at the first clip's size, with
  other shapes letterboxed and turned upright; audio joins into "Merged.m4a".

Media exports are written to a hidden file and moved into place only when
complete, so a cancelled or failed export never leaves a partial file.

## 3. Shelves

A shelf is a non-activating floating panel that holds references to files (it
never copies or modifies them by itself).

- **Create:** from the Actions wheel, or *New Shelf* in the menu-bar menu.
- **Add:** drop files anywhere on a shelf; duplicates are ignored.
- **Collapsed state:** a stacked preview of the last three thumbnails with an
  item-count badge. Dragging the stack drags every file.
- **Expanded state:** grid or list of all items. Toggle with the header button
  or double-click the stack.
- **Selection:** click, ⌘-click (toggle), ⇧-click (range), ⌘A. Dragging a
  selected item drags the whole selection. In an expanded shelf, dragging on
  empty space draws a selection rectangle: it selects what it touches, ⇧ adds
  to the selection and ⌘ toggles. Clicking empty space clears the selection.
- **Type-to-select:** typing letters while the shelf is key selects the first
  file whose name starts with them (case- and accent-insensitive) and scrolls to
  it; a pause of about a second starts a new prefix.
- **Drag out:** to Finder/any app. Plain drop follows the destination's rules
  (Finder: same volume moves, other volume copies, ⌥ forces copy). Files that no
  longer exist at their path afterwards are removed from the shelf. Optional
  setting: always remove dragged files from the shelf.
- **Keyboard (when the shelf is key):** Space = Quick Look, ⌫ = remove from
  shelf, Return = open, ⌘A = select all, Esc = collapse / close, ⌘W = close.
- **Context menu:** Open, Quick Look, Show in Finder, Copy, Copy Path, Share…,
  Remove from Shelf.
- **Edge docking:** release a shelf within 48 pt of the left or right screen edge
  and it docks flush to that edge (its outer corners square off). Shelves are
  always kept fully on screen.
- **Hiding at the edge:** once the pointer has stayed clear of a docked shelf for
  1.5 s (and no mouse button is down and Quick Look isn't open), the shelf slides
  behind the edge, leaving a 14 pt glass tab with the file count. Hovering or
  clicking the tab, or dragging files onto it, slides the shelf back out so the
  drop lands on it; adding files from the Actions wheel also reveals it. With
  Reduce Motion the shelf fades instead of sliding. Can be turned off in Settings.
- **Motion:** sliding, expanding and collapsing take 0.25 s on Core Animation's
  default curve, with no bounce; a hiding shelf fades only near the edge, and
  its tab appears once it's gone. The stack and the full view swap at once and
  are laid out at the shelf's final size, which the window then uncovers.
- **Restoring:** open shelves (files, position, docked edge, expanded state and
  view mode) are saved to `~/Library/Application Support/OpenShelf/shelves.json`
  shortly after each change and on quit, and reopened at launch. Each file is
  saved with its path and a bookmark, so files moved or renamed in the meantime
  are still found; files that are gone are skipped, and a shelf left empty isn't
  reopened. Can be turned off in Settings.
- **Hiding all:** Hide Shelves in the menu-bar menu (§4) puts every shelf
  out of sight without closing it; Show Shelves brings each back as it was.
- **Close:** header × button; the shelf also closes when its last item is
  removed. Closing never touches the files.
- Multiple shelves may exist at once.

### 3.1 Watched folders

Off until a folder is added in Settings → Shelves → Watched Folders (Add
Folder… with an open panel, or Watch Screenshots: the `location-screenshot`
default of `com.apple.screencapture` (macOS 27), else its `location`, with `~`
expanded, else `~/Desktop`; re-read each
time watching starts). Saved to
`~/Library/Application Support/OpenShelf/watched-folders.json` with a path and
a bookmark per folder, a per-folder on/off switch and an optional action.

- **Watching:** a dispatch source per switched-on folder (top level only)
  says when its entries change; the folder is then listed off the main thread.
  Files present at the first listing are never reported. A file renamed inside
  the folder (same file number) or saved over in place under the same name
  isn't new. Hidden names (`.DS_Store`, Screenshot's `.Screenshot …` partials),
  `~$` lock files and `.download`, `.crdownload`, `.part`, `.partial`,
  `.opdownload`, `.tmp`, `.temp`, `.screenshot` files are ignored, so the
  finished file they're renamed to counts as new. Only regular files count.
- **Debounce:** a new file is reported once its size has stayed the same for
  1 s (5 s for an empty file) and Finder no longer marks it as copying
  (creation date 1984-01-24); the folder is listed every 0.5 s meanwhile.
- **Routing:** new files go on the folder's own shelf (revealed if hidden at
  an edge), or a new shelf near the pointer when it has none open. While
  Hide Shelves is on, both stay out of sight until Show Shelves (§4).
- **Action:** none, a conversion (JPG, PNG, HEIC, WebP, AVIF, PDF, MP4, GIF,
  M4A, MP3) or a single-file tool, run through the same paths as the wheels
  on the files it applies to, with the shelf as the source shelf (so results
  follow the results-back-on-the-shelf setting). Files OpenShelf wrote itself
  are recorded as each one is saved and never count as arrivals.
- A folder that's deleted, moved away or ejected stops being watched and
  shows "Folder not found"; switching it off and on tries again.

## 4. Menu-bar item

New Shelf · Hide Shelves (Show Shelves while hidden) · Close All Shelves ·
Open Shelves (one item per shelf) · Open Wheel for Selection ·
Take the Tour… · Settings… · Check for Updates… · About OpenShelf · Quit.

- **Hide Shelves / Show Shelves:** one item, disabled with no shelf open.
  Hide orders every shelf's panel and edge tab out at once (no slide or fade,
  like ⌘H). Shelves stay open with their files, place, docked edge and
  expanded state, and keep being saved to `shelves.json`. Show puts each back
  as it was: a shelf that was out comes back out, and one tucked behind its
  edge comes back as its tab. Hiding isn't saved; a relaunch shows every
  shelf, and closing the last shelf ends it.
- **While hidden:** New Shelf (menu or Actions wheel), Add to Shelf (Actions
  wheel or Shortcuts) and choosing a shelf under Open Shelves bring every
  shelf back. Watched-folder arrivals and conversion results go on their
  shelf, or a new one, out of sight with the rest, and a docked shelf's tab
  stays away until Show Shelves. The wheel shortcut ignores hidden shelves'
  selections and uses Finder's.
- **Shelf shortcuts:** two global shortcuts, both without keys until recorded
  in Settings → Wheels. *Show or hide shelves* does what the menu item does,
  or opens a new empty shelf at the pointer when none is open; the menu item
  shows its keys. *Add files selected in Finder to a shelf* reads Finder's
  selection as the wheel shortcut does, with the same messages (and Settings
  on a second empty press), and adds the files to the most recently used
  shelf, or to a new one at the pointer; it never uses a shelf's selection.
  While one shortcut is being recorded all of them are paused; keys another
  OpenShelf shortcut has are refused with a line saying which, and recording
  goes on.

Settings → General → Show in menu bar (default on) hides the icon; so does
⌘-dragging it out of the menu bar, which turns the setting off.

Settings → General → Show in Dock (default off) makes OpenShelf a regular app
instead of an accessory one, straight away: it gets a Dock icon, a place in
⌘Tab, and its own menus while it's in front. Clicking the icon shows Settings.
Files and folders dropped on it (or on the app in Finder, whatever the setting)
open the keyboard wheel at the pointer, moved up to fit the screen; if that
launches OpenShelf, the tour waits as it does for a service request (§6).
`CFBundleDocumentTypes` accepts every file with `LSHandlerRank` None, so
OpenShelf isn't in Open With and never becomes a file's default app.

When the icon is hidden or can't be reached (behind the notch, or in the
macOS 27 menu bar's overflow), opening the app again from Finder or Spotlight shows
Settings, and so does pressing the wheel shortcut again while "Select files in
Finder first" is showing (within 2 s; that toast says so). Settings → General
mentions both.

## 5. Settings

Toolbar tabs, like System apps, in this order: General · Wheels · Shelves ·
Output · Extra Formats · Updates · About. The window keeps its width (520 pt,
room for the seven labels), takes each tab's
height (scrolling when the screen is shorter) and opens on the tab used last.

- General: open at login; show in menu bar (default on, §4); show in Dock
  (default off, §4); take the tour,
  or start it over (§6); Transparency (below); Storage (§5.1).
- Wheels: trigger keys per wheel (any combination of ⌃ ⌥ ⇧ ⌘, at least one),
  the shortcuts (open a wheel for selected files, default ⌃⌥Space; repeat the
  last conversion, add files
  selected in Finder to a shelf and show or hide shelves, all off), a click
  when moving to another wedge (default off; §2), and the formats on the Convert
  wheel for each kind of file (all shown by default; §2.3).
- Shelves: remove files from a shelf after dragging them out (default off);
  restore shelves when OpenShelf opens (default on); hide docked shelves to the
  screen edge (default on); add conversion and tool results back to the shelf
  (default on); watched folders (§3.1, none by default).
- Output: save in the folder dragged over, and copy converted files to the clipboard (both default off; §2.3); video codec, quality (or a constant quality CRF, or a custom bitrate) and largest size; audio
  bitrate; image quality per format (a Quality menu with a submenu each); removing image metadata when converting and when sharing; GIF width and frame rate, and whether one video opens the GIF window (§2.3.1), all
  Automatic by default, with Reset to Automatic. Each picker's tooltip (also
  in the ⌥ window) says what Automatic does (`OutputHelp`). Stored as one JSON value;
  anything unreadable falls back to Automatic, setting by setting.
- Extra Formats: install or remove ffmpeg, LibreOffice and Pandoc. ffmpeg comes from
  its build server, then OpenShelf's GitHub mirror of the same signed zips;
  Pandoc from its GitHub releases;
  when every download source is down, Install with Homebrew is offered if
  Homebrew is installed. A failed checksum or signature never falls through
  to another source.
- Updates: automatic checks and installs.
- About: app icon, name and version; links to the website, the source on
  GitHub and the MIT license (`AboutPanel.website`, `AboutPanel.source`). The
  menu's About OpenShelf still opens the standard About panel.

**Transparency** (General): Same as System (default) / Always On / Always Off.
Covers everything drawn on a material: the wheel with its label and search bar,
shelves and their edge tab, toasts and progress cards, editor windows and the
tour's sidebar. Solid, SwiftUI draws those materials as plain colours for light
or dark mode with no backdrop layer, so nothing behind is sampled or blurred.
Same as System leaves this to macOS's Reduce transparency; the other two
override it in the environment at each window's root
(`followsTransparencySetting`). Changes apply at once, also to open windows.

### 5.1 Storage

A section of General listing what OpenShelf keeps on disk, each row with its
size (measured off the main thread when General appears or Settings comes
forward), Show in Finder, and a button. Every path is fixed in
`StorageLocations`, the same places the app writes to; nothing comes from a
file or the user, and a link where one of its folders should be is left alone.

| Row | Path | Button |
|---|---|---|
| ffmpeg and ffprobe, Pandoc, LibreOffice | OpenShelf's own copies, per `Tools/Installed.json` and only inside `Tools` or `~/Applications` | Remove… (through `ToolInstaller`, as Extra Formats) |
| Each speech model | non-hidden items directly in `Models` | Remove… |
| Practice files | `Practice` | Remove… |
| Files from Shortcuts | `From Shortcuts` | Remove… |
| Caches | `~/Library/Caches/app.openshelf.OpenShelf` | Clear… (the URL cache's open `Cache.db*` and `fsCachedData` are emptied through `URLCache` instead) |
| Settings and saved shelves | the preferences plist, `shelves.json`, `watched-folders.json`, `~/Library/HTTPStorages/app.openshelf.OpenShelf` (and `.binarycookies`), `~/Library/WebKit/app.openshelf.OpenShelf` | none: in use while OpenShelf runs |

Folders above are in `~/Library/Application Support/OpenShelf`. A row shows
only when there's something there. Every button confirms first and moves to
the Trash. Remove All… (with the total) moves OpenShelf's LibreOffice, the
Application Support folder, the caches and the web data to the Trash, resets
the preferences domain, unregisters the login item, stops saving shelves and
quits, since a running OpenShelf would write its shelves and settings back.
Together these are the cask's `zap` list (a test keeps them in step).

## 6. Guided tour

Opens by itself once, on first launch, and on the first launch after updating
for people who saw the earlier welcome guide (titled "New: Learn OpenShelf
Hands-On" for them); after that from the menu bar and Settings → General. A window with the steps listed on the left and the current one on
the right: Welcome, then eight practice steps (Convert a photo, Markdown to
PDF, Edit with Tools, Work with PDFs, Trim a video, Keep files on a shelf, No
drag needed, Choose the settings), then You're set.

- **Practice files** are drawn and encoded at runtime (the app carries no
  samples) into `~/Library/Application Support/OpenShelf/Practice`: a JPEG
  landscape, Markdown notes with a table, a three-page PDF, a four-second
  H.264 clip and a plain-text letter. Results are saved beside them, as
  anywhere else, and listed under the step ("Made so far"). The last page
  moves the folder to the Trash on request. Closing the tour (finished or
  skipped) deletes the folder when it holds only the practice files; when it
  holds results too, a sheet asks "Keep the practice files?" with Move to
  Trash as the default and Keep on Esc. Launch clears a folder of only
  practice files left behind by quitting with the tour open. The tour makes
  any missing practice files when it opens, and done steps are remembered
  apart from the folder, so picking up where you left off and Start Over
  both still work.
- **Each step** names the file, shows the wheel's keys as set in Settings
  (as keycaps), and the wedge to drop on. The practice file is a real file
  drag source, so the wheels open exactly as they do from Finder.
- **Progress** comes from the app itself while the tour is open: a wheel
  opening for the step's wheel marks it under way ("The Convert wheel is
  open. Now drop on PNG."); running the right kind of wedge on the right kind
  of file completes it. Any file of the right kind counts. Done steps are
  remembered across launches; Skip for Now moves on without them.

## 7. Shortcuts and Spotlight

App Intents (`Sources/OpenShelf/Intents`) expose the engines with no UI, run
in the app's process (`openAppWhenRun` is false) and never go online.

- **Actions:** Convert Files (files + format; every `OutputFormat`, as the
  `IntentFormat` choice), Compress Images and PDFs (Light/Balanced/Strong:
  the PDF tool's levels, image quality 85/70/45), Extract Text (text file or
  searchable PDF), Remove Background, Combine into PDF, Remove Audio from
  Videos, Read QR Codes (returns strings) and Add to Shelf (most recent shelf,
  or a new one). File actions return the files written.
- **Inputs:** each file must be a kind the matching Tools-wheel entry takes.
  Convert accepts only formats `ConversionCatalog` offers for the file; a file
  already in the target format is passed on unchanged, ZIP/TAR/TAR.GZ/TAR.XZ/7Z make
  one archive of all the files. Compress passes on a file that wouldn't get
  smaller. A failing file doesn't stop the rest, but the action then fails
  naming it ("“a.png”: reason (and 2 more files failed)").
- **Where results go:** next to each file, as on the wheels. Files with no
  location on disk, or in a folder that can't be written to, are copied to a
  temporary folder first; Add to Shelf copies such files to
  `~/Library/Application Support/OpenShelf/From Shortcuts` instead, so the
  shelf's references outlast the shortcut.
- **App Shortcuts** (Spotlight on macOS 26+, Siri, the Shortcuts gallery):
  Convert Files, Compress, Extract Text, Remove Background, Combine into PDF,
  Add to Shelf.
- **Build:** `make` runs `scripts/appintents-metadata.sh`, which compiles the
  sources once more for their constant values (`-emit-const-values-path`) and
  runs Xcode's `appintentsmetadataprocessor` to write
  `Contents/Resources/Metadata.appintents`. The processor only handles apps
  whose linker dependency info lists AppIntents.framework, so the app is
  linked with `-framework AppIntents -Xlinker -dependency_info` and that file
  is passed along. Without that tool it warns and the
  app builds without the actions.
- **Signing:** macOS 27 only connects App Intents to apps with a team ID
  (linkd logs "Unable to get teamId" and Shortcuts says it couldn't
  communicate with the app). Releases are signed with a Developer ID, so they
  include the actions; if the signing secrets are missing, the Release
  workflow falls back to an ad-hoc build with `SKIP_APPINTENTS=1`.

## 8. Roadmap

1. ~~Convert wheel~~ (done, §2.3) — wedges chosen by input type (e.g. PDF → DOCX/JPG/PNG/TXT;
   image → PNG/WEBP/HEIC/TIFF/AVIF/BMP/PDF/DOCX). Output is saved beside the
   original as a new file and never overwrites (`Name.jpg`, `Name 2.jpg`, …).
   Images via ImageIO/Core Image, audio/video via AVFoundation (ffmpeg optional
   for formats Apple frameworks lack), PDF via PDFKit, text/RTF/DOCX via
   NSAttributedString.
2. ~~Tools wheel~~ (done, §2.4) — hub shows the file size until a wedge is hovered. Tools:
   compress (quality or target size), crop, metadata view/strip, redact,
   annotate, add background, edit (adjustments), trim/split video & audio,
   PDF merge/split/reorder, QR decode. Tools that need input open a small
   editor window, and save a suffixed copy (`Name Cropped.jpg`), so results can
   be chained:
   - *Crop:* aspect presets (Free, 1:1, 16:9, 9:16, 4:3, 3:4), exact W×H in px,
     drag handles, Reset / Apply.
   - *Add background:* gradient and solid swatches or a custom image; padding,
     corner radius and shadow sliders; output ratio (Auto, 1:1, 16:9, 4:5).
3. ~~Keyboard control of an open wheel (arrows + Return).~~ (done, §2)
4. PDF redaction (Redact works on images only).
5. ~~Shelf auto-hide: docked shelves slide into a slim tab and reveal on hover.~~ (done, §3)
6. ~~Rubber-band selection and type-to-select in expanded shelves.~~ (done, §3)
7. ~~Shelf persistence across relaunches (with bookmarks).~~ (done, §3)
8. ~~Batch progress for long-running conversions.~~ (done: the progress card, §2.3)
9. ~~Notarized builds and a Homebrew cask.~~ (done: Developer ID signing and
   notarization in the Release workflow, `manan-santoki/tap`; next, submit
   to the official homebrew-cask catalogue)
10. Follow AppKit's move to gesture recognizers (TN3212): wheel and shelf
    mouse tracking still uses mouse events and tracking areas, which macOS 27
    supports; port it to `NSGestureRecognizer` when that becomes the better path.

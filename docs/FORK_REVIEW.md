# Review of djnesmith/OpenShelf

Reviewed on 2026-10-24 against local base `5858a05eb11e88f9bf0cc781be9ae6795c2fac7b` and fork `main` at `ab6afde1a1f17f4aa9d5d7fd11e320d23f84dae8`.
The comparison contains 53 non-merge commits and one upstream merge. This inventory was
built from Git history, every commit message and changed-file list, a structural
scan of every source patch, and detailed patch inspection for the fixes and integration
points; it is not a claim that every new feature has been tested or that every line in the fork received a security review.

## Authorship and license

All 53 fork-only non-merge commits are authored by **David NeSmith <git@ajdn.org>**.
The source and adapted regression tests below retain that attribution through their
linked original commits. Both repositories use the same MIT license and existing
“Copyright (c) 2026 OpenShelf contributors” notice, retained in `LICENSE`.
These local adaptations retain their linked original sources. The combined 1.5.0
integration credits David with a Co-authored-by trailer.
When committing an unchanged port, preserve the original Author (for example with
`git cherry-pick`). For adapted or combined commits, include the original source SHA
and `Co-authored-by: David NeSmith <git@ajdn.org>` in the commit message.

## Fixes applied

| Source commit | Change | Adaptation here |
| --- | --- | --- |
| [556ed2b](https://github.com/djnesmith/OpenShelf/commit/556ed2b2b9cb16ce66c6ea65fe4788b645bab570) | Drain subprocess stdout/stderr before checking exit status; flush the last unterminated output line. | Retain upstream ProcessFailure API; add output stress tests and close pipe writers on launch failure. |
| [207bc44](https://github.com/djnesmith/OpenShelf/commit/207bc4402d50e4ac3f1043576550f981600d9227) | Render and write PDF image pages individually. | Retain 1.4.0 image quality settings; OCR document ownership and per-page rendering are now also applied; PDF Images (f6ab6eb) renders and writes a page at a time too. |
| [309934c](https://github.com/djnesmith/OpenShelf/commit/309934c8badcf9195669ddfcab7073b56839abb6) | Reject XLSX output exceeding Excel’s row limit before building the table. | Apply CSV/TSV and writer checks; extend counting for CR/CRLF, BOM-marked UTF-16, quote rules and chunk boundaries; suggest CSV because Parquet is absent here. |
| [b7f0f32](https://github.com/djnesmith/OpenShelf/commit/b7f0f32311119fd16de0dbb65f228639c691ac9f) | Decode temporary ffmpeg PNGs before deleting them. | Test by saving the returned frame after the temporary file has gone. |
| [ab60495](https://github.com/djnesmith/OpenShelf/commit/ab604956ad1ff0d5665ab013ed1edc5191a01680) | Stop ffmpeg progress callbacks after the job finishes. | Retain original gate and regression test. |
| [81e412e](https://github.com/djnesmith/OpenShelf/commit/81e412e0071b81c752244118d7b27e62bb22ac34) | Share Core Image contexts for Resize and Remove Background. | Preserve unnamed ICC handling and compare rendered pixels. |
| [ab6afde](https://github.com/djnesmith/OpenShelf/commit/ab6afde1a1f17f4aa9d5d7fd11e320d23f84dae8) | Fit Add Background swatches in their window. | Test one-image and batch editor layouts. |
| [e24bfd8](https://github.com/djnesmith/OpenShelf/commit/e24bfd87fb0639f6b7bda96d7328a8e938b32d7c) | Give subprocesses an allowlisted environment. | Cover our current launch paths and Homebrew; also reject credential-like LC_* names; omit calibre-specific integration. |

The relocation portion of [a2c6d6f](https://github.com/djnesmith/OpenShelf/commit/a2c6d6f6bd07f4472d5551f7fccb8c7433eadc41)
(**David NeSmith <git@ajdn.org>**) is also applied; its shelf-selection wheel workflow has since been integrated: successful Moves update every shelf reference and schedule persistence.
The adaptation keeps the existing destination picker and collision behavior, returns
an explicit source-to-destination map, and additionally remaps selection anchors
and scroll targets. Regression tests cover successful and failed moves, preserved
selection, multiple shelf references, and Shift-selection after moving an anchor.

## Features applied

- **OCR** — David NeSmith’s [d0b71b4](https://github.com/djnesmith/OpenShelf/commit/d0b71b466e266074a6ec1d0fa72664b0a7357f28)
  plus the PDF lifetime and per-page rendering corrections in **207bc44**. Images,
  PDFs and mixed batches produce text or searchable PDF copies. Local adaptations
  propagate cancellation into the OCR worker, use partial PDF writes, and
  explicitly map rotated PDF pages into the output page. A bounded retry on
  supported CPU devices handles accelerator failures observed during concurrent
  media tests; a forced-failure test exercises that fallback. Blocking Vision work
  is queued outside Swift’s cooperative executor, with explicit cancellation, so
  concurrent jobs do not exhaust smaller runners’ worker pools. A 16-job
  concurrency regression exercises that path.
- **Shelf-selection wheel** — David NeSmith’s **a2c6d6f**. The global shortcut and
  menu item prefer the focused shelf, then the recent shelf when OpenShelf is
  active, and otherwise Finder. Store-URL injection (also present in David’s
  **45756ef**) isolates integration tests from the user’s saved shelves.
- **Numbered wheel shortcuts** — David NeSmith’s [e543433](https://github.com/djnesmith/OpenShelf/commit/e543433af1759c31da26233778e32368ea285a08).
  Command reveals numbered wedges, Command-number runs one, Command-0 pages.
  Adapted to preserve 1.4.0’s Option-to-configure behavior using event modifiers;
  unrelated Command shortcuts and plain number keys pass through.
  (Since wheel search, a plain number starts a search instead.)
- **Wheel search and labels** — David NeSmith’s later fork commits, see below.
- **PDF pages as images** — David NeSmith’s **f6ab6eb**, see below.

## "Recommended next" media and image features applied

Ported on 2026-12-09 onto `main` at 680e28f (after 1.10.0), on the branch
`port/fork-media-features`. All six commits port; each is an adaptation, not
a plain cherry-pick, because upstream's editors now take several files and
the fork's Reverse, Mono, Loudness, Volume, Grayscale, Frame Rate and
Metadata tools (which the keep-format commits also touch) aren't here. Each
port keeps **David NeSmith** as its Git author and names its source commit.

| Source commit | Feature | Adaptation here |
| --- | --- | --- |
| [b97e541](https://github.com/djnesmith/OpenShelf/commit/b97e5415eec9aa1ab7b9556262c9e35efb5b1eaa) | Still Frame: save the frame at a chosen moment as a full-size PNG or JPEG. | Batch editor (filmstrip, each video its own moment or Same for all); a time field beside the slider; times past a shorter video's end take its last frame; JPEGs named `.jpg`. Tests add the ffmpeg fallback. |
| [83e530c](https://github.com/djnesmith/OpenShelf/commit/83e530c962a579f5ff03e26363d738c2b918318d) | Fit Size: a video or audio copy under 10/25/50 MB or any size. | Uses the shared batch export: files already under the size are counted as left alone instead of stopping the batch. The written copy is measured, made again aiming lower when it overshoots, and never saved over the size. Silent video gives all bits to the picture. Needs ffprobe as well as ffmpeg; `FileTool.available` takes the tools so wheel tests don't depend on the Mac. |
| [b9382f1](https://github.com/djnesmith/OpenShelf/commit/b9382f1a174d7231fbfdb65144e9520d49fe6288) | Crop to Subject in the Crop editor. | With Same for all, each image is cropped around its own subject and Same for all turns off. Objectness saliency first, attention saliency only when focused (attention alone covers most of a plain picture). No clear subject: crop unchanged, with a status line, rather than an error. Vision off the main thread. |
| [74466c7](https://github.com/djnesmith/OpenShelf/commit/74466c79b3f89382d2da1ac8d517622f8297b58c) | Keep an audio file's format when editing (Trim, Split, Speed). | Without the fork-only filters. Lossy sound kept in its own format is cut by stream copy first (ffmpeg's built-in Vorbis encoder crashed on a cut Ogg). The toast note is shortened to one line and shown for single files too (`SaveOutcome.formatNote`); batch editors pass their sources. |
| [f67fca7](https://github.com/djnesmith/OpenShelf/commit/f67fca74a5775248dea408bb51e46a0974cfc5d2) | Keep a video's container and codecs (HEVC, ProRes profile, MPEG-4, sound codecs). | Without the fork-only filters; Mute is tested instead; shorter codec note. |
| [258b3e3](https://github.com/djnesmith/OpenShelf/commit/258b3e34e5d418426eaa1bd35bf459e6d39ac400) | Edit MKV, WebM and AVI through ffmpeg, keeping their format. | Without the fork-only filters; tests add Split, Compress, Fit Size and Merge on these files. |

Before the keep-format commits, a local commit recorded which format each
existing edit saved (`EditOutputFormatTests`); the keep-format commits then
changed only the two expectations they mean to change (MP3 edits stay MP3,
a cropped HEVC stays HEVC).

### Local validation of the media batch

- `swift test` with Xcode: **728 tests in 145 suites passed** (twice in a
  row), with 20 conditional skips. ffmpeg 8 from Homebrew ran every media
  end-to-end test, including MKV/WebM/AVI edits, ProRes HQ profiles, Fit Size
  under 1 MB and 200 KB, and the editors' loading of ffmpeg-only files.
- `OPENSHELF_TOOL_TESTS=1 swift test`: 728 passed with 17 skips. One run
  out of two had `cancellingTheFallbackStopsAndLeavesNothing` miss its
  3-second cancel window while calibre and whisper.cpp kept the cores busy,
  the timing interference that makes those tests opt-in; it passed on rerun.
- Not checked here: the editors' look and behaviour in the running app.

## PDF pages as images applied

Ported on 2026-12-09 onto `main` at 4e77de8, on the branch
`port/fork-pdf-pages-images`, as one adapted commit with **David NeSmith**
as its Git author, naming its source commit.

| Source commit | Feature | Adaptation here |
| --- | --- | --- |
| [f6ab6eb](https://github.com/djnesmith/OpenShelf/commit/f6ab6eb738e3faa3d166188f77b46253870a4e9f) | Tools wheel → Images: chosen pages of a PDF ("1-3, 7", empty for all) as PNG or JPEG at 72, 150, 300 or 600 dpi, saved as "Name Page N.png". | `PDFConversion.renderPage` made non-private as in the fork, and Split's `PDFTools.ranges` parses the pages (no second parser). A batch editor like Split: offered for several PDFs too, with a filmstrip and Same for all (one page list read against the longest PDF and cut to each); locked PDFs and PDFs with none of the pages are left out and counted. JPEG uses Settings → Output's JPEG quality (`pageQuality`, else 92%, as the Convert wheel's PDF → JPG) instead of a fixed 0.92, and is named `.jpg`. Default 300 dpi, the Convert wheel's resolution. Pages drawn and written one at a time inside an autorelease pool, and a page over 150 million pixels (A1 and larger at 600 dpi) is drawn smaller in proportion; the drawn resolution is recorded in the image. A summary shows the first chosen page's size in pixels; the progress bar and cancel-on-close come from the shared batch export. Tests adapt the fork's two and add more (below). |

### Local validation of the PDF pages batch

- `swift test` with Xcode: **806 tests in 154 suites**, 20 conditional skips.
  `PDFPageImagesTests` (12) adapt the fork's two tests and cover page
  selection (empty for all, Split's messages, one list cut to each PDF),
  dpi → pixel size (Letter at 72–600 dpi, A4 rounding, the memory cap on
  A0 at 600 dpi, turned pages), naming (`Name Page N.png`, `.jpg`, no
  overwrites), recorded resolution, progress, locked PDFs and the JPEG
  quality setting. With the Mac shared by other jobs (load average about
  40 on 8 cores), whole-suite runs had `MediaFallbackEndToEndTests`'
  cancellation tests miss their timing windows, the interference noted for
  the media batch above; the rest of the suite passed (790 in 153 suites)
  and that suite passed on its own (16), twice.
- Not checked here: the editor's look and behaviour in the running app.
## Extra formats applied
`port/fork-extra-formats`, one commit per feature. Each keeps **David
NeSmith** as its Git author and names its source commit; each is adapted
rather than cherry-picked, because the fork's catalog (data files, ebooks,
APNG, Parquet) and test files differ from upstream's.
| [fe9573e](https://github.com/djnesmith/OpenShelf/commit/fe9573e563e91f3e3ebef2c972aab91ffc72e136) | Pack folders and files as TAR.XZ and 7Z with macOS's bsdtar; UNZIP unpacks them. | **TAR.ZST dropped:** bsdtar runs an external `zstd` for it ("Can't launch external program: zstd" on a Mac without Homebrew's zstd). Shortcuts' Convert Files packs several files into one TAR.XZ or 7Z; Settings → Wheels can't hide them, like ZIP. Folder wheel: ZIP, TAR, TAR.GZ, TAR.XZ, 7Z (one page). |
| [7020449](https://github.com/djnesmith/OpenShelf/commit/70204498871eb16cb8b800507fbc44b05c235e4f) | Subtitles to and from ASS, and to TTML, with ffmpeg; SSA files read. | **SSA output dropped:** ffmpeg's SSA writer gives ASS's v4.00+ dialect under an .ssa name, which strict SSA readers reject; SSA files still convert. TTML is output only (ffmpeg can't read it). Settings → Wheels and Shortcuts list ASS and TTML. Every subtitle wheel fits on one page. |
| [e684f12](https://github.com/djnesmith/OpenShelf/commit/e684f12857ccd37dbcf75da8208a486fd9f88c0e) | Tools wheel → Loop: how many times a GIF plays, through ImageIO. | Kept as a Tools tool, not an Output setting (those only shape Convert-wheel output, and a GIF's Convert wheel has no GIF). Loop is last in the image tools' order so nothing moves: last wedge of page 2 for one GIF, page 3 for several (after Combine). Saves off the main thread; GIFs already playing that often are left alone. |
| [0b6f8df](https://github.com/djnesmith/OpenShelf/commit/0b6f8dff3422b8e84a2865606f8d63441f8f6695) (icon part) | ICNS (via `/usr/bin/iconutil`) and ICO from an image. | Two Convert formats instead of one Icon tool saving both: the Tools wheel stays as it was, either can be hidden, Shortcuts can make them. They follow DOCX on page 2 of the image wheel, so no format moves; a GIF's wheel (with WebP) is exactly 12. ICO holds 16, 24, 32, 48, 64 and 256 px (ImageIO writes at most six images per ICO). iconutil writes a hidden partial file moved into place (`MediaTools.partialURL`) instead of the fork-only `PartialFile`. **APNG not ported.** |
### Local validation of the extra formats
- Round trips on the real tools: folders and several files packed as TAR.XZ
  and 7Z with `/usr/bin/tar`, identified by file(1), and unpacked again
  without Finder's files; SRT → ASS → SRT with Homebrew's ffmpeg 9 keeps every
  cue and timing, a v4 SSA file becomes ASS and WebVTT, SRT becomes TTML that
  parses as XML; a GIF's loop count read back through ImageIO and in its
  NETSCAPE block; the ICNS unpacked with iconutil (every member at its size)
  and every ICO size read back.
- `swift test` with Xcode: **812 tests in 157 suites**, 20 conditional skips.
  On a heavily loaded Mac (load average over 100, other builds running) the
  two timing-bound cancel tests in `MediaFallbackEndToEndTests` missed their
  windows, and in one run AVFoundation raised "Cannot call
  exportAsynchronously… more than once" from `MediaTools.export` when a cancel
  landed before the export started; neither touches these formats, and the
  suite passed on its own (34 tests, with the new ones). Every other test
  passed.
- Not checked here: the Loop editor's look in the running app.
## ffmpeg media tools applied
`port/fork-media-tools`. All five port; none cherry-picks cleanly, because
upstream lacks the fork's Reverse, Grayscale, Frame Rate and Export tools
that share their files, and its edits now keep their file's format. Each
port keeps **David NeSmith** as its Git author and names its source commit.
The audio order of the Tools wheel is a local commit.
| [8e3ee6c](https://github.com/djnesmith/OpenShelf/commit/8e3ee6c7f78b08687be9e3fd8b0169bb35f5fa60) | Metadata: a copy of a video without tags, chapters, cover, data tracks or encoder tag, by stream copy. | Only the `stripMetadata` part of `MediaFilters.swift`; named with `MetadataSuffix` ("Name Clean.mp4"); HEVC keeps its hvc1 tag. A wedge on video only: audio files get it as Tags → Remove All. |
| [18c4a86](https://github.com/djnesmith/OpenShelf/commit/18c4a869b535cf4572755f31756b8f110cf3e0e6) | Volume: ±20 dB with a limiter at −1 dBFS. | Sound re-encoded through `soundPlan`, so an MP3 stays an MP3 at its bitrate (the fork made M4A of all but WAV, AIFF and FLAC) and an audio file keeps its tags and cover. The editor uses the shared batch export, so the toast names a format change; a file without sound says so. |
| [927e854](https://github.com/djnesmith/OpenShelf/commit/927e8542fa9d4b477d0391bcd9a0f6e77c9fb056) | Loudness: one-pass loudnorm to −16 LUFS. | A mode of the Volume editor (Louder or Quieter / Even Out) instead of a wedge of its own, so a video's wheel stays at two pages and one audio file's at one; keeps the format like Volume. |
| [56220fa](https://github.com/djnesmith/OpenShelf/commit/56220fa04cf4ffed229487e74e4e7174ebe5e4cd) | Mono: an audio file mixed to one channel. | Written through `KeepFormat` (MP3, Ogg, Opus and CAF keep their format; tags and cover kept); only Vorbis from ffmpeg's stereo-only encoder becomes M4A, and the toast says so. A mono file says it already is. |
| [01bfaa5](https://github.com/djnesmith/OpenShelf/commit/01bfaa5f2f939a82586f78639d02d4642949cfdf) | Tags: audio tags and cover art for one or several files, "Mixed" where they differ. | A copy by default ("Name Tagged"); the in-place option writes in a temporary folder on the same volume and swaps the file in with `FileManager.replaceItemAt`, so a failure leaves the original untouched. Remove All strips everything as Metadata does. Ogg and Opus tags are read from and written to the sound stream. Cover controls only for MP3, M4A and FLAC, showing a single file's cover. The fork's Compress wheel ranking and its ROADMAP and FORK-FEATURES edits are left out. |
**Wheel layout.** With ffmpeg and ffprobe, one video has 11 tools on two
pages: Trim, Compress, Fit Size, Crop, Rotate, Split; then Speed, Mute,
Still, Volume, Metadata. Several videos add Merge and fill both pages (12).
One audio file has seven tools (Trim, Speed, Split, Volume, Mono, Tags, Fit
Size) and its wheel doesn't page; several add Merge and page, with Merge,
Trim, Volume, Tags, Split and Speed first and Mono and Fit Size after More
(`WheelOrdering.audioTools`). The fork's separate Loudness and audio Metadata
wedges would have paged one audio file's wheel and given several videos a
third page holding one wedge.
### Local validation of the media tools
- `swift test` with Xcode: **817 tests in 155 suites passed**, with 20
  conditional skips (794 before; the new suites are `MediaFilterTests` and
  `AudioTagsTests`). ffmpeg 9 from Homebrew ran every new end-to-end test:
  Metadata on MP4, M4A, a covered MP3 and MKV; Volume ±6 and +20 dB (peak held
  under −0.9 dBFS in a 24-bit WAV that stays 24-bit), an MP3 kept at 192 kbps
  with its tags and cover; Even Out to −16 ± 1.5 LUFS on WAV, MP3 and MP4;
  Mono on M4A, MP3 and FLAC; Tags round trips on MP3, M4A, FLAC, Ogg Opus and
  WAV, cover replace and remove, Remove All as a copy and in place, a kept
  creation date, and a failed in-place change leaving the original
  byte-for-byte.
- The Mac was shared with other agents (load average 30–48). Earlier full
  runs failed only in `MediaFallbackEndToEndTests`: the cancel-timing tests,
  which also failed on unchanged `main` in two runs here, and once that
  suite's fixtures, whose clean-up deletes every
  `openshelf-fallback-fixtures-*` folder in the shared temporary folder, so
  concurrent runs by other agents remove each other's. With `TMPDIR` set to a
  private folder, that suite passes alone and the whole suite passed.
- Not checked here: the editors' look and behaviour in the running app.

## Commit-by-commit disposition

“Candidate” means potentially useful, not approved for inclusion or verified locally.
Remaining feature candidates are separate from the applied fixes and features above.

| Commit | Original author | Change | Disposition |
| --- | --- | --- | --- |
| [28bb48c](https://github.com/djnesmith/OpenShelf/commit/28bb48ca20460f3712d1a88b0251d7ac624e993c) | David NeSmith | Remove Sparkle in-app updates | Do not port: removes upstream’s signed update mechanism to suit a fork. |
| [f036332](https://github.com/djnesmith/OpenShelf/commit/f0363323fc99d17b0b4934fd4b8bde68f81c72eb) | David NeSmith | Sign with David's Apple Development identity | Do not port: personal signing identity and bundle identifier. |
| [b97e541](https://github.com/djnesmith/OpenShelf/commit/b97e5415eec9aa1ab7b9556262c9e35efb5b1eaa) | David NeSmith | Save a still frame from a video | Applied: Still Frame, as a batch editor with a time field. |
| [e92b999](https://github.com/djnesmith/OpenShelf/commit/e92b9992f2c16f587cac2449958519d0d8b81502) | David NeSmith | Reverse video and audio | Candidate: additive feature; requires its own integration and regression testing. |
| [8e3ee6c](https://github.com/djnesmith/OpenShelf/commit/8e3ee6c7f78b08687be9e3fd8b0169bb35f5fa60) | David NeSmith | Strip metadata from video and audio | Applied: Metadata on video; on audio as Tags → Remove All. |
| [56220fa](https://github.com/djnesmith/OpenShelf/commit/56220fa04cf4ffed229487e74e4e7174ebe5e4cd) | David NeSmith | Mix audio down to mono | Applied: Mono, keeping the file's format. |
| [927e854](https://github.com/djnesmith/OpenShelf/commit/927e8542fa9d4b477d0391bcd9a0f6e77c9fb056) | David NeSmith | Even out loudness to -16 LUFS | Applied: Even Out, a mode of the Volume editor. |
| [911be86](https://github.com/djnesmith/OpenShelf/commit/911be862f5ab638800d49d4d2329f9402098821d) | David NeSmith | Flip video vertically and make it grayscale | Candidate: additive feature; requires its own integration and regression testing. |
| [4cd1c39](https://github.com/djnesmith/OpenShelf/commit/4cd1c39ba17d1e3728574be8af1c4aacb1eacf75) | David NeSmith | Convert ebooks with calibre | Candidate: additive feature; requires its own integration and regression testing. |
| [e5e1b51](https://github.com/djnesmith/OpenShelf/commit/e5e1b51216cfbf1c7ed5c01ccd943f6619c1dd3f) | David NeSmith | Convert markup documents with pandoc | Candidate: pandoc conversion; retain sandbox and document linked-resource limits. |
| [946b13a](https://github.com/djnesmith/OpenShelf/commit/946b13a548be61854c373424f0ee66d3c644bdd5) | David NeSmith | Convert data files: JSON, YAML, XML, property lists, CSV | Candidate: additive feature; requires its own integration and regression testing. |
| [18c4a86](https://github.com/djnesmith/OpenShelf/commit/18c4a869b535cf4572755f31756b8f110cf3e0e6) | David NeSmith | Make video and audio louder or quieter | Applied: Volume, keeping the file's format. |
| [d0b71b4](https://github.com/djnesmith/OpenShelf/commit/d0b71b466e266074a6ec1d0fa72664b0a7357f28) | David NeSmith | Recognise text in images and scanned PDFs | Applied with PDF ownership, per-page rendering, cancellation and rotation tests. |
| [9314e81](https://github.com/djnesmith/OpenShelf/commit/9314e81593284a43bfcf9c8b6c87081e3a86ed3b) | David NeSmith | Transcribe audio and video on this Mac | Candidate: on-device transcription; depends on recognizer availability, permissions and language support. |
| [83e530c](https://github.com/djnesmith/OpenShelf/commit/83e530c962a579f5ff03e26363d738c2b918318d) | David NeSmith | Fit video and audio under a size | Applied: Fit Size, with the written size checked and one lower retry. |
| [ebe700d](https://github.com/djnesmith/OpenShelf/commit/ebe700d9429565cf3c9bc7f5882ad276a7679bb6) | David NeSmith | Compress audio at a chosen bitrate | Candidate: additive feature; requires its own integration and regression testing. |
| [f6ab6eb](https://github.com/djnesmith/OpenShelf/commit/f6ab6eb738e3faa3d166188f77b46253870a4e9f) | David NeSmith | Save chosen PDF pages as images at a chosen resolution | Applied: Tools wheel → Images, as a batch editor; JPEG at Settings → Output's quality. |
| [b9382f1](https://github.com/djnesmith/OpenShelf/commit/b9382f1a174d7231fbfdb65144e9520d49fe6288) | David NeSmith | Crop to the subject Vision finds | Applied: Crop to Subject, per image in a batch; says when there is no clear subject. |
| [cc96f17](https://github.com/djnesmith/OpenShelf/commit/cc96f1751e2d8211e56f8ad78ee09942b9eb9482) | David NeSmith | Change a video's frame rate | Candidate: additive feature; requires its own integration and regression testing. |
| [e684f12](https://github.com/djnesmith/OpenShelf/commit/e684f12857ccd37dbcf75da8208a486fd9f88c0e) | David NeSmith | Set how many times a GIF plays | Applied: Tools wheel → Loop on GIFs. |
| [0b6f8df](https://github.com/djnesmith/OpenShelf/commit/0b6f8dff3422b8e84a2865606f8d63441f8f6695) | David NeSmith | Make icons, and animated PNGs from GIFs and video | Icons applied as Convert-wheel ICNS and ICO; APNG not ported. |
| [d5dc473](https://github.com/djnesmith/OpenShelf/commit/d5dc473ac18d6232abbb49da329c094ffbf2663f) | David NeSmith | Export video in a chosen codec: H.264, HEVC, AV1, VP9, ProRes | Candidate: additive feature; requires its own integration and regression testing. |
| [37100fe](https://github.com/djnesmith/OpenShelf/commit/37100fee2c215a9613f58e8c4d1fc5c2e1b38152) | David NeSmith | Export audio as AAC, ALAC, CAF, PCM or Vorbis | Candidate: additive feature; requires its own integration and regression testing. |
| [fe9573e](https://github.com/djnesmith/OpenShelf/commit/fe9573e563e91f3e3ebef2c972aab91ffc72e136) | David NeSmith | Pack folders and files as tar.xz, tar.zst and 7z | Applied: TAR.XZ and 7Z; TAR.ZST dropped (needs an external zstd). |
| [7020449](https://github.com/djnesmith/OpenShelf/commit/70204498871eb16cb8b800507fbc44b05c235e4f) | David NeSmith | Convert subtitles to and from ASS, SSA and TTML | Applied: ASS in and out, SSA in, TTML out. |
| [ec3644a](https://github.com/djnesmith/OpenShelf/commit/ec3644ae8cea61dad44deaae0bb640583d802704) | David NeSmith | Export video as MPEG, TS, M2TS or VOB, and sound as MKA | Candidate: additive feature; requires its own integration and regression testing. |
| [c953578](https://github.com/djnesmith/OpenShelf/commit/c9535785ac0cb244b97f2887777a04d30aed606d) | David NeSmith | Write JPEG XL with cjxl | Candidate: additive feature; requires its own integration and regression testing. |
| [e31f6ad](https://github.com/djnesmith/OpenShelf/commit/e31f6adc25cf89da7bd51d8c87a76e781082c603) | David NeSmith | Convert Parquet and SQLite | Candidate: Parquet/SQLite conversion; keep safe mode, extension restrictions and Excel limit checks. |
| [2242aa9](https://github.com/djnesmith/OpenShelf/commit/2242aa9c3e944ad9e4a079c0330a10613ca4136b) | David NeSmith | Run calibre without the GPU | Defer: calibre crash fix; bring with ebook conversion. |
| [e24bfd8](https://github.com/djnesmith/OpenShelf/commit/e24bfd87fb0639f6b7bda96d7328a8e938b32d7c) | David NeSmith | Give every child process a minimal environment | Applied/adapted in this working tree; original author credited below. |
| [755a174](https://github.com/djnesmith/OpenShelf/commit/755a1743bea87c76ca189c38c805825258df02a9) | David NeSmith | Open new shelves expanded | Preference change: expanded shelves by default, rather than a bug fix. |
| [45756ef](https://github.com/djnesmith/OpenShelf/commit/45756efd6e31a547596f4cc9e419b2affb2d7751) | David NeSmith | Hide Shelves, and Show Shelves to bring them back | Applied: cherry-picked, then adapted for edge tabs, watched folders and the wheel shortcut; see below. |
| [74466c7](https://github.com/djnesmith/OpenShelf/commit/74466c79b3f89382d2da1ac8d517622f8297b58c) | David NeSmith | Keep an audio file's format when editing it | Applied to Trim, Split and Speed; lossy cuts copied; fork-only filters left out. |
| [f67fca7](https://github.com/djnesmith/OpenShelf/commit/f67fca74a5775248dea408bb51e46a0974cfc5d2) | David NeSmith | Keep a video's container and codecs when editing it | Applied to Trim, Split, Speed, Crop, Rotate and Mute; fork-only filters left out. |
| [b7f0f32](https://github.com/djnesmith/OpenShelf/commit/b7f0f32311119fd16de0dbb65f228639c691ac9f) | David NeSmith | Read ffmpeg's frames before deleting them | Applied/adapted in this working tree; original author credited below. |
| [ab60495](https://github.com/djnesmith/OpenShelf/commit/ab604956ad1ff0d5665ab013ed1edc5191a01680) | David NeSmith | Drop ffmpeg progress that arrives after the job ends | Applied/adapted in this working tree; original author credited below. |
| [258b3e3](https://github.com/djnesmith/OpenShelf/commit/258b3e34e5d418426eaa1bd35bf459e6d39ac400) | David NeSmith | Edit MKV, WebM and AVI with ffmpeg, keeping their format | Applied: MKV, WebM and AVI get the Tools wheel with ffmpeg. |
| [e543433](https://github.com/djnesmith/OpenShelf/commit/e543433af1759c31da26233778e32368ea285a08) | David NeSmith | Run keyboard-wheel wedges with ⌘ and a number | Applied with paging, pass-through and Option-to-configure integration tests. |
| [aaf2e3f](https://github.com/djnesmith/OpenShelf/commit/aaf2e3f3278a774eb31df760613a9d6454a21494) | David NeSmith | Convert EDN to and from JSON and YAML with jet | Candidate: additive feature; requires its own integration and regression testing. |
| [4fb8b48](https://github.com/djnesmith/OpenShelf/commit/4fb8b4864acae4355ae6e2908fea8b7daf9ddc34) | David NeSmith | Open folders in iTerm2 when it's installed | Candidate: iTerm preference; consider whether automatic app selection fits upstream. |
| [9237917](https://github.com/djnesmith/OpenShelf/commit/923791765de9aa4160c7df8f95ef688336a453d9) | David NeSmith | Copy Name, next to Copy Path | Candidate: Copy Name; small independent addition, but adds Actions-wheel paging. |
| [9dcc640](https://github.com/djnesmith/OpenShelf/commit/9dcc64087f8aa6d67a39e08ca1afa2adf67336b7) | David NeSmith | Copy to a chosen folder, like Move | Not ported: Copy stays on the clipboard. (634e18d and 62488c2 were ported for Move only.) |
| [634e18d](https://github.com/djnesmith/OpenShelf/commit/634e18d288bf47b761cee285bb718c74dac0764a) | David NeSmith | Ask about name clashes when moving or copying | Applied to Move only: Keep Both, Replace (to the Trash) or Skip, with Apply to all; shelves follow. See “Move improvements applied”. |
| [a2c6d6f](https://github.com/djnesmith/OpenShelf/commit/a2c6d6f6bd07f4472d5551f7fccb8c7433eadc41) | David NeSmith | Open the wheel shortcut on selected shelf items | Applied: shelf-selection wheel and Move reference repair; preserve upstream selection anchors and persistence. |
| [207bc44](https://github.com/djnesmith/OpenShelf/commit/207bc4402d50e4ac3f1043576550f981600d9227) | David NeSmith | Render PDF pages one at a time | Applied/adapted in this working tree; original author credited below. |
| [309934c](https://github.com/djnesmith/OpenShelf/commit/309934c8badcf9195669ddfcab7073b56839abb6) | David NeSmith | Refuse Excel output past Excel's row limit | Applied/adapted in this working tree; original author credited below. |
| [556ed2b](https://github.com/djnesmith/OpenShelf/commit/556ed2b2b9cb16ce66c6ea65fe4788b645bab570) | David NeSmith | Never lose a tool's last output | Applied/adapted in this working tree; original author credited below. |
| [81e412e](https://github.com/djnesmith/OpenShelf/commit/81e412e0071b81c752244118d7b27e62bb22ac34) | David NeSmith | Share Core Image contexts between editor renders | Applied/adapted in this working tree; original author credited below. |
| [d015597](https://github.com/djnesmith/OpenShelf/commit/d015597bb525f0b9500313d7ae3bf883145478d1) | David NeSmith | Add FORK-FEATURES.md: what the fork adds over upstream | Reference only: fork inventory; Git history is the source for this review. |
| [c0d67ee](https://github.com/djnesmith/OpenShelf/commit/c0d67ee16b7db22148e6bbd3b1d1dde278a8488b) | David NeSmith | Pretty Print source files | Candidate: source formatting; retain stdin input, isolated working folder and explicit configuration. |
| [85d04a5](https://github.com/djnesmith/OpenShelf/commit/85d04a59aa20c0efa4ac3b2d602c52aa7a72231c) | David NeSmith | List every tool in Settings and name it when it's missing | Bring alongside new external tools: discovery UI and missing-tool messages. |
| [3044e8d](https://github.com/djnesmith/OpenShelf/commit/3044e8dfe011a956e1e039e037cdff7640de2d44) | David NeSmith | Fit the Export sheet's formats and codecs | Defer: fixes clipping in the fork-only Export editor; bring with that feature. |
| [2909710](https://github.com/djnesmith/OpenShelf/commit/2909710bfe91e6ae00e63b67d01c704feefb81b9) | David NeSmith | Merge upstream 1.4.0: output settings, and editing several files at once | Reference only: upstream merge; retain our batch editors and output settings. |
| [ab6afde](https://github.com/djnesmith/OpenShelf/commit/ab6afde1a1f17f4aa9d5d7fd11e320d23f84dae8) | David NeSmith | Fit the Add Background swatches in their window | Applied/adapted in this working tree; original author credited below. |

## Later fork commits applied

Fork commits from after this review’s fork base, ported on 2026-12-09 with
`git cherry-pick`, so **David NeSmith <git@ajdn.org>** remains the author.

| Commit | Change | Adaptation here |
| --- | --- | --- |
| [3c6eae9](https://github.com/djnesmith/OpenShelf/commit/3c6eae9f25842e315ac5a6aa35dace3bf36894b0) | Search on the wheel: type to narrow the wedges. | Keyboard wheels only; searches every page of Convert, Tools and Actions. Dropped the fork-only text wheel hunks (`TextWheel`, `SelectedTextController`, its `presentForKeyboard(items:)` entry point and keyword table) and the fork’s FORK-FEATURES.md and ROADMAP.md edits. Tests rewritten against the file wheels, adding later-page, More/Back, restored-page and drag-wheel cases. |
| [b7e3a42](https://github.com/djnesmith/OpenShelf/commit/b7e3a42d53112a66428ed6fdca967c76504b8173) | Long wedge names wrap to two lines instead of running off. | Source unchanged; tests measure the file wheels’ names only. On main only “Add to Shelf” wraps; other names keep their size. |
| [a101065](https://github.com/djnesmith/OpenShelf/commit/a1010656e7dd9a797a5f6bf1c8159fd401185d99) | The label and search bar above the wheel always fit the panel. | Source unchanged; tests use made-up long wheel names in place of the fork’s copied-text wheel names. |

## Metadata › Clean privacy fix applied

Ported on 2026-12-09 onto `main` at 4e77de8 (after 1.10.0), on the branch
`port/fork-metadata-clean-fix`. On 1.10.0, Remove Metadata could leave
identifying data in its copies: with "Keep orientation and colour profile"
(the default) a lossless PNG copy kept `caBX` (C2PA Content Credentials) and
`tEXt`/`iTXt`/`zTXt` chunks, and a lossless TIFF copy kept ImageDescription
and Artist, while the leftover check (ImageIO properties only) called them
clean; and a re-encode kept only the first frame of an animated GIF or APNG,
or of a multi-page TIFF. Both commits are `git cherry-pick`s, so
**David NeSmith <git@ajdn.org>** remains the author. The fork's “Tools › Clean”
tool (72a6993) is fork-only and not part of this.

| Commit | Change | Adaptation here |
| --- | --- | --- |
| [5238589](https://github.com/djnesmith/OpenShelf/commit/523858995ec217034af4a4e954f1f51fa330c0a2) | `MetadataContainers` walks PNG chunks, JPEG segments, GIF blocks and TIFF tags; anything found sends the copy to the re-encode, and anything left after that stops it. | Unchanged. |
| [4ae34f1](https://github.com/djnesmith/OpenShelf/commit/4ae34f10c02044bd5c5e0ca705309976d7268b04) | Every frame kept with its delay and loop count; a JPEG segment length of 0 or 1 no longer crashes the walker; WebP chunks, a C2PA (JUMBF) box in HEIC/AVIF, EXIF thumbnails and lone extended XMP are found; the file is read memory-mapped. | Source unchanged; the FORK-FEATURES.md entry is left out (recorded here instead). |

A local follow-up commit (Co-authored-by David) adjusts 4ae34f1's frame copy:
an animated WebP, saved as APNG because ImageIO can't write WebP, keeps its
delays and loop count; a multi-page TIFF's pages keep their orientation tag
(the frames aren't turned upright, so turned pages came out sideways); and a
format that holds one image only (JPEG) saves the first image instead of
failing. Tests for each fail without it.

### Local validation of the Metadata › Clean fix

- New and ported tests in `MetadataContainerTests` use files made in the
  test: a PNG with `caBX`, `tEXt`, `iTXt` and `zTXt` (cleaned with the profile,
  orientation and pixels kept); a TIFF with ImageDescription and Artist; a
  3-frame GIF, APNG and animated WebP and a 2-page TIFF keeping their frame
  counts and timing; turned TIFF pages; JPEG segment lengths of 0 and 1;
  WebP C2PA/XMP chunks, a JUMBF box in HEIC, an EXIF thumbnail and lone
  extended XMP.
- False-positive check, not committed: Clean (both settings) ran on 36 real
  camera and phone files: iPhone HEIC and HDR JPEG (with gain map), Nokia
  HEIF and HDR HEIF, Nokia and Jolla JPEGs, Canon, Nikon, Pentax, Panasonic,
  Samsung, Fujifilm, Konica Minolta and Reconyx JPEGs (EXIF thumbnails, MPF,
  IPTC, GPS, maker notes), the eight-orientation set, and WebP, PNG and TIFF
  made from them with `cwebp -metadata all` and `sips` (samples from
  github.com/ianare/exif-samples). Every copy was saved, and ImageIO and the
  byte check found nothing in any of them; no “couldn't remove”.
- Behaviour change to expect: files ImageIO alone called clean can now get a
  copy, e.g. a PNG whose only extra is a text chunk, or a WebP whose EXIF
  holds just the orientation (saved as PNG, as before for WebP).
- `swift test` with Xcode: **807 tests in 154 suites**. With the Mac shared
  by other test runs (load average 30–70), `MediaFallbackEndToEndTests`
  failed in full runs: its fixture setup deletes every
  `openshelf-fallback-fixtures-*` folder in the temporary folder, so
  concurrent runs delete each other's fixtures, and its cancel tests have a
  3-second window. With a private `TMPDIR`, the other 791 tests passed in one
  run and that suite's 16 in the next; an earlier full run of the two
  cherry-picks passed all 805 then present.
- Not checked, as in the fork: data after a PNG's IEND or inside a JPEG's
  image data, and BigTIFF. Not checked here: the tool in the running app.
## Move improvements applied
Ported on 2026-12-09 on the branch `port/fork-move-improvements`, with
`git cherry-pick -x`, so **David NeSmith <git@ajdn.org>** remains the author of
both commits. Both are adapted to Move only: on main, Copy puts the files on the
clipboard and has no folder picker, and the fork's Copy to a chosen folder
([9dcc640](https://github.com/djnesmith/OpenShelf/commit/9dcc64087f8aa6d67a39e08ca1afa2adf67336b7)),
which 634e18d builds on, is not ported.
| Source commit | Change | Adaptation here |
| [634e18d](https://github.com/djnesmith/OpenShelf/commit/634e18d288bf47b761cee285bb718c74dac0764a) | Ask about name clashes instead of failing: Keep Both, Overwrite or Cancel, with Apply to all. | Move only; buttons are Keep Both (default), Replace (destructive) and Skip (Esc). Replace puts the existing item, a folder whole, in the Trash; it is never deleted, and a folder holding the moved item is never replaced. Keep Both uses `OutputNaming.uniqueURL`, now able to keep a hidden name hidden. Moving into the item's own folder does nothing. `FileActions.move` still returns the source-to-destination map: shelves follow Keep Both and Replace, skipped and failed items keep their references, and a replaced path is left with one shelf item (the moved one), which takes over the replaced item's selection, anchor and scroll target. Tests use a stand-in Trash, and one checks the real Trash. |
| [62488c2](https://github.com/djnesmith/OpenShelf/commit/62488c232489837a146842c5d06f2d02c45d5f29) | The Move and Copy folder picker opens on the last folder used. | Move only. Stored as a bookmark in UserDefaults (`moveLastFolderBookmark`), not a path, so a renamed or moved folder is still found; resolved without UI or mounting, so an ejected disk is never mounted. Falls back to the first file's folder when the folder is gone, in the Trash, replaced by a file, on an ejected disk, or the data is unreadable. Remembered only when a file was moved there. Tests include a disk image ejected after use. |
## Hide Shelves applied
[45756ef](https://github.com/djnesmith/OpenShelf/commit/45756efd6e31a547596f4cc9e419b2affb2d7751)
was ported on 2026-12-09 on the branch `port/fork-hide-shelves`, with
`git cherry-pick`, so **David NeSmith <git@ajdn.org>** remains its author.
The one conflict was in `ShelfManager`, which on main already took its store
URL and also tracks watched folders' shelves; both were kept. A second
commit adapts it, crediting David with `Co-authored-by`.
The menu keeps one item where main had Show Shelves: **Hide Shelves** while
shelves are in sight, **Show Shelves** while they're hidden. Main's Show
Shelves (bring every shelf forward, sliding docked ones out) is gone; a
shelf can still be brought forward from Open Shelves, or by its edge tab.
| Case | Behaviour |
| --- | --- |
| Hide | Every panel and edge tab ordered out at once, as with ⌘H; shelves stay open with their files, place, docked edge and view. |
| Show | Each comes back as it was; one tucked behind its edge comes back as its tab, one that was out comes back out (and tucks again as usual). |
| Persistence | `shelves.json` is written as usual while hidden, with a tucked shelf's on-screen frame. Hiding itself isn't saved: a relaunch shows every shelf. |
| New Shelf, Add to Shelf (wheel or Shortcuts), choosing a shelf in the menu | Brings every shelf back (the fork's choice). |
| Watched-folder arrivals, conversion results | Adaptation: added out of sight. A watched folder without an open shelf gets a new one, hidden with the rest; a tucked shelf's tab doesn't reappear when its count changes. The fork would show everything for a new watched-folder shelf only. |
| Hide during the slide behind the edge | Adaptation: the tab no longer appears when the slide ends. |
| Show after turning off hiding at the edge | Adaptation: a tucked shelf slides back out instead of showing its tab. |
| Wheel shortcut | Adaptation: hidden shelves' selections are ignored, so the shortcut uses Finder's. |
| Close All while hidden | Ends hiding. |
Tests (`HideShelvesTests`, on real shelf windows with a temporary store)
cover hiding and showing, saving while hidden, docked shelves out and
tucked, files added to a hidden tucked shelf, watched-folder arrivals, the
menu's shelf items, the wheel shortcut and Close All. `tuckBehindEdge()`
tucks a docked shelf without the slide so tests needn't move the pointer.

## Local validation of the fixes batch

- `make app` succeeded; `codesign --verify --deep --strict` validated the resulting
  `build/OpenShelf.app`. `git diff --check` also passed.
- Full Swift Testing suite: **485 tests reported in 103 suites, successful**, with
  16 conditional tests skipped (network/install tests, optional render tests and
  disabled native GIF cases). ffmpeg end-to-end cases and a real LibreOffice
  conversion ran successfully. See the test source for each condition.
- Included a 2,000-process concurrent error-output stress test, a 200-run final
  unterminated-line test, 40-page PDF memory check (rise below 700 MiB), image
  pixel comparisons, temporary-frame re-saving and one/batch editor layout tests.
- Baseline reproduction using an isolated archive of the original local HEAD:
  the final-output test failed on all 200 runs; Add Background measured 471 pt
  against a 460 pt window for both one and three images. Both pass with the fixes.
- Local SwiftPM could not load the unchanged manifest: the installed Command Line
  Tools' PackageDescription API has an interface/link mismatch. The full suite was
  instead compiled directly with Swift 6, the macOS 26 SDK, a testable OpenShelf
  library, the installed Testing framework and its macro plugin, then executed
  through Testing.__swiftPMEntryPoint. This tests all repository test sources;
  it does not claim that `swift test` succeeded on this toolchain.
- The direct test binary is `.build/local-tests/OpenShelfTests`; on this Mac it
  needs `DYLD_LIBRARY_PATH=/Library/Developer/CommandLineTools/Library/Developer/usr/lib`.
  The optional positional arguments to this locally generated runner filter test
  names as regular expressions. The normal project/CI command remains `swift test`.
- Pre-existing actor-isolation warnings in OutputSettingsTests remain outside this patch.

## Local validation of the feature batch

- Full suite: **502 tests reported in 107 suites, successful**, with the same
  16 conditional skips. Used the direct Swift Testing runner described above.
- Real Vision OCR produced searchable PDFs and text. Checks cover original PDF
  text retention, document lifetime, rotated pages, locked PDFs, preferred
  languages, cancellation cleanup, and a forced accelerator-failure CPU retry.
- Keyboard integrations cover numbered paging, unrelated shortcuts, plain digits,
  selected shelf URLs, and Option-Command-number output settings. Shelf-manager
  focus and recent-selection integration uses real temporary files and an isolated
  persistence URL; no user shelves are modified.
- `make app`, strict deep signature verification, and `git diff --check` succeeded.
- Rendered and visually checked the OCR editor and numbered wheel. Local previews:
  `build/feature-previews/ocr.png` and `build/feature-previews/wheel-shortcuts.png`.
- Original source attribution is retained above and in the imported OCR and test
  files. Release preparation and contributor credit are recorded in CHANGELOG.md.

## Release concurrency validation

The first 1.5.0 CI runs stopped making progress after OCR tests started and were
cancelled before publication. Vision's blocking work now runs on a dedicated
serial dispatch queue rather than Swift's cooperative executor. Cancellation is
passed explicitly to that worker. The full local suite passed with 502 tests;
all 10 OCR tests also passed with the strict cooperative executor setting,
including 16 simultaneous callers producing distinct, readable text outputs.

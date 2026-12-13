# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).


## Unreleased: stage display link

- Show mode's Stage tile can show the church's stage display controller (a separate program on the same Mac that
  drives the stage TV) instead of this app's own stage layout: the controller writes `stage-display.json` into this
  app's support folder with its stage page and status stream. The tile then shows that page live (exactly what the TV
  shows, messages included), the label shows the TV's state (TV on / TV off / dark / not found / controller off), and
  LIVE means the TV is showing it. Without the file nothing changes. `StageDisplayLink` (ChurchfrontKit, Swift 6)
  listens for status events and reconnects by itself; the page is a display-only web view.

## Unreleased: review fixes for the song catalog and stage display link

- Stage display link: only http(s) addresses on this Mac (127.0.0.1, ::1, localhost) are used from
  `stage-display.json`, so the controller's token is never sent elsewhere and the tile never shows an outside page;
  the tile's web view also refuses navigation off this Mac, plays no sound, and reloads if its page process ends.
  A lost controller now clears the TV state, so the tile is never left marked LIVE. After the controller
  (re)connects the tile reloads its page once (no polling). Event-stream lines are read with or without the space
  after the colon. `stop()` cancels the link. The page no longer reloads on every redraw when it redirects.
- Song catalog: adding one song writes its row and search entry in one transaction (a bulk import still uses one
  transaction overall). Songs with a title and no words are no longer taken for copies of each other. A catalog or
  Bible file that fails to open no longer closes its SQLite handle twice.
- VerseVIEW import: tags are removed before entities are decoded, so words such as "<" written as text survive.
- Manglish: a word ending in യ് followed by a joiner and punctuation drops the "u" like any other.
- A text's script tag no longer depends on dictionary order when two scripts tie (the non-Latin one wins).
- Toolbar before macOS 26: the right-hand margin is back to its earlier 14 points.

## Unreleased

### Added
- Song catalog (`Catalog/SongCatalog.swift`): one SQLite file for a large song library. Each song is kept as its words
  only, compressed (LZMA, about 740 bytes a song), with no styling; a fingerprint of the words refuses a second copy
  of the same song whatever its title, spacing, punctuation or Malayalam spelling, and keeps the other title. Search
  covers titles, other titles, every line and romanized lines (Malayalam, Manglish, English), ranked title first.
  Listings are read a page at a time, so library size does not affect memory or launch. A song becomes an ordinary
  presentation only when used. Measured on a real 6,739-song library: 12 MB, against about 110 MB as presentation files.
- Bible files (`Catalog/BibleStore.swift`): one SQLite file per translation with each book compressed (LZFSE); the KJV
  is 1.4 MB and a verse lookup unpacks one book. Romanized text is meant to be made at display time, not stored.
- Slides keep an optional romanized line for each line of the words (`Slide.roman`), for Manglish under Malayalam.
- VerseVIEW song library reader (`Import/VerseViewImport.swift`), read-only: verse numbers become verses, the first
  unnumbered slide the chorus and its repeats the sung order; romanized lines are paired when they line up; songs in
  old non-Unicode fonts are held back for conversion instead of being imported as unreadable text.
- Manglish (`ChurchfrontKit/Manglish.swift`): Malayalam script to the informal romanization people read (ente,
  paattu, chuvadukal), rule-based and deterministic. Against 50,361 hand-written Manglish lines it agrees on 93.8% of
  letters (30% of lines identical; the rest are mostly people's own variations such as th/tth and a/aa).
- Imported Malayalam songs get Manglish on every line: their own where it lines up, made automatically otherwise.
- Romanized lines are drawn under their lines, at 62% size, on every screen (`Slide.withRoman`, at draw time only),
  and the Presentation API's live-slide answer carries them as `roman` beside the documented fields.
- Liquid Glass on macOS 26 and later (`ChurchfrontKit/Glass.swift`): `glassGroup` and `GlassCluster` for the control
  layer only, never content (slides, video, outputs, the stage display). Earlier macOS draws the existing flat look.
  First use: the toolbar's three clusters (mode and look, transport, panes and outputs) each on a glass capsule.
- `CATALOG` self-test suite (made-up words only). `CUESCREENS_CATALOG_SAMPLE=<song db>` also imports a real library
  into a throwaway catalog and reports sizes and counts.

## 0.2.0 - 2026-12-01

### Added
- MIDI note map: notes select playlists and items, fire slides, clear layers and run macros.
- Presentation API: answers the requests documented for ProPresenter's network API on a port of its own, so
  playback and show apps built for that API can drive the app.
- Follow ProPresenter: shows the slide ProPresenter has live, read through its published API.
- `Tools/dev/run_selftests.sh`, contributor docs and a CI build.

### Changed
- Self-tests are compiled into debug builds only.
- The app's folders and NDI outputs use its name: a new library goes in Documents/Churchfront Screens, recordings in
  Movies/Churchfront Screens, and NDI outputs appear as "Churchfront Screens <name>". A Mac with an existing
  CueScreens folder keeps using it, so no library or recording moves. NDI receivers set up for "CueScreens <name>"
  need to pick the new source name once.
- NDI loads only the shared NDI runtime (installed from ndi.video; it comes with the free NDI SDK for Apple), not
  copies inside NDI's own apps. A Mac with only NDI Tools needs the runtime installed once. Screen Setup links to
  ndi.video next to the NDI output.
- The Chord Charts folder is the folder last picked a chart from, or Documents/Chord Charts, instead of a fixed
  company folder.
- The packaged app and the Claude connector include LICENSE and NOTICE; Settings, About opens them. NOTICE gives the
  KJV text's source and says it isn't public domain in the United Kingdom.
- CI runs the main self-test suite on every pull request.
- Release builds no longer carry the path of the folder they were built in.

### Security
- The new integrations are off in a new library, reach other computers only through Setup > Network, and can't be
  switched on by the Claude connector.
- The web remote keeps its password for the open tab only, not in the browser for good, and an address that gets the
  password wrong five times in a minute is refused for a minute.
- Churchfront Sync over UDP carries only playback position (song, section, transport). Cue and command messages,
  which act on the screens, need a TCP connection, since a UDP sender's address can be faked.
- Apps found on the network by Bonjour (Churchfront Sync playback apps, Churchfront Tracks show feeds) are judged by
  the address they reach, against Setup > Network, before anything they send is acted on or they get slide text.
  Apps on this Mac always pass, whether Bonjour finds them on loopback or the Mac's own network address.
- Changing Setup > Network closes open connections the new setting no longer allows (control ports, Sync and
  Churchfront Tracks).
- Network commands are refused when what they do would put another app's window or a camera on screen, however
  they're worded ("go to camera", a media bin item, a canvas command). Macros and text mappings set up here still can.
- Every connector tool that reads a file back to Claude (import, chord charts, audio timing, documents) asks first
  for a path outside the usual document folders.
- A macro or slide action Claude adds that sends RossTalk asks first, like HTTP, TCP, UDP and OSC. Every action type
  now says whether it sends off this Mac, so a new one can't be missed.
- The Churchfront Tracks address set by hand is the operator's setting; Claude can set it only with a yes.
- Sync, Churchfront Tracks and connector messages have a size limit, and Sync takes at most 32 connections.
- The web remote's password is kept in the keychain (moved from the app's preferences on first launch).
- Release builds ignore the Planning Center test settings (`CUESCREENS_PCO_BASE`, `CUESCREENS_PCO_TOKEN`), so
  Planning Center credentials only ever go to Planning Center.

## 0.1.0

- First public release.

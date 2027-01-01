# Arpège — PDF Sheet Music Editor

Arpège is a cross-platform app (Windows, Android, Linux) for musicians:
it lets you open, annotate, and organize PDF sheet music. Rewritten in
**Flutter/Dart** from the original Python/Qt app, it shares a single
codebase across all three targets.

## Features

- **PDF viewing**: high-quality rendering (pdfium), zoom (scroll wheel/pinch), pan,
  fit-to-window.
- **Annotations**: free-hand pencil (color + 3 thicknesses), sharps ♯, flats ♭, text
  indications. Eraser to remove an element.
- **Undo / Redo** on annotation changes.
- **Navigation**: previous/next page, first/last, tap the left/right half of the
  screen to turn the page.
- **Two-page spread view**: bottom half of the current page above, top half of the
  next one below, to anticipate page turns.
- **Page management**: reorder, hide, duplicate pages in a custom sequence that
  never alters the original PDF.
- **Bookmarks** per score.
- **Library** of scores with metadata (title, composer, arranger, key, tempo,
  genre, notes) and search.
- **Setlists**: ordered lists of songs, previous/next song navigation.
- **Recent files**.
- **Scanning**: turns photos of paper scores (camera on Android, image files
  everywhere) into a clean PDF. Each sheet is detected, cropped, straightened
  and resized to A4, shadows are removed, and the result is pure black and
  white at 300 dpi. Corners and darkness can be adjusted by hand. Everything
  happens on the device.
- **Annotated PDF export**: merges the annotations as vector graphics into a copy
  of the PDF.

Data stays **compatible with the old Python app**: same JSON files at the same
locations.

- Library and setlists: `~/Documents/Arpège/config/library.json`
- Recent files: `~/Documents/Arpège/config/recent_files.json`
- Scanned scores: `~/Documents/Arpège/scans/<name>.pdf`
- Annotations (one per PDF): `~/Documents/Arpège/annotations/<name>_annotations.json`

(On Android, these files live in the app's private documents folder.)

## Keyboard shortcuts (desktop)

| Shortcut | Action |
| --- | --- |
| `Ctrl+O` | Open a PDF |
| `Ctrl+N` | Scan a paper score |
| `Ctrl+S` | Save annotations |
| `Ctrl+E` | Export the annotated PDF |
| `Ctrl+Z` / `Ctrl+Y` | Undo / Redo |
| `←` / `→`, `Page Up` / `Page Down` | Previous / next page |
| `Home` / `End` | First / last page |
| `Ctrl+ +` / `Ctrl+ -` / `Ctrl+0` | Zoom in / out / fit |
| `Ctrl+D` | Two-page spread view |
| `Ctrl+B` | Add a bookmark |
| `Alt+←` / `Alt+→` | Previous / next song (setlist) |
| `Esc` | Deselect the current tool |

## Development

Requirements: [Flutter](https://docs.flutter.dev/get-started/install) (stable, ≥ 3.44).

```bash
git config core.hooksPath .githooks   # once per clone: checks commit messages
flutter pub get
flutter run          # launches on the connected target (desktop or Android device)
flutter analyze      # static analysis
```

## Building the executables

> Flutter desktop builds are **host-only**: a Windows `.exe` is built on
> Windows, a Linux binary on Linux. Android can be built from any host.
> The CI workflow [`.github/workflows/release.yml`](.github/workflows/release.yml) automatically
> produces all three artifacts (Linux, Android, Windows).

> **Minimum version: Flutter ≥ 3.44 / Dart ≥ 3.12.** Required by the locked `image_picker` packages (`pdfrx 2.4.7` needs 3.41).
> An older version fails dependency resolution (`pdfrx requires SDK ^3.10.0`)
> or compilation (`_PdfTextRenderBox is missing implementations`). On an
> older version: `flutter upgrade`.

The scripts below are just wrappers; you can call `flutter` directly. On
Windows, everything is driven from **PowerShell** (`flutter build …`),
including the Android APK.

### Linux

```bash
sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev
flutter config --enable-linux-desktop
./build-linux.sh                 # or: flutter build linux --release
# → build/linux/x64/release/bundle/  (a folder, not a single exe)
```

> For a **clean install** (a `.deb` package with a menu entry, icon, and
> dependencies handled by `apt`): `python3 installer/build_deb.py`, then
> `sudo apt install ./dist/arpege_*.deb`.
> Details and uninstall instructions: [installer/README.md](installer/README.md).

### Android

```bash
./build-android.sh              # wrapper around the command below
flutter build apk --release     # direct equivalent
# → build/app/outputs/flutter-apk/app-release.apk
```

### Windows (on a Windows machine)

Requirements: Visual Studio 2022 ("Desktop development with C++") and Windows
**Developer Mode** enabled (pdfrx uses symbolic links at build time).

```powershell
./build-windows.ps1             # wrapper around the command below
flutter build windows           # direct equivalent
# → build\windows\x64\runner\Release\arpege.exe
```

> ⚠️ The compiled app is **not** a standalone `.exe`: distribute the whole
> `Release\` folder (exe + `flutter_windows.dll` + `pdfium.dll` + `data\`), or
> generate a single installer with `python installer\build_installer.py`.
> Details: [installer/README.md](installer/README.md).

## Installers (distributing to users)

To distribute the packaged app (Windows `.exe` installer or Debian `.deb`
package), with build, install and uninstall instructions: see
**[installer/README.md](installer/README.md)**.

## Releasing

Versions are computed by [release-please](https://github.com/googleapis/release-please)
from the commit messages, which follow
[Conventional Commits](https://www.conventionalcommits.org/):

| Commit | Version |
| --- | --- |
| `fix: …`, `perf: …` | patch: 1.0.1 → 1.0.2 |
| `feat: …` | minor: 1.0.1 → 1.1.0 |
| `feat!: …`, `fix!: …`, or a `BREAKING CHANGE: …` footer | major: 1.0.1 → 2.0.0 |
| `refactor`, `docs`, `test`, `build`, `ci`, `chore`, `style` | no release |

A release takes the highest level among its commits, once. A change is
**breaking** when users lose something or have to act when updating: existing
files no longer readable, platform dropped, forced reinstall. `feat` and `fix`
are for what users notice; a dependency or CI update is `build` or `ci`.

After each push on `main`, release-please opens or updates a pull request with
the next version and the changelog. **Merging it publishes a pre-release**: tag,
GitHub release, and the three binaries. Never edit the version by hand.

Once it has been tried, **promote it to "Latest"**: *Actions → Promote a release
to latest → Run workflow*. Leave the tag empty for the highest version, or give
an older one to roll back.

### One-time setup on GitHub

1. *Settings → Actions → General*: tick **Allow GitHub Actions to create and
   approve pull requests**.
2. Create the Android signing key, with a password made of letters and digits
   only, outside the repository:

   ```bash
   keytool -genkeypair -v -storetype PKCS12 -keystore arpege-release.jks \
     -alias arpege -keyalg RSA -keysize 4096 -validity 10000
   base64 -w0 arpege-release.jks    # value of the first secret below
   ```

3. *Settings → Secrets and variables → Actions*: add `ANDROID_KEYSTORE_BASE64`
   and `ANDROID_KEYSTORE_PASSWORD`. Builds on `main` fail without them.

> ⚠️ Back up the key and its password. If they are lost, users have to
> uninstall the app, and lose their data, to get the next version.

## Architecture

```
lib/
  main.dart              entry point, storage wiring, layout, shortcuts
  theme.dart              dark theme (Catppuccin Mocha)
  models/                Score, Setlist, Notation/DrawingPath, Bookmark, AnnotationDocument
  services/              storage repositories (annotations, library, recent files),
                         atomic JSON I/O, paths, logging, PDF export
  state/                 LibraryController, EditorController, HistoryManager
  pdf/pdf_renderer.dart  page rendering via pdfrx, behind bounded LRU caches
  widgets/               score view (zoom/pan/drawing), toolbars, panels, dialogs
```

Storage goes through repository interfaces (`AnnotationRepository`,
`LibraryRepository`, `RecentFilesRepository`) that are wired once in
`main()` and injected into the controllers. Every write is atomic
(`.tmp` + rename), a file that cannot be parsed is moved aside rather than
overwritten, and failures are reported to the user instead of being
swallowed.

The editor tracks unsaved changes and flushes them on its own before
switching scores, when the app goes to the background, and when the window
is closed — so annotations are not lost if the OS kills the app.

Main dependencies: `pdfrx` (rendering), `syncfusion_flutter_pdf` (export),
`provider` (state), `path_provider`, `file_picker`.

## License

MIT.

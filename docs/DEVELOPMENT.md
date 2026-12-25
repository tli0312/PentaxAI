# Developing PentaxAI

Notes for working on the code. The [README](../README.md) covers building and running the app; [CHANGELOG.md](../CHANGELOG.md) lists what changed in each version.

## How the code is laid out

- `Sources/AIClient`: the OpenAI-compatible client (model list, chat,
  embeddings), server profiles, and the rule on which addresses it may use.
- `Sources/ManualIndex`: the manual helper's engine: the download list and
  downloader, reading PDF pages and their printed page numbers, the SQLite
  search index, the on-Mac search model (`LocalEmbedding`: its download and
  checks, a WordPiece tokenizer, a safetensors reader and a BERT encoder on
  Accelerate), the camera settings the helper reads (with the K-1's status
  block map and the lens list), the check on the model's cited answer
  and its note on the camera, and the Settings Check's prompt and the
  checks on its findings; and the Lens Helper's data: the lens list as
  Settings > Lenses shows it (`LensCatalog.swift`), the details read from a
  lens's name (`LensDetails.swift`), your collection with its adapters and
  teleconverters and the Lenses.json file (`LensBag.swift`), and the lens on
  the camera, with the status block's lens place and the lens finder
  (`MountedLens.swift`).
- `Sources/Reports`: each report's verdict, prompt, charts, and the check that
  the model only used numbers it was given. It reads the runs PentaxUtility
  saves; it never writes them.
- `Sources/Coach`: the AI coach without the window: the readings from a
  frame's pixels, the warnings, the prompt and the checks on each tip, when
  to ask, the settings a tip may suggest, and the saved sessions; and for
  Photo Review, the settings read from a photo's file, the previews and raw
  frames found inside a RAW file, the review's prompt and checks, and the
  saved reviews; and the guides for each kind of photography, with how a
  studio is lit; and the pre-filter (`PreFilter.swift`: sharpness, eyes,
  the badges and what clipping was measured on, with `FaceEyesDetector` on
  Vision) and which Settings Check findings Apply can send
  (`SettingsApply.swift`); and Lens Pick: the options a bag gives on a
  camera, teleconverters included (`LensOptions.swift`), and the rules, the
  prompt, the schema limited to your lenses and the checks on the reply
  (`LensPick.swift`); and Shoot Plan: the sun, moon and Milky Way's core
  and when they cross the heights that matter (`SkyCalc.swift`), places,
  typed coordinates and recent places (`ShootPlace.swift`), the Open-Meteo
  call and its marks per photo type (`ShootWeather.swift`), star limits
  (`StarLimits.swift`), and the facts, prompt, number check and template
  for the plan in words (`ShootPlan.swift`).
- `Resources/Guides`: the coach's guide for each kind of photography, plain
  text that `scripts/build-app.sh` copies into the app.
- `Resources/Icon/AppIcon.svg`: the app icon's source. After changing it, run
  `python3 scripts/make-icon.py` (needs `python3 -m pip install cairosvg`) to
  remake `Resources/AppIcon.icns`, which `scripts/build-app.sh` copies into
  the app.
- `Sources/PentaxAI`: the app: window, settings, Keychain, camera link,
  sidebar's four sections (AI Coach with Live View, horizon from Vision,
  Photo Review, Settings Check, Lens Pick and Shoot Plan; Camera Report;
  Manual Helper; Settings with AI Server, Manuals, Thresholds and Lenses).
  The Lens Helper's window side is in `Sources/PentaxAI/Lenses`, and Shoot
  Plan's, with its place lookup on Apple's MapKit, in
  `Sources/PentaxAI/ShootPlan`.
- `Tests`: run with `swift run PentaxAITests`. The AI tests use a fake server.
- `scripts`: building the app, updating the engine, the privacy check, and
  `generate-lens-list.py`, which makes the lens list from ExifTool's.
- `engine-patches`: the PentaxUtility changes this needs, until they're
  merged there. The earlier patches are now part of PentaxUtility's `main`.

## The camera engine

PentaxAI builds on PentaxUtility's packages (`PTPKit`, `CameraKit`, `ImageKit`, `ToolKit`), taken from a PentaxUtility checkout next to this one (`../PentaxUtility`, see `Package.swift`). PentaxUtility 1.0.1 and later has everything PentaxAI needs. The patches in `engine-patches` are the changes that were made for PentaxAI before 1.0.1 and are now part of PentaxUtility's `main`; they're kept for reference.

When PentaxUtility gets a fix, `scripts/update-engine.sh` fetches it, shows what changed in the engine, asks before switching your PentaxUtility checkout to the newest release tag (or the branch or tag you name), and runs both test suites.

## Tests

`swift run PentaxAITests` runs every test without a camera, a network or an AI server; the AI tests use a fake server. Shoot Plan's sky tests compare against almanac times from PyEphem, and its weather tests use a saved Open-Meteo reply. The run ends with a line saying how many tests passed.

`PENTAXAI_FACE_SAMPLES=/path/to/faces swift run PentaxAITests` also checks the closed-eyes badge on your own photos, kept in `open` and `closed` folders there. Those photos never go in the repository.

## Keeping personal details out of commits

Run `scripts/install-hooks.sh` once. The pre-commit hook runs `scripts/privacy-check.sh`, which flags IP addresses, email addresses and `/Users/<name>/` paths in the files you're committing, plus any words you list in `LocalSettings/privacy-terms.txt` (one per line; that folder is never committed). Put your own host names there.

Camera manuals go in the `Manuals/` folder in this project and are never committed; the search index lives in the app's support folder.

## The coach's guides

`Resources/Guides` holds one plain-text guide per kind of photography. Each starts with a note that has a line such as `Version: 1, 2026-12-18`. When you improve a guide, raise its version: the version is saved with every tip and review next to the user's thumbs up or down, so the ratings show how each version did.

## Making a beta release

The Releases page offers two DMGs: one for Apple silicon and a universal one that also runs on Intel Macs. The universal build needs full Xcode from the Mac App Store (the Command Line Tools can't build for two architectures); `scripts/build-app.sh` uses `/Applications/Xcode.app` for it without changing `xcode-select`.

1. Set the version in `Resources/Info.plist` (`CFBundleShortVersionString`, and raise `CFBundleVersion`), add it to `CHANGELOG.md`, and write `docs/release-notes-<version>-beta.md`.
2. Build both DMGs. The script opens each one when it's made and checks the app's architectures:
   ```sh
   bash scripts/make-dmg.sh both
   ```
   This makes `build/PentaxAI-<version>-beta.dmg` (`arm64`) and `build/PentaxAI-<version>-beta-universal.dmg` (`x86_64 arm64`). To check one yourself, `lipo -archs build/PentaxAI.app/Contents/MacOS/PentaxAI` shows the last build's architectures.
3. Make a release on GitHub with both files, marked as the latest release so the repository's front page shows it (GitHub never marks a pre-release as latest). Either use the Releases page (**Draft a new release**, tag `v<version>-beta`, leave **Set as a pre-release** unticked and **Set as the latest release** ticked) or the `gh` command line:
   ```sh
   gh release create v<version>-beta --latest --target main \
       --title "PentaxAI <version> beta" \
       --notes-file docs/release-notes-<version>-beta.md \
       build/PentaxAI-<version>-beta.dmg build/PentaxAI-<version>-beta-universal.dmg
   ```

Nobody has tried the universal build on an Intel Mac yet, so its release note asks Intel users to report back.

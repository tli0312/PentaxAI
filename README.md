# PentaxAI

A Mac app for Pentax cameras that runs the same camera tests as
[PentaxUtility](https://github.com/tli0312/PentaxUtility) and explains the
results in plain words, using an AI server on your own network.

The AI server can be any OpenAI-compatible server, such as LiteLLM, Ollama
or LM Studio. You enter its address, key and model names in the app; none of
them are written into the code. Every test still shows its numbers when the
server is off.

## What's in 0.2

- **AF Fine-Tune, Lens Test, Star Focus and Camera Health reports.** Finish
  a series in PentaxUtility and it shows up in PentaxAI with a verdict, the
  numbers, charts and a short summary. Each report compares only like with
  like: AF Fine-Tune and Lens Test runs only with the same body and lens (and
  for Lens Test, the same aperture, picture height and Pixel Shift setting);
  Star Focus never compares sweeps, because focus positions start from
  wherever focus was. The Camera Health report gives one report per body
  from PentaxUtility's Camera Health Log.
- **Trend charts** on every report, the Hot Pixel Report included.
- **Explain in Depth.** A button under the summary asks the careful model for
  a longer explanation, with more of the history. It can take up to two
  minutes. The same number check applies.
- **Report thresholds** for the new reports, under **AI Server**.

## What's in 0.1

- **Hot Pixel Report.** Take a dark frame with the camera on USB (or drop
  one in), and get a verdict (fine, keep an eye on it, or worth acting on),
  the numbers, a map, and a short summary from your AI server. The verdict
  comes from thresholds you can change, not from the AI. The summary is
  checked: a reply that uses a number it wasn't given is rejected, and after
  one more try the report shows its numbers alone.
- **AI Server settings.** Saved server profiles with an address and a backup
  address, an API key kept in the Keychain, a quick model, a careful model
  and an embedding model, and Test Connection, which checks each one. Profiles
  can be exported and imported as a file; the key is left out unless you ask.
  A status dot in the toolbar shows whether the server is answering.

Hot pixel checks go into the same history PentaxUtility keeps on this Mac,
so either app shows every check and compares it with the last one of the
same body.

## Setting up

PentaxAI builds on PentaxUtility's camera engine, so the two repositories sit
side by side:

```
~/Code/PentaxUtility
~/Code/PentaxAI
```

You need the Xcode Command Line Tools (or full Xcode). If `swift --version`
doesn't print a version, install them with `xcode-select --install`. Xcode
itself is never needed.

1. Make sure PentaxUtility saves AF Fine-Tune, Lens Test and Star Focus
   runs. Until that change is merged there, apply it from this repository
   on top of PentaxUtility's `main`:
   ```sh
   cd ~/Code/PentaxUtility
   git switch main && git pull
   git switch -c engine-test-runs
   git am ../PentaxAI/engine-patches/0002-Engine-save-AF-Fine-Tune-Lens-Test-and-Star-Focus-runs.patch
   swift run RunTests
   ```
   The tests end with `All 145 tests passed`.
2. Build the app and run PentaxAI's tests (no camera, network or AI server
   needed for the tests):
   ```sh
   cd ~/Code/PentaxAI
   bash scripts/build-app.sh
   swift run PentaxAITests
   ```
   The tests end with `All 53 tests passed`. The app lands in
   `build/PentaxAI.app`. The first build also compiles
   LibRaw from PentaxUtility, so it takes a few minutes longer.
3. Start it with `open build/PentaxAI.app`, open **AI Server**, choose
   **Add Server**, enter your server's address and model names, and press
   **Test Connection**.

After that, `git pull` and `bash scripts/build-app.sh` bring in each new
version. You can also open `Package.swift` in Xcode if you prefer.

Quit PentaxUtility before using the camera in PentaxAI: only one app can hold
the camera's USB connection at a time.

### Keeping the engine up to date

When PentaxUtility gets a fix, `scripts/update-engine.sh` fetches it, shows
what changed in the engine, asks before switching your PentaxUtility checkout
to the newest release tag, and runs both test suites.

## Privacy

This repository holds no personal details: no host names, addresses, folder
paths, serial numbers or email addresses. Server settings live in the app's
preferences on your Mac, and the API key in your Keychain. The examples in
the app (`http://localhost:8000/v1`, `http://192.168.1.20:8000/v1`) are only
placeholders.

What goes to the AI server: the test's numbers, the camera's model name (or
the nickname you gave the body in PentaxUtility) and the lens name the photo
gives. Never a serial number, a file name, a note from the health log or a
photo. By default the app only talks to addresses on your
own network; a public address needs the **Allow a public address** switch.

To catch mistakes before they're committed, run `scripts/install-hooks.sh`
once. The pre-commit hook runs `scripts/privacy-check.sh`, which flags IP
addresses, email addresses and `/Users/<name>/` paths in the files you're
committing, plus any words you list in `LocalSettings/privacy-terms.txt`
(one per line; that folder is never committed). Put your own host names
there.

Camera manuals go in a `Manuals/` folder in this project. It's never
committed.

## How it's laid out

- `Sources/AIClient`: the OpenAI-compatible client (model list, chat,
  embeddings), server profiles, and the rule on which addresses it may use.
- `Sources/Reports`: each report's verdict, prompt, charts, and the check that
  the model only used numbers it was given. It reads the runs PentaxUtility
  saves; it never writes them.
- `Sources/PentaxAI`: the app: window, settings, Keychain, camera link and
  report screens.
- `Tests`: run with `swift run PentaxAITests`. The AI tests use a fake server.
- `scripts`: building the app, updating the engine, and the privacy check.
- `engine-patches`: the PentaxUtility change this needs, until it's merged
  there. The earlier patch 0001 (the engine library) is now part of
  PentaxUtility's `main`.

## Licence

GPLv3, like PentaxUtility. The app includes LibRaw (LGPL 2.1 or CDDL 1.0)
through the shared engine.

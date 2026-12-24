# PentaxAI

**An AI coach for your Pentax camera, on your Mac.** It watches the live view and gives one tip at a time, reviews the photos you've taken, checks your settings before a shot, picks the lens from your bag, explains your camera test results in plain words, and answers questions from the camera's own manual, with the page it came from.

It works with an AI server you choose, on your own network or elsewhere: any OpenAI-compatible server, such as LiteLLM, Ollama or LM Studio. The camera side is the engine from [PentaxUtility](https://github.com/tli0312/PentaxUtility), over a USB cable.

macOS 14 Sonoma or later · Apple silicon, with a universal beta for Intel Macs · beta DMG or build it from source · free and open source (GPLv3)

![The AI Coach's Live View on a K-1 in Portrait, with the live view, the readings beside it, the sharpness badge, the focus buttons and the exposure menus](docs/screenshots/ai-coach-live-view.png)

## What it does

| | Feature | What it does for you |
| --- | --- | --- |
| **AI Coach** | [Live View](#live-view) | Shows the camera's live view with readings worked out on your Mac, and asks the AI for one short tip at a time. A tip that names a setting has an **Apply** button. |
| | [Photo Review](#photo-review) | Reviews any photo on your Mac, RAW included, with a few sentences and up to five tips for the next shot, using the settings in the file. |
| | [Settings Check](#settings-check) | Reads the camera's settings before you shoot and checks them against what you're about to shoot, with the manual's steps for each change. |
| | [Lens Pick](#lens-pick) | Picks the best lens from the lenses you own for the shot you're about to take, with a runner-up and an aperture to start from. Works with or without a camera connected. |
| | [Shoot Plan](#shoot-plan) | Type a place and pick a date: sunrise, sunset, golden and blue hours, the moon, full darkness and the Milky Way, the hourly weather, the lens from your bag, star limits for Astro, and a short plan in words, all in the place's own time. |
| | [Photo types and guides](#photo-types-and-guides) | Ten kinds of photography, from Astro to Studio, each with a guide that tells the AI what matters in that kind of photo. |
| **Camera Report** | [Test reports](#camera-report) | Turns PentaxUtility's Hot Pixel, AF Fine-Tune, Lens Test, Star Focus and Camera Health results into a verdict, charts and a short summary in plain words. |
| **Manual Helper** | [Ask the manual](#manual-helper) | Answers a question about a setting or a menu from the camera's own manual, cites the page, and shows your camera's current value. |
| **Settings** | [Lenses](#settings--lenses) | Your lens collection, marked from Pentax's lens list or added by hand, with your M42 adapter and teleconverters, and the lens on the camera. |

The AI never decides on its own what happens to the camera. Nothing on the camera changes unless you press **Apply**, pick a value or press a focus button, and the shutter fires only when you press **Take Picture**. Every number the AI writes is checked against the numbers it was given, and the app still shows its readings and test results when no AI server is set up.

PentaxAI has been used day to day with a K-1. It reads the same cameras PentaxUtility connects to over USB; the KP and K-3 Mark III read fewer camera settings than the K-1 and K-1 Mark II for now. The current version is 0.12, and [CHANGELOG.md](CHANGELOG.md) lists what changed in each version.

## PentaxUtility and PentaxAI

The two apps share one camera engine and are meant to sit side by side.

| | PentaxUtility | PentaxAI |
| --- | --- | --- |
| **What it is** | Twelve camera tools: tethering, live view, focus, film scanning, Pixel Shift and camera and lens tests | A coach and explainer built on those tools |
| **Internet** | Never connects to the internet | Talks to the AI server you set up, downloads manuals and a search model only when you ask, and looks up a place and its weather only when you press Plan the Shoot |
| **Results** | Measures: numbers, maps and charts from pixels and EXIF | Explains: tips, reviews and summaries in plain words, checked against those numbers |
| **Test data** | Runs the tests and keeps their history on your Mac | Reads that history; it never changes it |
| **Without an AI server** | Everything works | Readings, badges, camera controls, test results and manual page search still work; tips, reviews and summaries need the server |

The line between them is simple. If you'd want something with the AI server switched off, or it can be measured straight from the pixels or the file, it belongs in PentaxUtility. If it means judging how a photo looks, or turning numbers into advice for the next shot, it belongs in PentaxAI. PentaxAI does take some measurements of its own, such as the sharpness and closed-eyes badges, but only to decide what the coach should talk about and when to ask.

You need PentaxUtility's source to build PentaxAI, and the app itself if you want the AF Fine-Tune, Lens Test, Star Focus and Camera Health reports, since those tests are run in PentaxUtility. Only one app can hold the camera at a time, so quit PentaxUtility before connecting the camera in PentaxAI.

## Get started

### What you need

- A Mac with macOS 14 Sonoma or later. PentaxAI is made for Apple silicon; the universal beta also runs on Intel Macs, but it hasn't been tested on one yet.
- To build it yourself, the Xcode Command Line Tools (or full Xcode). If `swift --version` doesn't print a version, install them with `xcode-select --install`. Full Xcode is needed only for the universal build.
- An OpenAI-compatible AI server with a chat model that can read pictures. A second, slower model for in-depth explanations is optional.
- For the coach and Settings Check, a Pentax camera on a USB data cable, set up as for PentaxUtility: USB connection mode **PTP**, and Image Capture set to open no application when the camera connects. See [Connect the camera](https://github.com/tli0312/PentaxUtility#connect-the-camera) in PentaxUtility's README.

### Install a beta

1. Download a DMG from the [Releases page](https://github.com/tli0312/PentaxAI/releases):
   - `PentaxAI-<version>-beta.dmg` for a Mac with Apple silicon (M1 or later). Pick this one if you're not sure.
   - `PentaxAI-<version>-beta-universal.dmg` for an Intel Mac. It runs on Apple silicon too, but it's larger, and it hasn't been tested on an Intel Mac yet.
2. Open the DMG and drag PentaxAI to Applications.
3. The app isn't notarized, so the first time you open it, go to System Settings > Privacy & Security and press **Open Anyway**.

### Build and run

PentaxAI builds on PentaxUtility's engine, so the two repositories sit side by side:

```
~/Code/PentaxUtility
~/Code/PentaxAI
```

1. Check out PentaxUtility 1.0.1 or later next to this repository:
   ```sh
   cd ~/Code
   git clone https://github.com/tli0312/PentaxUtility.git
   ```
2. Build the app and run its tests (no camera, network or AI server needed for the tests):
   ```sh
   cd ~/Code/PentaxAI
   bash scripts/build-app.sh
   swift run PentaxAITests
   ```
   The app lands in `build/PentaxAI.app`. The first build also compiles LibRaw from PentaxUtility, so it takes a few minutes longer. The app is ad-hoc signed, which is all it needs to run on the Mac that built it.
3. Start it with `open build/PentaxAI.app`.

After that, `git pull` and `bash scripts/build-app.sh` bring in each new version, and `scripts/update-engine.sh` moves PentaxUtility to its newest release. You can also open `Package.swift` in Xcode if you prefer.

### Set up the AI server

Open **Settings > AI Server** and press **Add Server**.

- **Server address:** the server's OpenAI-compatible address, such as `http://localhost:8000/v1`, and an optional **Backup address** that's tried when the first doesn't answer.
- **API key:** kept in your Mac's Keychain, never in the app's settings or a file. Leave it empty if your server needs none.
- **Quick model:** used for tips, reviews, summaries and manual answers. It needs to read pictures.
- **Careful model:** optional, used for **Explain in Depth** on test reports.
- **Picture size:** how large the photos sent for review are.
- **Test Connection** checks that the server answers and each model replies.

By default the app only talks to addresses on your own network. A public address needs the **Allow a public address** switch. Profiles can be exported and imported as a file, with the key left out unless you ask. The AI dot in the toolbar shows whether the server is answering.

For manual search by meaning, open **Settings > Manuals** and press **Download** next to **Search by meaning**. See [Manual Helper](#manual-helper).

## AI Coach

The AI Coach has five tabs in the toolbar: **Live View**, **Photo Review**, **Settings Check**, **Lens Pick** and **Shoot Plan**. All five share the same rows of [photo types](#photo-types-and-guides).

### Live View

![Live View on a K-1 in Portrait, with the readings beside the picture, the sharpness badge under it, the focus buttons, Take Picture and the exposure menus](docs/screenshots/ai-coach-live-view.png)

Turns on the camera's live view and shows it on the Mac, with readings worked out from each frame: how much is clipped white or black, the brightness spread, how much focus peaking marks and where, the horizon's tilt, whether the view is moving, and in Astro the stars found and their size. Warnings show over the picture when one crosses its line. None of this needs the AI server.

- **One tip at a time.** Press **Coach Now**, or leave **Auto tips** on and the coach asks by itself once the view has been steady for 2 seconds and something changed since the last tip. The AI gets the frame (720 × 480, re-encoded with no metadata), the readings, the camera's settings and your notes, and answers with a short tip, the reason and, when it helps, one change to exposure compensation, aperture, shutter speed, ISO or white balance.
- **Apply.** A tip that suggests a change has an **Apply** button that sends that one value to the camera, after checking it's on the camera's own list and the camera's mode lets it change.
- **Badges under the picture**, worked out on the Mac:
  - **Same view, no new call:** while nothing changed since the last tip, Auto tips doesn't ask the AI again, and a badge says so.
  - **Sharpness:** each frame compared with the last few seconds of the same scene: Sharp, A little soft or Soft.
  - **Clipping:** says it was measured on the live view JPEG, which has less room than the RAW file.
  - **Closed eyes:** in General, Portrait, Sports, Street, B&W and Studio, faces are found with Apple's Vision framework and each eye is measured. It works best on faces looking at the camera.
- **Camera controls.** Menus for exposure compensation, aperture, shutter speed, ISO and white balance list the values the camera allows. The focus buttons move focus nearer or farther in three step sizes, **AF** autofocuses, and **Take Picture** saves a photo to your capture folder (by default `Pictures/PentaxAI`), with a link to review it.
- **Rate the tips.** Thumbs up or down on each tip. Each session is saved on your Mac; **Show Sessions in Finder** opens the folder.

The coach is told the problems the app found and deals with the most important one; with none, it doesn't invent one. Live view frames are small processed JPEGs, so the readings are a guide to the JPEG, not the RAW file.

### Photo Review

![Photo Review of a K-1 DNG in Portrait, with the photo list, the sharpness badge, the review and a tip to raise the ISO with an Apply button](docs/screenshots/photo-review.png)

Pick any photo in a folder on your Mac and press **Review** for a few sentences on the photo and up to five tips for the next shot. The review uses the photo, readings worked out from a copy of it, and the settings in its file (lens, focal length, exposure mode, aperture, shutter speed, ISO, metering, white balance and flash), so a tip can say exactly what to change, such as "Shutter speed 1/250 s (was 1/30 s)".

- **RAW files** (PEF and DNG) are read from the JPEG preview the camera puts inside them. **Pixel Shift** files are recognised, and the review allows for the tripod and still subject they need.
- **Follows new photos.** It opens on the newest photo in the capture folder and moves to each photo **Take Picture** saves, like a tether viewer.
- **Sharpness and closed eyes** badges compare a photo with others of the same scene taken just before and after it, as a help when culling.
- **Apply** shows on a tip only when the photo's camera is connected, and sets that one setting for the next shot.
- Each review is saved with your thumbs up or down, so a photo you open again shows its last review. **Review Again** asks for a new one.

### Settings Check

![Settings Check on a K-1 for a toy portrait on a table, with the approach, the key settings against the camera's values, and the first finding with the manual pages it looked up](docs/screenshots/settings-check.png)

For the moment before you shoot. Pick what you're about to shoot, or write it in your own words ("birds in flight from a hide"), add anything that matters ("handheld"), and press **Check Settings**. The app reads the camera's settings fresh and the AI checks them for that shot.

- **An overview first:** how to take this kind of photo in two or three sentences, and its three to five key settings, each with what to aim for, the camera's value now, and whether it fits. The values come from the camera, never from the AI.
- **Setting by setting:** each setting that doesn't fit shows what it is now, what to set it to and why, marked **Change** or **Worth a look**.
- **The manual page for each change:** the Manual Helper finds how to make that change in the camera's manual and shows the steps with their pages.
- **Apply:** with the camera connected, findings for exposure compensation, aperture, shutter speed, ISO and white balance have an **Apply** button. When the camera's mode doesn't allow the change, the card says so and keeps the manual's steps. Press **Check Again** to read the camera fresh.

### Lens Pick

![Lens Pick for a portrait on full frame, with the FA* 85mm F1.4 as the best pick and the D FA* 50mm F1.4 as the runner-up, each with its reason and an aperture to start from](docs/screenshots/lens-pick.png)

For choosing the lens before you go out or before you shoot. Pick what you're about to shoot, or write it in your own words ("kids' football on a cloudy evening"), and press **Pick a Lens**. Lens Pick picks from the lenses you marked under [Settings > Lenses](#settings--lenses), and only those.

- **A pick and a runner-up**, each with a reason in a sentence or two and an aperture to start from, shown as text. Nothing on the camera changes.
- **The camera's format.** With a camera connected, the body sets full frame (K-1, K-1 Mark II) or APS-C (KP, K-3 Mark III and the rest). With none, a **Full frame / APS-C** switch does. On APS-C, the reasons say what a lens frames like on full frame (a 50mm frames like 75mm).
- **Teleconverters** you own are offered with the lenses they fit, as the focal length and aperture the pair gives: a 300mm F4 with a 1.4x shows as 420mm F5.6.
- **The K-1 with a DA lens:** the card says the K-1 shoots in crop mode (about 15 MP) with it, and a full-frame lens wins when both suit.
- **The lens on the camera** wins when it suits about as well as the best, and the card says so. M42, K and M lenses get a note to set the aperture on the lens ring.
- **Pick Again** asks once more, after you change the photo type, the format or the words. The line under the cards says which AI model picked, or that the rules did, and how long it took.
- **Only your lenses.** The AI may only answer with your lenses' ids, and its answer is checked when it arrives. With no AI server, or when the AI's answer doesn't pass the checks, a simple rule for each photo type picks instead, and the card says so.

### Shoot Plan

![Shoot Plan for a landscape at Mori Headlands Trail in Pacifica on December 24, with the plan in words, then the Light card with blue and golden hours, sunrise and sunset, and the Night sky card with full darkness, a 97% full moon and the Milky Way core below 10°](docs/screenshots/shoot-plan.png)

For planning a shoot before you go: when to be there, what the sky does, and which lens to bring. Type a place by name ("Point Reyes Lighthouse") or as coordinates ("37.87, -122.26"), pick a date and what you'll shoot, and press **Plan the Shoot**. Every time is in the place's own time zone, so a trip to another state reads in local time.

- **Light:** sunrise and sunset with the sun's compass direction, and the morning and evening golden hours (the sun from 4° below the horizon to 6° above) and blue hours (6° to 4° below).
- **Night sky:** the moon's phase and how much of it is lit, moonrise and moonset, full darkness (the sun 18° below the horizon), the dark hours with the moon down, and when the Milky Way's core is more than 10° up while it's dark, with how high it climbs and which way to point.
- **Weather:** the hourly forecast from [Open-Meteo](https://open-meteo.com/) for that day and the morning after: cloud (all, and low, mid and high), the chance of rain, wind and temperature, with a good, fair or poor mark per hour for the kind of photo (Astro wants a clear sky, Macro a still day). It reaches 16 days ahead. **Get weather** (on unless you turn it off) skips it, so the page stays offline. Temperatures and wind follow your Mac's region (°F and mph in the US).
- **Lens:** [Lens Pick](#lens-pick)'s choice and runner-up from your bag for the photo type, teleconverters and the M42 adapter included.
- **Star limits** (Astro only): the longest exposure before stars trail for each lens in your bag at its widest, by the NPF rule with the connected body's pixel size (K-1 about 4.9 µm, KP 3.9, K-3 Mark III 3.8), or by the 500 rule with no camera. A note says what Astrotracer needs on your body: the K-1 has GPS built in, the KP and K-3 Mark III need the O-GPS1 or O-GPS2 unit (Type 2 tracking is K-3 Mark III with the O-GPS2). Nothing on the camera changes.
- **The plan** in a few sentences: when to arrive, where to point, what to bring and what the weather may change. The AI may only use the times and numbers the page worked out; a sentence with any other number is left out, and the card says so. With no AI server, the plan is written from the numbers by a template.
- **Recent places.** Each place found is remembered with its coordinates and time zone (the last 20, under **Recent**), so planning for it again needs no lookup and works offline. Plans themselves aren't saved. A new place needs the internet once; offline, typed coordinates still work, with the time zone guessed from the longitude (the page says so).
- **Not this place?** When Apple's map search finds several matches, the others are a click away.

The sun, moon and Milky Way are worked out on your Mac from published formulas (NOAA's solar calculator and Meeus's *Astronomical Algorithms*); their times are within a minute or two of almanac times, plenty for planning.

### Photo types and guides

Live View, Photo Review, Settings Check, Lens Pick and Shoot Plan share two rows of photo types: General (My own words in Settings Check), Landscape, Astro, Macro and Portrait, then Sports, Street, B&W, Wildlife and Studio.

Each type has a guide, a plain text file in `Resources/Guides` that goes to the AI with every tip and review of that kind. It says what a photographer of that kind looks for and in what order (Astro: focus on the stars first, and a black sky is normal; Sports: shutter speed and tracking focus first; B&W: tone and contrast, never white balance), and what Live View should and shouldn't coach.

- **Studio** reads the lighting pattern from the nose shadow and the catchlights and says which light to move. With flash, it sticks to pose, framing and light, and gives no exposure compensation or ISO advice.
- **Edit Guide** opens your own copy of a guide in a text editor, used from the next tip on; **Use Built-in** goes back to the app's.
- Each guide has a version number, shown in each tip's footer and saved with your ratings, so you can see how a changed guide does.

## Camera Report

![The Lens Test report for a 35 mm lens on a K-1, with the verdict, the AI summary, the numbers at each aperture and the chart of centre and corners](docs/screenshots/camera-report.png)

Turns camera test results into something you can read at a glance: a verdict, the numbers, charts and trends, and a short summary in plain words on a highlighted card.

- **Hot Pixel:** take a dark frame with the camera on USB, or drop one in. Checks go into the same history PentaxUtility keeps, so either app shows every check.
- **AF Fine-Tune, Lens Test, Star Focus and Camera Health:** finish a series in PentaxUtility and it shows up here. Each report compares only like with like, such as the same body and lens, and for Lens Test the same aperture and Pixel Shift setting.
- **Explain in Depth** asks the careful model for a longer explanation with more of the history.

The verdict comes from thresholds you can change under **Settings > Thresholds**, not from the AI. A summary that uses a number it wasn't given is rejected, and after one more try the report shows its numbers alone. When the AI server is off, every report still shows its verdict, numbers and charts.

## Manual Helper

![The Manual Helper answering how to set manual white balance on a K-1, with the steps, the cited pages and the camera's current white balance](docs/screenshots/manual-helper.png)

Ask a question about a setting or a menu in plain words ("How do I turn on Astrotracer?") and get a short answer with the menu steps and the manual pages they came from. Press a page to open the manual there.

- **Only from the manual.** The AI must cite the excerpts it was given; an answer that cites a page it wasn't given is rejected, and when the manual doesn't cover something, it says so.
- **Your camera's settings.** With a camera connected, the helper reads its current settings and shows the ones your question is about, as in "Your K-1 now: Focus: Autofocus (AF)". It only reads; it never changes a setting.
- **Search runs on your Mac.** The manuals are indexed in a small database on your Mac, searched by keyword and by meaning. The meaning search uses BAAI's bge-small-en-v1.5 model (about 134 MB), which the app downloads from Hugging Face when you ask and runs itself, with no Python and no server.
- **Without an AI server**, the helper shows the closest manual pages instead of an answer.

![Settings > Manuals with the Manuals folder, five manuals downloaded from Ricoh (KP, K-1, K-3 Mark III, K10D and K100D), the bge-small-en-v1.5 search model on this Mac and the search index for each manual](docs/screenshots/settings-manuals.png)

**Settings > Manuals** downloads the English operating manuals from Ricoh's site. The list starts with the KP, K-1, K-1 Mark II and K-3 Mark III, and **Edit List…** adds other bodies, such as the K10D and K100D above. **Show** opens a manual, and **Download Again** fetches a fresh copy. Under **Search index**, each manual is matched to its camera, with how many pages and pieces were indexed, so the Manual Helper searches the right manual for the connected body. When a camera connects and its manual isn't there, the app offers to download it. The same page downloads, tests and deletes the search model, and shows what's indexed.

## Settings > Lenses

![Settings > Lenses, with the lens list and its In my bag switches on the left, and on the right the lens on the camera and a bag of 25 lenses, each with its focal length, aperture, format and Edit button](docs/screenshots/settings-lenses.png)

Mark the lenses you own, for [Lens Pick](#lens-pick). The page has two sides: the lens list on the left, and on the right the lens on the camera, your bag, and your adapters and teleconverters. Switch a lens on in the list and it joins **In my bag** on the right, with a count; **Edit…** beside it corrects its details.

- **The lens list:** 189 K-mount lenses from ExifTool's Pentax lens list, Pentax first, each with an **In my bag** switch and its focal length, widest aperture, format and traits (macro, fisheye, weather sealed) read from its name. Search by name, filter by maker or format, or show only your bag. The list scrolls on its own, so it stays where you are as you switch lenses on. A lens that reports the same code as another lens is marked **Shares a code**.
- **Add a Lens by Hand** for lenses the list lacks, such as Takumar, K and M primes, with their type (autofocus, A series, K or M, or M42), focal length, aperture and format. **Edit…** corrects any lens's details, and your corrections stay when the list is updated.
- **Adapters and teleconverters:** an **M42 adapter** switch (M42 lenses are offered only while it's on) and your teleconverters, each with the lenses it fits.
- **On the camera:** with the camera connected, the page shows which lens is on it, with **Add to My Bag** when it isn't marked yet.
  - **K-1 and K-1 Mark II:** read over USB.
  - **KP, K-3 Mark III and other bodies:** the camera names the lens in the photos it takes, so take a picture (**Take Picture** in Live View saves it to the capture folder) and the lens comes from the newest photo that camera took since it connected, never an older photo or another body's. Once you've taken photos with two different lenses, the app has learned where that body reports its lens and reads it over USB from then on, on this Mac. **Learn it without taking photos** folds out a finder that does the same with two reads, one per lens.
  - **A, K, M and M42 lenses** report one code for their whole kind, so with several of one kind the page asks which is on, and remembers until the camera reports another lens.
  - What was read is forgotten when the camera changes, and read again when one connects.

Your lenses are kept in `~/Library/Application Support/PentaxAI/Lenses.json`.

## What leaves your Mac

PentaxAI talks to five places, and only these:

- **Your AI server**, for tips, reviews, summaries and answers. It gets what each feature needs and nothing more:
  - **Live View:** the frame (720 × 480, re-encoded so it carries no metadata), the readings, the camera model, its settings, the photo type, your notes and the coach's last few tips on the same view.
  - **Photo Review:** a resized, re-encoded copy of the photo, its readings, the settings from its file (but not its date or file name), the photo type and your notes.
  - **Settings Check:** the camera model, its settings and what you typed about the shot.
  - **Lens Pick:** the camera model (or the format you picked), the names and details of the lenses you marked, which one is on the camera, the photo type and what you typed about the shot.
  - **Shoot Plan:** what Lens Pick sends, and the place's name, the date and the times, moon, weather and star limits the page worked out.
  - **Test reports:** the test's numbers, the camera's model name (or the nickname you gave it in PentaxUtility) and the lens name.
  - **Manual Helper:** your question, the camera model and settings, and the few manual excerpts that matched, with a picture of up to two pages when they're mostly diagrams.
- **Ricoh's site**, only when you download a manual. Only https links on Ricoh's own sites are fetched.
- **Hugging Face**, only when you download the search model, at a fixed version, checked before it's kept.
- **Apple's map search**, only when you press Plan the Shoot for a place that isn't under Recent: the place name you typed (or the coordinates you typed, to find their time zone).
- **Open-Meteo**, only when you press Plan the Shoot with Get weather on: the place's coordinates, its time zone and the dates. No photos, lens list or camera details go to Apple or Open-Meteo.

A serial number, a file name or a note from the health log is never sent. The manuals' text and your questions are searched on your Mac. The coach's sessions, saved reviews and their ratings stay in `~/Library/Application Support/PentaxAI/`, your photos stay in the capture folder, and logs go to `~/Library/Logs/PentaxAI/` (Camera > Show Log Files).

Server addresses live in the app's preferences on your Mac and the API key in your Keychain. This repository holds no personal details, and a pre-commit check keeps them out; see [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Build it yourself

See [Build and run](#build-and-run). `bash scripts/build-app.sh` builds `build/PentaxAI.app` (arm64, ad-hoc signed). `scripts/make-dmg.sh` builds the app and packages it as the DMGs on the Releases page, named after the version in `Resources/Info.plist`:

```sh
bash scripts/make-dmg.sh             # build/PentaxAI-<version>-beta.dmg (Apple silicon)
bash scripts/make-dmg.sh universal   # build/PentaxAI-<version>-beta-universal.dmg (Apple silicon and Intel)
bash scripts/make-dmg.sh both        # both, one after the other
```

The universal build needs full Xcode from the Mac App Store, not only the Command Line Tools; if Xcode is in Applications, the script uses it for that build without changing `xcode-select`. After making each DMG, the script opens it and checks that the app inside has the architectures in its name (`arm64`, or `x86_64 arm64`). `LABEL=` (empty) drops the word "beta" from the file name. To sign for other Macs, set `SIGN_IDENTITY` to a Developer ID, and `NOTARY_PROFILE` to a notarytool profile to notarize the DMG:

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=yourprofile bash scripts/make-dmg.sh both
```

Each build made by `scripts/build-app.sh` (and so each DMG) carries a build number, the number of commits, and the commit it was built from. **About PentaxAI** shows them, as in "Version 0.11 (build 31, 0aa530f)", and so does the first line of the log, so a bug report can name the exact build. A "+" after the commit means the folder had changes that weren't committed.

To run the tests, `swift run PentaxAITests`. [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out, how the camera engine is kept up to date, and how to edit the coach's guides.

## Credits and licence

PentaxAI is free software under the GNU GPL version 3 (see [LICENSE](LICENSE)), like PentaxUtility.

- The camera engine is [PentaxUtility](https://github.com/tli0312/PentaxUtility)'s, which includes [LibRaw](https://www.libraw.org) under the GNU LGPL version 2.1 (or CDDL 1.0).
- The lens names come from ExifTool's Pentax lens list (copyright Phil Harvey, free software under the same terms as Perl, used here under the GPL).
- The K-1's status block map follows pktriggercord's notes (LGPL 3).
- The search model, [bge-small-en-v1.5](https://huggingface.co/BAAI/bge-small-en-v1.5) by BAAI (MIT licence), isn't part of the app or this repository; the app downloads it from Hugging Face when you ask.
- Shoot Plan's weather comes from [Open-Meteo](https://open-meteo.com/), whose data is free for non-commercial use under [CC BY 4.0](https://open-meteo.com/en/licence); the Weather card credits it with a link. Place names are found with Apple's MapKit, part of macOS.
- Camera manuals are Ricoh's, downloaded from Ricoh's site to your Mac and never included here.

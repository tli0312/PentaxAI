# PentaxAI

A Mac app for Pentax cameras that runs the same camera tests as
[PentaxUtility](https://github.com/tli0312/PentaxUtility) and explains the
results in plain words, using an AI server on your own network.

The AI server can be any OpenAI-compatible server, such as LiteLLM, Ollama
or LM Studio. You enter its address, key and model names in the app; none of
them are written into the code. Every test still shows its numbers when the
server is off.

## What's in 0.10

- **Quick checks on the Mac before anything goes to the AI.** Live View and
  Photo Review now show a row of badges under the picture, worked out on
  the Mac with the AI server on or off. Nothing changes on the AI server,
  and no model runs on the Mac.
  - **Same view, no new call.** With **Auto tips** on, the coach asks the AI
    only when something changed since the last tip: the frame itself (its
    brightness in 32 × 24 blocks), the readings, the settings or the photo
    type. While nothing has, a badge says "Same view as the last tip: no new
    AI call". **Coach Now** (the button that was **Coach**) always asks.
    Each tip's prompt also says whether the camera points at the same view
    as for the last tip, from the frames themselves, so the coach keeps to
    its last tip only on the same view and looks afresh after you turn to a
    new scene, even when the new scene's readings look alike. The model
    gets its last tips only while the view stays the same, and each tip
    only once, so a run of one tip can't carry over to the next scene.
    Pressing **Coach Now** again on an unchanged view gives the same tip on
    purpose. The app log has a line for each tip asked ("Coach Now asked,
    new view (moved 0.084), 0 earlier tips sent") and each tip that came
    back, with whether the AI saw the picture or the readings only.
  - **Sharpness against its neighbours.** Live view frames are small JPEGs,
    so a fixed threshold would mean little. The app scores the fine detail
    in the sharpest parts of each frame and compares it with the last few
    seconds of the same scene: "Sharp", "A little soft: 62% of the detail of
    the sharpest recent frames" or "Soft". Turning to a new scene starts the
    comparison again. Photo Review compares a photo with photos of the same
    scene taken up to 3 places and 10 minutes either side of it, all
    measured the same way, as a culling aid.
  - **Clipping says what it was measured on.** Highlight and shadow
    warnings now end with "(in the live view JPEG)", "(in the JPEG)" or
    "(in the JPEG preview; the RAW keeps more)", with a note under the
    readings. The AI still gets the warnings as before.
  - **Closed eyes.** In General, Portrait, Sports, Street, B&W and Studio,
    the app finds faces with Apple's face landmarks (the request's revision
    is pinned, so a macOS update can't quietly change it) and measures each
    eye's height against its width: "Eyes open", "Eyes look closed" or "1 of
    3 faces". It works best on faces looking at the camera; small and
    turned faces aren't judged. `PENTAXAI_FACE_SAMPLES=/path/to/faces swift
    run PentaxAITests` checks it on your own photos, kept in `open` and
    `closed` folders there; the photos never go in the repository.
- **Apply on Settings Check.** With the camera connected, each finding the
  camera can change over USB (exposure compensation, aperture, shutter
  speed, ISO and white balance) has an **Apply** button that sends it
  through the same path as the live view coach's Apply, checked against the
  camera's own list. When the camera's mode doesn't let it change (aperture
  in Av is set on the dial, for example) or the value isn't on its list,
  the card says so and keeps the manual's steps. Drive, AF area and the
  other findings keep their manual steps as before. Press **Check Again**
  after applying to read the camera fresh.
- **No Reconnect in the Camera menu, for now.** The camera engine can't
  let go of the camera and take it again yet, so Reconnect did nothing
  useful. Turn the camera off and on to disconnect and connect it. The
  Camera menu keeps **Show Log Files**.
- **An overview first on Settings Check.** Each check now opens with how
  to take this kind of photo, in two or three sentences, and its three to
  five key settings: what to aim for, the camera's value now, and whether
  it fits or has a finding below. The findings follow under "Setting by
  setting". The key settings' values come from the camera, never from the
  AI, and their aims are general guidance for the kind of shot.

## What's in 0.9

- **A guide for every kind of photography.** General, Landscape, Astro,
  Macro, Portrait, Sports, Street, B&W and Wildlife now each have a guide
  like Studio's, in `Resources/Guides`, sent with every tip and review of
  that kind. Each one says what a photographer of that kind looks for and in
  what order (Astro: focus on the stars first, a black sky and clipped stars
  are normal; Sports: shutter speed and tracking focus first; Street: the
  moment before technique; B&W: tone and contrast, never white balance), the
  settings that matter, what Live View should and shouldn't coach, and a few
  example tips and reviews. **Edit Guide** and **Use Built-in** work for
  every kind.
- **Guides have version numbers.** The note at the top of each guide has a
  line such as `Version: 1, 2026-12-18`. The version shows beside **Edit
  Guide** and in each tip's and review's footer ("Studio guide v1, built
  in"), and is saved with every tip and review next to your thumbs up or
  down. When a guide is improved, raise its version, and the saved ratings
  show how each version did. Your edited copy in
  `~/Library/Application Support/PentaxAI/Guides` is used without
  rebuilding the app.

## What's in 0.8

- **A studio guide for the coach.** When Studio is picked, Live View and
  Photo Review send the AI a guide to studio photography with every tip and
  review: how to read the lighting pattern (loop, Rembrandt, butterfly,
  split, broad and short) from the nose shadow and the catchlights and how to
  move the key light to get each one, hard and soft light and the key to fill
  ratio, the common faults (hot spots, double catchlights, glasses glare,
  shadows on the backdrop, a missed eye), pose and framing, the settings that
  matter with flash, and a few example tips and reviews that set the tone.
  Nothing changes on the AI server.
- **The guide is a plain text file you can edit.** It ships as
  `Resources/Guides/studio.md`. **Edit Guide**, under the shooting types when
  Studio is picked, opens your own copy in a text editor (in
  `~/Library/Application Support/PentaxAI/Guides`), and the coach uses it
  from the next tip or review on; **Use Built-in** moves your copy to the
  Trash. Each tip and review says which guide it had. The guide's
  "# Live View" section goes only with live view tips, its "# Photo Review"
  section only with reviews, and everything else with both.
- **Studio with flash.** The app reads how a studio shot is lit: in live
  view from the camera's exposure mode (M, X or B means flash; P, Av, Tv, Sv
  or TAv means continuous light), in Photo Review from the file (the flash
  fired, or manual exposure). With flash, the live view shows only the
  modelling lamps, so it sticks to pose, framing, focus on the near eye and
  where the key light is, with no clipping warnings; and neither tab suggests
  exposure compensation or ISO, only aperture, a shutter at or below the
  flash sync speed, and white balance. Photo Review coaches the light on test
  shots, saying which light to move and which way, or by how many stops to
  change its power.
- **A "light" kind of tip.** Tips about where the lights are placed are
  marked as light tips.
- Saved reviews from 0.7 aren't reused, since the prompt changed; press
  **Review** again.

## What's in 0.7

- **AI Coach.** The Live View section is now called **AI Coach**, with three
  tabs in the toolbar: **Live View** (the live view coach, as before),
  **Photo Review** (new) and **Settings Check** (as before, now last).
- **Photo Review.** Pick any photo in a folder on your Mac and press
  **Review** for a few sentences on the photo and up to five tips for the
  next shot, from your quick model. The review uses the photo, readings worked out on your Mac from a
  720-pixel copy of it (clipping, brightness, focus, tilt and stars, as in
  live view), and the settings in its file (lens, focal length, exposure
  mode, aperture, shutter speed, ISO, exposure compensation, metering, white
  balance and flash), so a tip can say what to change, such as "Shutter
  speed 1/250 s (was 1/30 s)".
  - **RAW files** (PEF and DNG) are read from the JPEG preview the camera
    puts inside them, without decoding the RAW. The page says when it falls
    back to a full decode.
  - **Pixel Shift files** are recognised by their four raw frames, and the
    review allows for the tripod and still subject they need.
  - **Apply** shows on a tip only when the photo's camera is connected; it
    sets that one setting for the next shot, and only when you press it.
    Otherwise the tips are advice.
  - When the AI server doesn't answer, is busy or sends a reply that can't
    be used, the app asks again by itself, waiting a little longer each
    time, for up to ten tries, and only then shows what went wrong.
  - Each review is saved on this Mac with your thumbs up or down, so a photo
    you open again shows its last review. **Review Again** asks for a new one.
- **Photo Review follows new photos.** It opens on the newest photo in its
  folder, and moves to a photo Take Picture just saved, like a tether
  viewer. A photo you pick stays on screen until the next new one.
- **Steadier live view tips.** The coach is now told the problems the app
  found (the same warnings as on screen) and deals with the most important
  one; with none, it doesn't invent an exposure or focus problem. It keeps
  to its last tip while that still applies, never reverses a setting it just
  suggested unless a warning now points the other way, and answers the same
  way each time for the same view.
- **More kinds of photography.** Under the five shooting types on Live View
  and Photo Review, a second row adds Sports, Street, B&W, Wildlife and
  Studio, each with its own note to the AI on what matters in that kind
  of photo.
- **The same shooting types on Settings Check.** Its picker now has the
  same two rows as Live View and Photo Review, with My own words where they
  have General: My own words, Landscape, Astro (was Stars), Macro and
  Portrait, then Sports, Street, B&W, Wildlife and Studio.
- **Choose where Take Picture saves.** The Live View tab shows the capture
  folder under Take Picture, with a **Folder** menu to change it, go back to
  the default (`Pictures/PentaxAI`) or show it in Finder. It can change while
  live view is off. Photo Review opens this folder unless you pick another
  one there, and after a shot a **Review** link opens the photo in Photo
  Review.

## What's in 0.6

- **Manual search by meaning runs on this Mac.** The Manual Helper no longer
  needs an embedding model on your AI server. Under **Settings > Manuals**,
  **Search by meaning** downloads BAAI's
  [bge-small-en-v1.5](https://huggingface.co/BAAI/bge-small-en-v1.5) (MIT
  licence, about 134 MB) from Hugging Face when you press **Download**. The
  app fetches the three files at one fixed version, checks each file's size
  and checksum, and keeps them in its support folder. It runs the model
  itself with Apple's Accelerate framework: no Python, no extra app and no
  server. **Test** loads it and checks that a question finds its passage;
  **Delete** removes it.
- **One rebuild after the download.** Once the model is there, the app gives
  every indexed manual new vectors from it, without reading the PDFs again.
  Vectors from your server's old embedding model are no longer used.
- **Keywords still work without it.** Without the model, the Manual Helper
  searches by keywords and says so, with a button to get the model.
- **AI Server keeps only the chat models.** The Embedding model row and its
  line in Test Connection are gone. Saved and exported profiles still open.

## What's in 0.5.1

- **A tidier window.** The sidebar has four sections instead of ten rows:
  - **Live View**: the Live View Coach, and the Settings Check beside it.
  - **Camera Report**: the Hot Pixel, AF Fine-Tune, Lens Test, Star Focus
    and Camera Health reports.
  - **Manual Helper**: unchanged.
  - **Settings**, at the bottom: AI Server, Manuals (the download page),
    and Thresholds, which moved off the AI Server page.

  Sections with more than one page have a picker in the window's toolbar.
  The app opens on Live View the first time, and remembers the section and
  page you had open after that. The toolbar's AI dot opens Settings > AI
  Server.
- **AI summaries stand out.** Each report's AI summary sits on its own
  highlighted card right under the verdict.
- **One-line page headers.** The report and Settings Check descriptions
  moved into the title's tooltip, as on the Live View Coach.

## What's in 0.5

- **Live View Coach.** A new screen that turns on the camera's live view
  and shows it on the Mac, with readings worked out from each frame: how
  much of the frame is clipped white (and in the top third, where the sky
  usually is, and per colour), how much is clipped black, the brightness
  spread, how much of the frame focus peaking marks and where, the
  horizon's tilt (from Apple's Vision framework), whether the view is
  moving, and in Astro the stars found and their size. Warnings show over
  the picture when one of these crosses its line. The readings and
  warnings need no AI server.
- **One tip at a time.** Press **Coach**, or leave **Auto tips** on and the
  coach asks by itself once the view has been steady for 2 seconds and
  something changed since the last tip, at most once every 5 seconds. A
  newer request cancels an older one, and a tip that was on its way when
  the view moved is dropped. The quick model gets the frame (720 × 480,
  made fresh from the pixels, so no metadata), the readings, the settings
  the app can name and what each changeable setting can be set to, the
  shooting mode, your notes, and the last three tips. It answers with a
  short tip, the reason, and a suggested change of exposure compensation,
  aperture, shutter speed, ISO or white balance when one would help.
- **Checked before it's shown.** A tip that uses a number that isn't in
  the readings, the settings or its own suggestion gets one more try. A
  suggested value is shown only when it's on the camera's own list for
  that setting; otherwise the tip stays and the change is left off, with
  why.
- **Shooting modes.** General, Landscape, Astro, Macro and Portrait change
  what the coach watches: Astro ignores the black sky and watches star
  size, Portrait and Macro have no horizon to level.
- **Rate the tips.** Thumbs up or down on each tip. Each session (tips,
  readings, a small thumbnail and your ratings) is saved on this Mac;
  **Show Sessions in Finder** opens the folder.
- **Apply, and exposure controls.** A tip that suggests a change has an
  **Apply** button: press it and the app sends that one value to the
  camera, after checking it's still on the camera's list and the camera's
  mode lets it change. Under the picture, menus for exposure
  compensation, aperture, shutter speed, ISO and white balance list the
  values the camera allows; picking one sends it to the camera, so you
  can follow a tip your own way. A setting the camera's mode controls (the
  aperture in Tv, for example) shows but can't be picked. White balance
  offers the named presets (Auto, Daylight, Fluorescent, Tungsten, Flash)
  the camera lists. While live view runs, the settings are read again
  every 3 seconds, so a dial turned on the camera shows here.
- **Focus and Take Picture.** Under the picture are PentaxUtility's focus
  buttons: ◀◀◀, ◀◀ and ◀ move focus nearer by 5, 2 and 1 steps, ▶, ▶▶
  and ▶▶▶ farther, **AF** autofocuses, and **Reverse** swaps near and far
  for a lens that turns the other way. The camera moves the lens only in
  live view, with the camera and lens set to AF. **Take Picture** takes
  one photo (autofocusing first while **AF first** is on; turn it off to
  keep focus where the buttons put it) and saves it to `Pictures/PentaxAI`
  on your Mac, with the camera's own copy left on its card. **Show in
  Finder** opens the last one. Live view comes back by itself a moment
  after the shot.
- **Its own log.** PentaxAI's session log now goes to
  `~/Library/Logs/PentaxAI`, named `PentaxAI-…`, instead of PentaxUtility's
  folder (Camera > Show Log Files opens it).
- **Only on your press.** Nothing on the camera changes unless you press
  Apply, pick a value or press a focus button, and the shutter fires only
  when you press Take Picture. Tips never take a photo for you.

## What's in 0.4.1

- **Settings Check.** A new screen for the moment before you shoot. Pick
  what you're about to shoot (Stars, Portrait, Landscape, Sports, or your
  own words, such as "birds in flight from a hide") and add anything else
  that matters, such as "handheld" or "indoors, no flash". Press **Check
  Settings**: the app reads the connected camera's settings fresh and the
  quick model reviews them for that shot. Each setting that doesn't fit
  shows what it is now (as the camera reported it), what to set it to, and
  why, marked **Change** when it will likely spoil the shot or **Worth a
  look** when it's a judgment call. For example: Shake Reduction on for a
  tripod star shot, or AF.S for sports.
- **The manual page for each change.** Under each finding, the Manual
  Helper looks up how to make that change in the camera's manual and shows
  the steps with the pages they came from; a page opens beside the check.
  The lens, focal length and aperture range aren't menu settings, so those
  get no page.
- **Checked like the other answers.** The model only sees the settings the
  app can name. A finding that names a setting it wasn't given, suggests
  the value the setting already has, or uses a number that isn't in the
  settings, your plan or its own suggestion gets one more try; after that
  the findings that pass are shown and the rest are left out, with why.
  Settings the app can't name yet (the AF area) are listed as not checked.
- It only reads. You change the settings on the camera, then press **Check
  Again** to see them pass. The check reads the camera even when the
  Manual Helper's **Use camera settings** box is off.

## What's in 0.4

- **Manual Helper reads your camera.** With a camera on USB, the helper reads
  its current settings before it answers (exposure mode, aperture, shutter
  speed, ISO, exposure compensation, white balance, AF or MF, metering,
  drive and file format) and shows the ones your question is about next to
  the answer, as in "Your K-1 now: Focus: Manual focus (MF)". On the K-1 and
  K-1 Mark II it also reads the lens (name, focal length now and aperture
  range), Shake Reduction, AF.S or AF.C, white balance fine adjustment,
  exposure bracketing, Custom Image, JPEG quality and size, PEF or DNG,
  color space, flash mode and flash compensation, and the Auto ISO range. The model gets
  those settings too, so it can say "your camera is in MF, so switch to AF
  first". That note is checked like the rest of the answer: a note that
  names a number the camera didn't report is dropped. It only reads; nothing
  in the Manual Helper ever changes a setting on the camera.
- **Show Settings** above the questions lists everything the camera reported
  and when, with **Read Again**. A value the app can't name yet shows its
  camera code and is never sent to the model. Turn off **Use camera
  settings** to ask without them. Settings are only used when the question
  is about the connected camera's manual.
- **Checking the settings on a camera.** The K-1's extra settings come from
  the camera's status block, mapped from pktriggercord's notes. Change one
  setting on the camera and press **Read Again**: the list shows which
  places in the block changed, and **Copy** puts the list and the changes
  on the clipboard to send. The AF area mode is shown as a code until it's
  mapped. The KP and K-3 Mark III get the first ten settings only, until
  their blocks are mapped.
- Questions with MF, AF, WB, EV or SR also search for the words the manual
  spells out ("manual focus", "focus mode"), so "How do I turn on MF?" finds
  the focus mode switch.

## What's in 0.3

- **Manual Helper.** Ask a question about a setting or a menu and get a short
  answer with the menu steps and the manual pages it came from. Press a page
  to open the manual at that page beside the answer. Answers come only from
  the manuals in your Manuals folder: the model must cite the excerpts it was
  given, an answer that cites a page it wasn't given is rejected, and when
  the manual doesn't cover something it says so. Pick a camera to search only
  its manual; the connected camera is picked for you. Manuals draw buttons
  and dials as icons, which come out of the PDF as stray letters; the index
  marks them, and the model gets a picture of the page so it can name the
  button. **Pages searched** under each answer shows what the model was
  given.
- **Manuals screen.** Shows the Manuals folder, downloads the English
  operating manuals from Ricoh (KP, K-1, K-1 Mark II and K-3 Mark III to start
  with), and lists what's indexed. The download list can be edited in the app
  when Ricoh moves a link, and only https links on Ricoh's own sites are
  downloaded. When a camera connects and its manual isn't in the folder, the
  app offers to download it; nothing downloads until you press Download.
- **Search index.** The PDFs are read into a small SQLite index on this Mac:
  keyword search (exact on menu names like AF.S) and, when an embedding model
  is set under **AI Server**, meaning search too. Without an embedding model
  the helper still works on keywords. (Since 0.6 the search model runs on
  this Mac instead.) A PDF you add, change or remove is
  picked up the next time the app starts or you press **Check Folder Again**.
- **Test questions.** **Make Test File** puts `test-questions.json` in the
  Manuals folder with example questions; fill in the printed page numbers
  each answer should cite (or `"notInManual": true`), then **Run Test
  Questions** checks every answer.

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

1. Bring PentaxUtility up to date and add the engine changes PentaxAI
   needs, which aren't in PentaxUtility's `main` yet: reading camera
   settings (0.4 and later), and live view frames, the white balance
   write, focus moves, taking a photo and PentaxAI's own log (0.5 and
   later):
   ```sh
   cd ~/Code/PentaxUtility
   git switch main && git pull
   git switch -c engine-camera-settings
   git am ../PentaxAI/engine-patches/0003-Engine-read-camera-settings-for-other-apps.patch
   git am ../PentaxAI/engine-patches/0004-Engine-live-view-frames-and-white-balance-for-other-.patch
   git am ../PentaxAI/engine-patches/0005-Engine-photos-autofocus-and-focus-moves-for-other-ap.patch
   git am ../PentaxAI/engine-patches/0006-Engine-name-the-session-log-after-the-app-it-runs-in.patch
   swift run RunTests
   ```
   PentaxUtility 1.0.1 and later already has 0003 to 0006.
   The tests end with `All 147 tests passed`.
2. Build the app and run PentaxAI's tests (no camera, network or AI server
   needed for the tests):
   ```sh
   cd ~/Code/PentaxAI
   bash scripts/build-app.sh
   swift run PentaxAITests
   ```
   The tests end with `All 168 tests passed`. The app lands in
   `build/PentaxAI.app`. The first build also compiles
   LibRaw from PentaxUtility, so it takes a few minutes longer.
3. Start it with `open build/PentaxAI.app`, open **Settings > AI Server**, choose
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
gives. Never a serial number, a file name or a note from the health log, and a
photo you took only when you ask for a Photo Review of it (see below). By default the app only talks to addresses on your
own network; a public address needs the **Allow a public address** switch.

To catch mistakes before they're committed, run `scripts/install-hooks.sh`
once. The pre-commit hook runs `scripts/privacy-check.sh`, which flags IP
addresses, email addresses and `/Users/<name>/` paths in the files you're
committing, plus any words you list in `LocalSettings/privacy-terms.txt`
(one per line; that folder is never committed). Put your own host names
there.

Camera manuals go in the `Manuals/` folder in this project, and the search
index lives in the app's support folder on this Mac; neither is ever
committed. For a manual question, the AI server gets the question, the camera
model, the camera's current settings when it's connected (only the ones
the app can name, never a serial number) and the few manual excerpts that
matched (and a picture of up to two of
those pages, when a page is mostly a diagram or shows button icons). For a
Settings Check, it gets the camera model, the settings the app can name and
what you typed about the shot; each change's manual lookup is a manual
question like any other. For a Live View Coach tip, it gets the live view
frame (720 × 480, re-encoded so it carries no metadata), the readings, the
camera model, the settings the app can name with the values each changeable
one allows, the shooting mode, your notes for the coach and up to three
of its last tips on the same view. For a Photo Review, it gets
a copy of the photo you picked (resized to the image size in your AI server
settings and re-encoded, so it carries no metadata), the readings, the
settings from the photo's file (not its date or file name), the shooting
mode, your notes for the coach, whether it's a Pixel Shift file, and, when
the photo's camera is connected, the values each changeable setting allows.
The coach's sessions, with their thumbnails and ratings, and the saved photo
reviews stay in the app's support folder on this Mac, and the photos you
take with Take Picture stay in the capture folder you chose (by default
`Pictures/PentaxAI`); none of them is sent anywhere. The downloader only fetches https links on
Ricoh's sites.

The search model comes from Hugging Face only when you press **Download**,
at a fixed version, over https, and is checked before it's kept. Nothing is
sent to Hugging Face but the requests for those files. The model then runs
on this Mac: the manuals' text and your questions are never sent anywhere to
be searched.

## How it's laid out

- `Sources/AIClient`: the OpenAI-compatible client (model list, chat,
  embeddings), server profiles, and the rule on which addresses it may use.
- `Sources/ManualIndex`: the manual helper's engine: the download list and
  downloader, reading PDF pages and their printed page numbers, the SQLite
  search index, the on-Mac search model (`LocalEmbedding`: its download and
  checks, a WordPiece tokenizer, a safetensors reader and a BERT encoder on
  Accelerate), the camera settings the helper reads (with the K-1's status
  block map and the lens list), the check on the model's cited answer
  and its note on the camera, and the Settings Check's prompt and the
  checks on its findings.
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
  (`SettingsApply.swift`).
- `Resources/Guides`: the coach's guide for each kind of photography, plain
  text that `scripts/build-app.sh` copies into the app.
- `Sources/PentaxAI`: the app: window, settings, Keychain, camera link,
  sidebar's four sections (AI Coach with Live View, horizon from Vision,
  Photo Review and Settings Check; Camera Report; Manual Helper; Settings
  with AI Server, Manuals and Thresholds).
- `Tests`: run with `swift run PentaxAITests`. The AI tests use a fake server.
- `scripts`: building the app, updating the engine, the privacy check, and
  `generate-lens-list.py`, which makes the lens list from ExifTool's.
- `engine-patches`: the PentaxUtility changes this needs, until they're
  merged there. The earlier patches are now part of PentaxUtility's `main`.

## Licence

GPLv3, like PentaxUtility. The app includes LibRaw (LGPL 2.1 or CDDL 1.0)
through the shared engine. The lens names come from ExifTool's Pentax lens
list (copyright Phil Harvey, free software under the same terms as Perl,
used here under the GPL). The K-1's status block map follows pktriggercord's
notes (LGPL 3).

The search model, bge-small-en-v1.5 by BAAI (MIT licence), isn't part of the
app or this repository; the app downloads it from Hugging Face when you ask.

PentaxAI 0.10 beta: the first downloadable build. An AI coach for your Pentax camera on your Mac: tips on the live view, reviews of the photos you've taken, a check of your settings before a shot, camera test results in plain words, and answers from the camera's manual with the page they came from. It works with any OpenAI-compatible AI server you choose. Needs macOS 14 Sonoma or later.

Which DMG to download
- PentaxAI-0.10-beta.dmg: for Macs with Apple silicon (M1 or later). Pick this one if you're not sure.
- PentaxAI-0.10-beta-universal.dmg: for Intel Macs. It also runs on Apple silicon, but it's larger. It hasn't been tried on an Intel Mac yet, so please open an issue to say whether it works on yours, with your Mac model and what you tried.
To check which Mac you have, choose Apple menu > About This Mac: "Chip" means Apple silicon, "Processor" with an Intel name means Intel.

To install, open the DMG and drag PentaxAI to Applications. The app isn't notarized, so the first time you open it, go to System Settings > Privacy & Security and press Open Anyway.

The AF Fine-Tune, Lens Test, Star Focus and Camera Health reports read tests run in PentaxUtility, so install PentaxUtility too if you want those. Only one app can hold the camera at a time, so quit PentaxUtility before connecting the camera in PentaxAI. The README covers setting up the AI server, and CHANGELOG.md lists every change.

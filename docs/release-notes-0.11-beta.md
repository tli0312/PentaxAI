PentaxAI 0.11 beta: Lens Helper. Mark the lenses you own under Settings > Lenses, and the new Lens Pick tab in AI Coach picks the best one from your bag for the shot you're about to take, with a runner-up and an aperture to start from. Needs macOS 14 Sonoma or later.

What's new
- Settings > Lenses: ExifTool's Pentax lens list (189 K-mount lenses) with an In my bag switch per lens, search and filters, lenses added by hand (Takumar, K, M, A and M42 lenses), corrections that survive list updates, an M42 adapter switch and teleconverters with the lenses they fit.
- The lens on the camera: the K-1 and K-1 Mark II report it over USB. The KP, K-3 Mark III and other bodies name it in their photos; after photos with two different lenses, the app learns to read it over USB too.
- AI Coach > Lens Pick: the ten photo types or your own words; the connected body's format, or a Full frame / APS-C switch with no camera; teleconverter combinations (a 300mm F4 with a 1.4x shows as 420mm F5.6); a note when the K-1 shoots a DA lens in crop mode. It never names a lens you don't own, and without an AI server simple rules per photo type pick instead.
- About PentaxAI shows the build number and commit.

Which DMG to download
- PentaxAI-0.11-beta.dmg: for Macs with Apple silicon (M1 or later). Pick this one if you're not sure.
- PentaxAI-0.11-beta-universal.dmg: for Intel Macs. It also runs on Apple silicon, but it's larger. It hasn't been tried on an Intel Mac yet, so please open an issue to say whether it works on yours, with your Mac model and what you tried.
To check which Mac you have, choose Apple menu > About This Mac: "Chip" means Apple silicon, "Processor" with an Intel name means Intel.

To install, open the DMG and drag PentaxAI to Applications. The app isn't notarized, so the first time you open it, go to System Settings > Privacy & Security and press Open Anyway.

The AF Fine-Tune, Lens Test, Star Focus and Camera Health reports read tests run in PentaxUtility, so install PentaxUtility too if you want those. Only one app can hold the camera at a time, so quit PentaxUtility before connecting the camera in PentaxAI. The README covers setting up the AI server and Lens Pick, and CHANGELOG.md lists every change.

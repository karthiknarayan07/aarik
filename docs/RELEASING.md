# Releasing

Releases are Mac only for now. Pushing a tag `vX.Y.Z` runs `.github/workflows/release.yml`, the only workflow: it
builds the DMG and publishes it as a GitHub Release, in about 4 minutes. It runs **no tests**; run them on your Mac
first. No Apple Developer account is needed: the app is ad-hoc signed and not notarized.

## Release a new version

Run these from the repository root, with everything for the release already committed. `X.Y.Z` is the new version.

1. Run the tests:

   ```sh
   scripts/verify.sh --only mac
   ```

2. In `CHANGELOG.md`, add a section `## [X.Y.Z] - YYYY-MM-DD`.

3. Bump the version, commit and push to `main`:

   ```sh
   scripts/bump-version.sh X.Y.Z
   git commit -am "chore: release X.Y.Z"
   git push origin HEAD HEAD:main
   ```

4. Tag and push. This publishes the release; the tag message becomes its notes.

   ```sh
   git tag -a vX.Y.Z -m "What changed, in a few lines"
   git push origin vX.Y.Z
   ```

5. Watch it finish. The DMG is then on the repository's Releases page.

   ```sh
   gh run watch
   ```

## What the workflow does

1. Fails before building if the tag doesn't match `MARKETING_VERSION` in `Config/macOS.xcconfig`.
2. Builds the DMG with `scripts/make-dmg.sh` on the `xcode-27` runner, using the workflow run number as the build number
   (`CFBundleVersion`), so every release counts up.
3. Signs the DMG with the update key and writes `appcast.xml`, the list the app's updater reads. Skipped, with a
   warning, while `APP_UPDATE_PUBLIC_KEY` is empty.
4. Publishes the GitHub Release with the DMG and `appcast.xml`. The notes are the tag message followed by the install
   steps.

## In-app updates (Sparkle)

The app checks `https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml`, which always points at the
newest release's feed, so nothing besides the release itself is hosted anywhere. It offers an update when the feed's
build number (`CFBundleVersion`, the workflow run number) is higher than the installed one, checks the signature against
the public key built into the app, and replaces the app. Only builds made after the key was set can update themselves:
older ones have no key.

**One-time setup (on your Mac).** Run this once and follow its prompts. It creates the signing key in your login
keychain (choose Always Allow when asked), stores it as the GitHub secret `SPARKLE_ED_PRIVATE_KEY`, and writes the
public key into `Config/macOS.xcconfig`. The private key never goes into the repository, a chat or a log.

```sh
scripts/setup-update-keys.sh
```

Commit the changed `Config/macOS.xcconfig` and release as below. Keep the keychain item: it is your backup. If the key
is lost or replaced, installed copies can no longer update and people must download the app again by hand. Never change
the public key once a release with it is out.

**Check it works.** Install a release made after the setup (move it to Applications and open it once). Then publish the
next release and, in the installed app, choose Aarik ▸ Check for Updates… It should find the new version, download it,
and offer Install and Relaunch. A release made before the key was set shows no updates: the app's updater is off.

If macOS asks to let the app modify other apps (System Settings ▸ Privacy & Security ▸ App Management), allow it.

## When something fails

- **"APP_UPDATE_PUBLIC_KEY is set but the secret is missing" / "no signature":** the one-time setup wasn't finished, or
  the public key in `Config/macOS.xcconfig` isn't the one that belongs to the secret. Run the setup script again.
- **Tag does not match MARKETING_VERSION:** delete the tag (`git push --delete origin vX.Y.Z`, `git tag -d vX.Y.Z`),
  run `scripts/bump-version.sh`, commit, and tag again.
- **The build fails:** fix it and push to `main`. If nothing was published, delete the tag as above and tag again; if a
  release exists, release the next version instead.
- **"Account is locked due to a billing issue":** check the payment information in your GitHub billing settings, then
  rerun the workflow (`gh run rerun <run-id>`).
- Re-running a failed workflow is safe: if the release already exists, only its DMG is replaced.
- `vide input not ready for 30.0 seconds` in a compression test: the test fixture writer stalls now and then. Run
  `swift test --filter CompressionFixtureTests` in `Packages/Tools/Convert` again.

## Deeper checks (before a release that changes the engine, the queue or file handling)

Both sanitizers, for each package:

```sh
cd Packages/Core && swift test --sanitize=thread && swift test --sanitize=address
```

```sh
cd Packages/Tools/Convert && swift test --sanitize=thread && swift test --sanitize=address
```

## Performance checks (on the release Mac)

The 20 % rule is checked on the Mac the baselines were recorded on, with nothing else running:

1. Engine benchmark, Release build, against the stored baseline (fails on more than 20 % worse time or memory):

   ```sh
   cd Packages/Core
   RUN_PERF_TESTS=1 swift test -c release -Xswiftc -enable-testing --filter PerformanceTests
   ```

   After a deliberate change that moves the numbers, record the new baseline the same way with
   `RECORD_PERF_BASELINE=1` added, and commit `Tests/PerformanceTests/Baselines/baselines.json`.
2. Launch time: run `LaunchPerformanceTests` (UI tests, Release; see the file's header) and compare with the baseline
   (set "Max % Regression" to 20).
3. By hand, Release build: cold launch under 1 s, idle CPU under 1 %, idle memory under 150 MB, no hang over 250 ms
   in the Hangs instrument during a 20-video batch, and a 50-video batch with memory flat (under 10 % growth after
   warm-up) and every original intact on each failure.
4. E2, a real variable-frame-rate clip: the test fixtures for variable frame rate have no audio (a writer stall with
   audio was seen and its cause never found; the engine's stall deadline now fails such a job as "The encoder stopped
   responding" instead of hanging). So check the real case by hand: take one iPhone clip that has variable frame
   rate, audio and metadata (a screen recording or a slow-motion clip), convert it with the Release build, and confirm
   it finishes, the audio and metadata are kept (the report shows nothing lost) and the sound stays in sync. Use a
   test clip you made for this and keep it out of the repository; never commit personal media.

## The iOS app (later: owner, on a real iPhone)

Scrolling and large-library checks, with `scripts/device-perf.sh`, are in `docs/testing/performance-and-device.md`.

Releases are Mac only for now; this section applies once the iOS app ships.

`scripts/verify.sh --only ios` and `scripts/ios-ui-tests.sh` cover what a Simulator can show: the iOS build, the package
tests, and the unit and UI tests on one iPhone. The Simulator has no hardware encoder, no thermal or battery state, no Live
Activity on a lock screen, no widget gallery, no Control Center and no real Photos library, so everything below is run by
hand, on a physical iPhone with a Release or TestFlight-style build, before tagging. Use **test assets only**: record or
import a few short clips for this; never run Replace against your own library.

Tick each line in the release notes (copy this list into the tag's PR).

**Background continuation and expiry**

- [ ] Queue three videos, start the run and lock the phone or switch apps. The system shows the continued-processing task
  (progress in the Live Activity and the system's task UI) and the run keeps going.
- [ ] Open the app again mid-run: progress is where it should be, nothing restarted.
- [ ] Cancel the system task from its own UI (or let the grant expire by leaving it long enough on a long queue): the
  running job returns to the queue, no partial file shows in Files or Photos, the original is untouched, and the
  queue is paused with a clear message. Resume finishes it.
- [ ] Force-quit the app mid-encode, reopen it: the job is queued again and restarts; no partial output remains in
  Work or in the output folder.

**Live Activity**

- [ ] The Lock Screen and the Dynamic Island show the current item, progress and the queue count while running.
- [ ] It updates about once a second (not faster), and ends on finish, on Cancel All and on Pause.
- [ ] With Live Activities turned off for the app in Settings, the app still runs and doesn't warn or crash.

**Battery, thermal and Low Power Mode**

- [ ] Low Power Mode on: the run slows to one video at a time without pausing, and turning it off restores the speed
  setting's limit.
- [ ] Battery at 20 % or less and unplugged: the queue shows the low-battery warning in the Queue and Live Activity and
  keeps running; plugging in or charging past 25 % clears it.
- [ ] Heat: convert a long batch in a warm room or with the phone in the sun. At Serious the queue slows to one job; at
  Critical it holds and says why. No job fails because of the hold.
- [ ] Energy Log: run Instruments' Energy Log (or the Xcode Energy gauge) over a 10-minute batch and confirm the app is not
  "Very High" while idle and that the work stops when the queue empties (PERFORMANCE.md).

**Share sheet, widget and Control**

- [ ] Share a video from Photos and from Files to the app: the extension shows the confirmation within a second or two,
  skips non-videos with a count, and "Open" opens the app with the video in the library. Share a 2 GB+ video and 20
  videos at once: the extension stays responsive and isn't killed (memory cap).
- [ ] Home Screen widget, small and medium: shows space saved and the queue count, and changes when the queue changes
  without polling (add a video, finish one).
- [ ] Control Center control: pause and resume with the app in the foreground, in the background and **not running**.
  Toggle it with the app force-quit, then open the app: the control's state wins (the queue opens paused or running as
  the control left it).

**Replace to Recently Deleted (test assets only)**

- [ ] Convert two test videos from Photos with Replace on. The smaller copies are saved and verified first. The bar
  "Move 2 Originals to Recently Deleted…" appears in the foreground only, one system confirmation covers the batch, and
  declining it leaves both originals and both copies.
- [ ] After confirming, the originals are in Recently Deleted (restore one to prove it), the copies are in the library with
  the metadata (date, location, camera) intact.
- [ ] Limited Photos access: assets outside the limited set stay pending and are never touched. Denied access shows the
  native state and downloads nothing.

**Adaptive layout (deferred: the UI test matrix is iPhone only for now; iPad and Duo come later, and the Simulator can't fold a Duo or enter split view)**

- [ ] iPad, split view and Slide Over at every width: the selection, an open sheet and a running job survive resizing.
- [ ] iPhone Duo Simulator (iOS 27.1) postures, by hand with Hardware ▸ Device ▸ Posture (or the Simulator's posture
  control): folded (outer screen, compact stack), half-open and open (inner screen, sidebar + detail). In each, switch
  posture while a job runs and while an inspector or Settings is open: nothing reloads, nothing restarts, and the
  selection is unchanged. The UI tests don't cover the iPad or the Duo yet (deferred); when they return, the Duo runs at its default posture because XCUITest can't set a posture.
- [ ] Dynamic Type at AX3 and AX5, light and dark, on the phone: no clipped or unreachable control.

**Gate**

The first release that ships the iOS app needs the Mac and iOS tests passing locally **and** this checklist done. The
performance checks above (Mac) and in `PERFORMANCE.md` (iOS, `scripts/ios-ui-tests.sh --perf`) are also run first.

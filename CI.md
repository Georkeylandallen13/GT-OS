# Cloud build

The build runs on GitHub, no Mac needed. Unsigned, so it proves the code
compiles and links, nothing else. It does not install anything and does not
touch Bluetooth.

## Run it from the phone

1. Open github.com/Georkeylandallen13/GT-OS in Safari.
2. Tap the Actions tab.
3. Tap "iOS build" in the left list.
4. Tap "Run workflow", pick branch main, tap the green Run workflow.
5. The run appears at the top of the list. Tap it to watch the steps.

## Where the results are

- Logs: open the run, scroll to Artifacts, tap "build-logs". That zip holds
  `00-schemes.txt`, `01-simulator-build.txt`, `02-device-build.txt` and
  `03-issues.txt` with every warning and error line.
- The compiled simulator app: Artifacts, `GTOS-simulator-app`.
- Inline: open the run and tap the "Build for iOS Simulator" step, the log
  renders in the browser.

Artifacts only exist after a run finishes. If the Artifacts section is missing,
the run either failed before the upload step or was cancelled.

## What the workflow actually does

1. `xcodebuild -version`, and lists the schemes in the project, into a log.
2. Debug build aimed at `generic/platform=iOS Simulator`, signing fully off.
3. Release build aimed at `generic/platform=iOS`, signing fully off.
4. Greps every log for `error:` and `warning:` into `03-issues.txt`.
5. Uploads the logs and the simulator bundle as artifacts.

Settings used to disable signing, so nothing needs a certificate:

    CODE_SIGNING_ALLOWED=NO
    CODE_SIGNING_REQUIRED=NO
    CODE_SIGN_IDENTITY=""

## Runner note

The workflow uses `macos-latest`. It was first written as `macos-14`, and that
label is retired: the job was cancelled one second after starting with no steps
run. `macos-latest` is the label that still exists.

If the job sits in "Queued" and never starts, GitHub is not allocating a macOS
runner for the account. On github.com open Settings, then Billing and plans,
and check Actions: a payment method and an Actions spending limit have to be in
place for macOS minutes. Ubuntu jobs run fine without it, macOS ones do not
start.

## Honest limits

- A green run means it compiles, links and produces an unsigned .app.
- It does not mean the app is signed, installed, or tested on your iPhone.
- No certificate or profile lives in this repo, on purpose. Installing on a
  phone needs a signed build, which needs your Apple ID and either a Mac or a
  release pipeline that holds your signing certificate as an encrypted secret.

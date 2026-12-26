# Make a release

`scripts/release.sh` makes a signed and notarized `Veto-v<version>-macos-universal.zip`. It publishes nothing.

## Once, on the day the certificate arrives

1. Use a Mac with Xcode 26 or later: `xcodebuild -version`. An older Swift builds an app without the speech engine of macOS 26.
2. In Xcode > Settings > Accounts, choose the team, then Manage Certificates > + > Developer ID Application. Only the Account Holder of the team can make it.
3. Check it: `security find-identity -v -p codesigning` must show one line with `Developer ID Application`.
4. In Keychain Access, export the certificate with its private key to a `.p12` file with a password, and keep it outside this Mac and outside this repository.
5. On account.apple.com, make an app-specific password. Then run this. It asks for the password, so the password is never in a command:

   ```sh
   xcrun notarytool store-credentials veto-notary --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
   ```

The other way, with no app-specific password: `xcodebuild -exportArchive` with the method `developer-id` and the destination `upload`, and then `xcodebuild -exportNotarizedApp`. It uses the account that is open in Xcode. `scripts/release.sh` does not do this.

If Xcode says that only the Account Holder can make the certificate, and you are the Account Holder, it is a known defect of Xcode. Make a certificate signing request in Keychain Access, use it at developer.apple.com > Certificates, and add the file with `security import`.

## Each release

1. Raise `version` in `Sources/MiniBoxPresentation/PresentationCapture.swift`, commit, and wait for the CI to pass.
2. Run `./scripts/release.sh --dry-run` to read the commands. Then run `./scripts/release.sh`.
3. It ends with `Ready:`, the path of the zip and the sha256. If it stops, nothing has the final name: fix the reason and run it again.
4. Test the zip on another Mac, or with another user of this Mac. Send it with AirDrop or download it with a browser, so that macOS checks it as a download. Open it. macOS asks once if you want to open an app from the internet, and says that Apple found no malicious software. That question is normal. A message that it cannot be opened is not.
5. In that copy, try the microphone, the camera of the Panel, and a link read from the browser. Those are the three entitlements.
6. Push the commit. Then run the `gh release create` command that the script printed. This is the step that publishes.

If Apple answers `Invalid`, the script shows the log with the file and the reason. If the wait ends after 2 hours, run the script again later: the first notarization of a new team can be slow.

The first signed copy that replaces a local build asks for the macOS permissions again. Later ones keep them.

## Entitlements

Each one opens something that the hardened runtime closes. Do not add one without a failure that shows the need.

| In `scripts/entitlements.plist` | Why |
| --- | --- |
| `device.audio-input` | Dictation and Brainstorm: `MiniBoxListener.swift`, `MiniBoxLiveLine.swift` |
| `device.camera` | Moves the Panel with the hand: `MiniBoxSpatialCameraPipeline.swift` |
| `automation.apple-events` | Reads a page in the browser: `MiniBoxBrowserPage.swift` |

Not there, because the code does not need them: network and files (only the App Sandbox asks for them, and Veto is not in it), child processes (the hardened runtime allows them), JIT (WebKit runs JavaScript in its own process), and foreign libraries (Veto loads none).

## Why a zip and not a DMG

The ticket of Apple is stapled to the app, so it also works with no internet. The updater in the code reads only `.zip`. A DMG would be a second thing to sign, notarize and check, for the same app.

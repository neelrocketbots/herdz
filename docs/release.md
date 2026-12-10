# Releasing Herdz to TestFlight

Two ways to ship a build, both through `scripts/release.sh`:

- **Locally**: uses the Apple ID signed in to Xcode.
  - `scripts/release.sh` archives and exports a signed App Store `.ipa` under `.worktrees/_bench/release/<build>/export/`, without uploading it.
  - `scripts/release.sh --upload` archives and uploads the build.
- **GitHub Actions**: the `Release` workflow (`.github/workflows/release.yml`) runs on a manual dispatch or when you push a `v*` tag. It runs on your own Mac through a self-hosted runner (`runs-on: [self-hosted, herdz]`). It uploads with an App Store Connect API key and signs with the Apple Distribution identity in your login keychain, or with a .p12 from secrets. Its build number is `github.run_number`.

Build numbers must keep increasing within one version (`MARKETING_VERSION` in `App/project.yml`). A local build defaults to a UTC timestamp such as `202612091530`, which is far larger than any CI run number. So after a local upload, CI uploads for the same version are rejected. Choose one path per version, or raise `MARKETING_VERSION` when you switch.

## One-time setup in Xcode (local uploads)

In Xcode, open Settings > Accounts and add your Apple ID, then put your team ID in `App/Config/Local.xcconfig` (`DEVELOPMENT_TEAM = ABCDE12345`; the file is gitignored). `-allowProvisioningUpdates` then creates the App Store profile for `io.herdz.app` the first time you export.

## One-time setup for the workflow

1. **Runner**: register a self-hosted runner for the repository on your Mac with the label `herdz`, the label the workflow targets. Set the repository variables `SIM_ID` (a simulator UDID for the app tests) and, optionally, `SIM_LOCK`. Jobs run as you under launchd, using the Xcode, XcodeGen and simulator already on this Mac. The login keychain must be unlocked, so stay logged in.
2. **API key**: create one as described below.
3. **Secrets**: add them under GitHub > Settings > Secrets and variables > Actions. The three API key secrets are required; the two certificate secrets are optional.

| Secret | Required | What it holds |
|---|---|---|
| `ASC_KEY_ID` | yes | The Key ID of the App Store Connect API key |
| `ASC_ISSUER_ID` | yes | The Issuer ID shown above the list of keys |
| `ASC_KEY_P8_BASE64` | yes | The downloaded `AuthKey_<KEYID>.p8`, base64-encoded |
| `DIST_CERT_P12_BASE64` | no | The "Apple Distribution" certificate and its private key, as a base64-encoded .p12 |
| `DIST_CERT_PASSWORD` | no | The password you set when exporting that .p12 |

Without the .p12 secrets, the job signs with the "Apple Distribution: … (your team)" identity in your login keychain. With them, it imports the .p12 into a temporary keychain and adds that keychain to the search list. Afterwards it deletes that temporary keychain and restores the search list exactly as it was. It never modifies the login keychain.

The job does its work inside the runner's workspace: derived data and archives go to `.ci/` there. The app unit tests run on the iPhone 17e simulator, wrapped in `.worktrees/_bench/sim-lock.sh`, and are skipped when that script is missing. `swift test` in HerdzCore always runs.

### Distribution certificate (.p12, optional)

1. Open Keychain Access > login > My Certificates.
2. Expand **Apple Distribution: … (your team)** so that its private key shows.
3. Select both the certificate and the key, then choose File > Export Items… and save as `herdz-dist.p12` with a strong password.
4. Store it as a secret:
   ```sh
   base64 -i herdz-dist.p12 | pbcopy   # paste into DIST_CERT_P12_BASE64
   rm herdz-dist.p12
   ```

### App Store Connect API key

1. In App Store Connect, go to Users and Access > Integrations > App Store Connect API > Team Keys and generate a key.
2. Give it the **App Manager** role. If automatic signing then fails to create or download a profile, re-create the key with **Admin**, which can always manage certificates and profiles.
3. Download `AuthKey_<KEYID>.p8`. Apple lets you download it only once.
4. Copy the Key ID into `ASC_KEY_ID` and the Issuer ID into `ASC_ISSUER_ID`.
5. Store the key itself:
   ```sh
   base64 -i AuthKey_<KEYID>.p8 | pbcopy   # paste into ASC_KEY_P8_BASE64
   ```
   Then keep the .p8 in a password manager and delete the loose copy.

## Running the workflow

- Manual: go to Actions > Release > Run workflow. You can enter a TestFlight group name; once Apple finishes processing the build (polled for up to an hour), `scripts/testflight-group.swift` adds it to that group. The group must already exist in App Store Connect. An external group also needs the build to pass Beta App Review.
- Tag: `git tag v1.0 && git push origin v1.0` uploads the build without assigning a group.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `NO` in Info.plist, so App Store Connect does not ask about encryption on every build. The app's only encryption is SSH, using standard published algorithms (mass-market encryption). Before releasing on the App Store in **France**, Apple requires a French encryption declaration (ANSSI), or you can leave France out of the territories.

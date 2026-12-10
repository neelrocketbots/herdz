# Releasing Herdz to TestFlight

Builds ship from your Mac with `scripts/release.sh`, using the Apple ID signed in to Xcode:

- `scripts/release.sh` archives and exports a signed App Store `.ipa` under `.worktrees/_bench/release/<build>/export/`, without uploading it.
- `scripts/release.sh --upload` archives and uploads the build.

The build number defaults to a UTC timestamp such as `202612091530`, so it always increases within one version (`MARKETING_VERSION` in `App/project.yml`). Pass `--build-number N` to choose one.

## One-time setup in Xcode

In Xcode, open Settings > Accounts and add your Apple ID, then put your team ID in `App/Config/Local.xcconfig` (`DEVELOPMENT_TEAM = ABCDE12345`; the file is gitignored). `-allowProvisioningUpdates` then creates the App Store profile for `io.herdz.app` the first time you export.

## Uploading with an API key instead

`scripts/release.sh --upload --api-key-path AuthKey_<KEYID>.p8 --api-key-id <KEYID> --api-issuer <ISSUER>` uploads with an App Store Connect API key rather than the Xcode account. To create one:

1. In App Store Connect, go to Users and Access > Integrations > App Store Connect API > Team Keys and generate a key.
2. Give it the **App Manager** role. If automatic signing then fails to create or download a profile, re-create the key with **Admin**, which can always manage certificates and profiles.
3. Download `AuthKey_<KEYID>.p8`. Apple lets you download it only once, so keep it in a password manager.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `NO` in Info.plist, so App Store Connect does not ask about encryption on every build. The app's only encryption is SSH, using standard published algorithms (mass-market encryption). Before releasing on the App Store in **France**, Apple requires a French encryption declaration (ANSSI), or you can leave France out of the territories.

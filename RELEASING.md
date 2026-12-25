# Releasing

A tag `v*` on `main` is all a release takes. [release.yml](.github/workflows/release.yml) builds the app and publishes
`Undertone.dmg` on GitHub.

**Automatic updates are off for now**, with one switch: `AUTO_UPDATE` in release.yml. While it is `"false"` the app is signed ad-hoc and
not notarized, needs no secrets, and says nothing of updates. To turn them on, do [the signing](#once-the-signing) once, then set it to
`"true"`, and put README.md back in step (Get Undertone, Your data, the roadmap). From that release Apple notarizes the app, and
`appcast.xml` is published too: the feed installed apps read once a day to update themselves. Who has an earlier version installs that
one by hand, and gives the permissions a last time.

1. Write the version's section in `CHANGELOG.md`: it is also the release's notes, and what the update window shows.
2. `git tag v0.7.0 && git push origin main v0.7.0`

A tag with a dash (`v0.7.0-beta.1`) is a pre-release: it can be downloaded, and nobody is updated to it. Versions are compared by
build number, the count of commits, so tag only commits of `main`.

## Once: the signing

1. Join the [Apple Developer Program](https://developer.apple.com/programs/). As an individual, the certificate has your name; as
   an organization, the company's. Choose now: with another team later, macOS asks everyone for the permissions again.
2. **Certificate.** Xcode › Settings › Accounts › Manage Certificates › **+** › **Developer ID Application**. Only the Account
   Holder can. Right-click it › Export: a `.p12` with a password.
3. **Notarization key.** App Store Connect › Users and Access › Integrations › App Store Connect API › Team Keys: a key with the
   *Developer* role. The `.p8` is downloaded once only. Note the issuer ID above the list.
4. `scripts/release-secrets.sh <DeveloperID.p12> <AuthKey_XXXXXXXXXX.p8> <issuer id>` checks them and gives them to GitHub.
5. Keep the `.p12`, its password, the `.p8` and the Sparkle key in a password manager. The Sparkle key is written to a file by
   `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account undertone -x <file>`.

## The two keys

An installed app accepts an update signed with the Sparkle key it knows (`SUPublicEDKey`), or with the same Developer ID when that
key is lost. So **never change both in one release**: nobody could update, and everyone would have to download the app again.

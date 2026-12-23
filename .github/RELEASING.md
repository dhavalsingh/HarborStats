# Mac releases

Push a tag matching the marketing version in `Info.plist` (for example, `v1.4`). The release workflow runs the tests, builds both architectures, checks the app bundle and publishes the DMG and SHA-256 file. The README uses the stable asset name `HarborStats.dmg`.

## Signing

Use a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/). Store each value as a GitHub Actions repository secret. Keep the signing key out of the repository and the app.

| Secret | Value |
|---|---|
| `DEVELOPER_ID_P12_BASE64` | Base64 of the password-protected certificate and private key exported from Keychain Access |
| `P12_PASSWORD` | Password used for the export |
| `APPLE_ID` | Apple Account for notarization |
| `APPLE_TEAM_ID` | Apple Developer team ID |
| `APPLE_APP_PASSWORD` | App-specific password for notarization |

The workflow imports the identity into a temporary keychain, signs the app and disk image, submits the image to Apple and staples the ticket. Missing or invalid credentials stop the release. Only when all five secrets are absent can a maintainer opt into a non-notarized build by setting the Actions variable `ALLOW_ADHOC` to `1`. Remove that variable when enabling Developer ID.

For a local release, use a clean checkout. Set `SIGN_IDENTITY` to a local Developer ID Application identity and `NOTARY_PROFILE` to a saved notarytool profile, then run `./release.sh`. For a local packaging test, use `ALLOW_ADHOC=1 ./release.sh` with neither signing variable set. Outputs go to `.build/`.

# Schoolview for macOS

A native SwiftUI menu-bar app for viewing a school timetable, clubs, attendance, and rewards.
The app stores preferences in `~/Library/Application Support/Schoolview/settings.json`.
New installations start with an empty portal address; it is stored only in local preferences.
Portal credentials are stored as unencrypted plain text in
`~/Library/Application Support/Schoolview/credentials.json`. The file is restricted to the current
macOS account, but anyone with access to that account or its backups can read it. Credentials
previously saved by the Rust app in Keychain are neither imported nor deleted; enter them again in
Settings and remove the old Keychain items manually if desired.

## Build and run

Requires macOS 14 or later and Swift 5.9 or later.

```sh
swift run
```

To package a launchable menu-bar app bundle:

```sh
sh Scripts/build-app.sh
open dist/Schoolview.app
```

## Portal API routes

The client uses the configured HTTPS portal origin and preserves the previous app's sign-in flow:

| Method | Route | Purpose |
| --- | --- | --- |
| GET | `/login` | Read the current `stryver` value and establish session cookies |
| POST | `/api/v2/login-attempt` | Start the local email sign-in step |
| POST | `/api/auth` | Authenticate with the password and `stryver` value |
| GET | `/api/student/` | Load the signed-in student's profile |
| GET | `/api/pupil/{pupilID}/reward` | Load house-point rewards |
| GET | `/api/pupil/{pupilID}/attendance` | Load attendance marks |
| GET | `/api/student/current/dashboard` | Find the rewards widget for the profile portrait |
| GET | `/rewards/{widgetID}` | Read the inline portrait from the rewards widget HTML |
| GET | `/api/calendar-entry/timetable` | Load timetable entries for the selected week |
| GET | `/api/cocurricular-event` | Load clubs and co-curricular events for the selected week |

Optional profile enrichment routes may be unavailable without preventing timetable loading.
The portal URL is normalized to its HTTPS origin; credentials are sent only to that configured origin.
When attendance records include dates, AM and PM marks on the same date are grouped as one full
school day. A day with any absence mark counts as a full absent day. If the portal omits dates,
Schoolview reports individual marks rather than guessing which records belong to the same day.

## Updates

Sparkle 2.11 reads `appcast.xml` from the latest published GitHub Release. Publishing a release
is automated by `.github/workflows/sparkle-release.yml`: pushing a `v*` version tag builds the app,
signs the update archive and appcast, and creates a GitHub Release containing both.

Before the first release, configure these repository Actions values:

- Variable `SPARKLE_PUBLIC_KEY`: the base64 EdDSA public key from Sparkle's `generate_keys` tool.
- Secret `SPARKLE_PRIVATE_KEY`: the corresponding private key export. Keep it out of the repository
  and never paste it into source files or logs.

After `swift package resolve`, run
`.build/artifacts/sparkle/Sparkle/bin/generate_keys` once. Copy its printed public key to the
`SPARKLE_PUBLIC_KEY` Actions variable, then export the private half with
`.build/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle-private-key.txt` and copy that file's
contents into the `SPARKLE_PRIVATE_KEY` Actions secret. Sparkle's developer signing tool uses the
developer's macOS Keychain to protect this update-signing key; the app itself does not use Keychain
for school credentials. The exported private-key file is ignored by Git.

The workflow requires both values and will stop with a clear error if either is missing. To publish,
push a numeric tag such as `v1.0.1` (`git tag v1.0.1 && git push origin v1.0.1`). The action creates
the release and the generated feed will be available at
`https://github.com/Will10145/Menuschool/releases/latest/download/appcast.xml`. Release bundles
embed the public key and require signed feeds and verified archives.

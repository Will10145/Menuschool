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

Sparkle 2.11 checks the public GitHub raw appcast at
`https://raw.githubusercontent.com/Will10145/Menuschool/main/appcast.xml`. The checked-in appcast
is intentionally empty until a signed, versioned app release is published. Before distributing an
update, increment `CFBundleVersion`, sign the app and update archive, add the Sparkle EdDSA public
key to `Resources/Info.plist`, and publish the generated appcast and archive. Keep the corresponding
private signing key out of this public repository.

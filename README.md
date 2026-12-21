# Aviation Live: final report

A private SwiftUI iPhone app. It tracks aircraft near you with the AirLabs API (free plan) and shows the tracked flight as a Live Activity on the Lock Screen and in the Dynamic Island. It needs no paid service: AirLabs free plan, free Apple Personal Team, Wikimedia Commons photos.

The phase-by-phase decisions and verification are in `AUDIT.md`. Installing on the iPhone and the manual test checklist are in `INSTALL.md`.

## What was implemented
- **Nearby:** a map and list of aircraft within your radius and altitude filters, distance from you, last-signal age, a refresh countdown and the quota state.
- **Automatic tracking:** follows the nearest aircraft that passes your filters. It has hysteresis, so it does not jump between similar aircraft, and it ends a flight after 2 misses plus a landed check.
- **Manual tracking:** pick any aircraft from Nearby, Explore or Search and track it until you stop.
- **Explore** (map of a region) and **Search** (flight number, registration, airline, airport).
- **Live Activity and Dynamic Island:**
  - Content: model and operator, registration, altitude, speed, route, and remaining time from AirLabs' estimated or scheduled arrival. Remaining time is never computed from speed and distance.
  - Missing data is shown as "unavailable", never invented.
  - States: signal lost, demo, stale. The activity ends 30 min after landing.
- **Aircraft photos:** from Wikimedia Commons, only with a reusable licence (PD, CC0, CC BY, CC BY-SA), always with author and licence.
  - Order: the exact registration first, then the same type, labelled **"Similar aircraft"**, then an illustration.
  - Photos are cached on the device.
- **Quota manager:** every call is counted before it is sent, including failures. There are daily and monthly caps with an automatic/manual split, and a configurable reset day.
- **Demo data mode:** clearly badged; costs nothing.
- **Settings:** filters, units, automatic tracking, AirLabs key and usage, location, Live Activity, photos.
- **Accessibility:** Dynamic Type up to accessibility sizes, VoiceOver labels, dark mode.

## Architecture
```
App/            SwiftUI app: AppModel (@Observable, @MainActor), services, views
  Services/     LocationService, KeychainStore, LiveActivityController, AircraftPhotoService (actor)
Shared/         Live Activity views and photo storage, compiled into app and widget
Widgets/        Widget extension: ActivityConfiguration with the Dynamic Island regions
Packages/AviationCore/   Local Swift package, UI-free and unit tested (90 tests)
  AirLabsClient, AirLabsError, Quota (QuotaManager actor), TrackingEngine, Filtering, Geo,
  Units, FlightActivityState, AircraftPhotos (Commons provider, licence policy, caches),
  AircraftTypes, MockAircraft
Config/         Signing.xcconfig (+ gitignored Signing.xcconfig.local)
project.yml     XcodeGen spec, the source of truth for AviationLive.xcodeproj
```
Data flow: location → quota gate → AirLabs client → cache → tracking engine → Live Activity controller. Photos run separately: Commons → licence and matching rules → downscaled JPEG in the shared App Group cache → read by the widget.

## Screenshots (`Screenshots/final/`, demo data)
| File | Shows |
|---|---|
| 01, 09 | Nearby (light, dark) |
| 02, 10, 13 | Aircraft detail (13: demo aircraft with a type photo) |
| 03, 04 | Explore, Search |
| 05–07 | Settings, API usage, Photos |
| 08, 11 | Live Activity Lock Screen; Dynamic Island compact, minimal and expanded (real CC BY photo of OH-LWA) |
| 12 | Live Activity with a "SIMILAR AIRCRAFT" type photo |
| 14, 15 | Smaller screen (iPhone 17e) |

These are simulator renders of the real views. They are not photos of the iPhone 15 Pro Lock Screen.

## AirLabs endpoints used
- `GET https://airlabs.co/api/v9/flights`: aircraft in a bounding box (Nearby, Explore, Search), with `_fields` limited to what the app uses. A radius that crosses the antimeridian needs 2 boxes, so 2 calls.
- `GET https://airlabs.co/api/v9/flight`: details for one flight (model, operator, arrival times, status), used for the tracked aircraft and when opening a detail. It is cached, so it is fetched about once per flight.

## API usage and quota management
- The plan has 1,000 calls/month. App defaults: **950/month** (50 kept in reserve) and **30/day**, of which 20 are automatic and 10 are reserved for manual refreshes, searches and details.
- Automatic polling runs only while the app is in the foreground and tracking, every 5 min by default. It is skipped when you have not moved and the data is fresh. At the defaults, 20 automatic calls cover about 1 h 40 min of tracking a day.
- Each call is recorded *before* it is sent, including failures, and broken down per endpoint, per day and per month. When a limit is hit, requests stop and the reason is shown.
- The Live Activity updates locally, with no push server and no extra calls. Photo lookups never use AirLabs calls.
- To check usage: Settings → API usage. It shows used/1,000, remaining, today, per endpoint and failed calls. If you used the key elsewhere, enter those calls with "Correct for calls used elsewhere…".

## Known limitations
- **Live Activity updates only while the app runs.** There is no push server, which would be paid infrastructure. With the app in the background, the activity keeps its last data and shows a stale/"Signal lost" state, while the countdown keeps running from the AirLabs arrival time.
- **Free Personal Team:**
  - The app expires after **7 days** and must be re-installed from Xcode.
  - Each Apple ID is limited to 3 apps per device and 10 App IDs per week.
- **AirLabs data:** position updates are about 1 min old or more. Some aircraft lack a registration, route or arrival time; the app then shows "unavailable".
- **Type names** come from AirLabs details or a local table of about 60 common types. Other codes are shown raw and get no type photo.
- **Photos:** coverage on Commons varies. A type photo is labelled as a similar aircraft and is not the actual airframe.
- **The reset day must match your AirLabs dashboard.** AirLabs does not report it.

## What could not be verified
- Installation and signing on the iPhone 15 Pro with the Personal Team, and the App Group under free signing.
- The real Lock Screen and Dynamic Island on the device, VoiceOver by ear, and battery use over a long session.
- Real AirLabs data in Phases 4–9 (not run to save your calls; the client was verified with your key in Phase 3). Step-by-step checks with their call costs are in `INSTALL.md`.

## Configure the API key
1. Get the key from the AirLabs dashboard.
2. On the iPhone: Settings tab → **AirLabs** → paste the key → Save. It is stored only in this iPhone's Keychain and is never in the source code or git.
3. Turn off **Use demo data** in the same section. Demo data is on by default and costs nothing.
4. Set **Allowance resets on day** to match your AirLabs billing day.

## Build and install on the iPhone
Full steps are in `INSTALL.md`. In short:
1. Copy `Config/Signing.xcconfig.local.example` to `Config/Signing.xcconfig.local` and put your Team ID in it. Optionally change `BUNDLE_ID_PREFIX` there too.
2. If you changed `project.yml`, run `xcodegen generate`.
3. Open `AviationLive.xcodeproj`. Connect the iPhone and enable Developer Mode. Select the AviationLive scheme and your iPhone, then Run.
4. On the iPhone, trust the developer: Settings → General → VPN & Device Management.
5. Allow location "While Using", then enter the key as described above.

## Tracking preferences
In the Settings tab:
- **Filters:** radius and minimum/maximum altitude.
- **Units:** altitude, speed, distance.
- **Automatic tracking:** on/off, refresh interval, daily automatic budget.
- **Live Activity:** on/off.
- **Photos:** on/off, clear the cache.

## Switching between automatic and manual tracking
- **Automatic:** Settings → **Automatic tracking** on. The nearest aircraft that passes your filters is tracked; the card on Nearby shows **AUTO**.
- **Manual:** open any aircraft (tap it on the map or list, or find it in Explore or Search), then **Track this flight**. This overrides automatic tracking.
- **Back to automatic:** **Return to automatic** on the tracking card. With automatic tracking off, the button reads **Stop tracking**.

## Troubleshooting
| Symptom | Fix |
|---|---|
| "Invalid API key" / "Expired key" | Re-enter the key in Settings → AirLabs; check it on the AirLabs dashboard. |
| "Daily/monthly limit reached" | Wait for the reset shown in Settings → API usage, or raise the limit there (it stays capped by the plan). |
| "Minute/hour limit" from AirLabs | AirLabs throttled the key. The app pauses and retries later on its own. |
| No aircraft | Widen the radius or altitude range; check location permission and the network. |
| Location denied | iPhone Settings → Aviation Live → Location → While Using. |
| Live Activity missing | Settings → Live Activity on, and iPhone Settings → Aviation Live → Live Activities on. A swiped-away activity returns only for a new aircraft or when the toggle is turned off and on. |
| "Signal lost" | AirLabs has no recent position (out of coverage or landed). Tracking ends after 2 misses plus a landed check. |
| No photo or "Wikimedia is busy" | Free lookups retry on their own; "Try again" in the detail view forces one. Settings → Photos → Clear Photo Cache resets cached "not found" results. |
| App will not open after a week | The free signing expired. Re-run from Xcode. |
| Signing errors | See the table in `INSTALL.md`. |

## Updating the app
1. Make the changes on the `develop` branch (`git switch develop`).
2. Edit `project.yml` for targets and settings, then run `xcodegen generate`.
3. Run the tests: `cd Packages/AviationCore && swift test`.
4. Run from Xcode onto the iPhone. The scheme's Run action uses the **Release** configuration (optimised, no debug-only screenshot options). For debugging, change it under Product → Scheme → Edit Scheme → Run → Build Configuration, or `run: config:` in `project.yml`. Data, the key and settings are kept across re-installs; deleting the app removes them.
5. Bump `MARKETING_VERSION` in `project.yml` if you want the version in Settings → About to change.

## Back up and restore
- **The repo is local git only** (branches `main` and `develop`, no remote, kept private on purpose).
- Back up the whole folder, or a single-file bundle:
  `git bundle create ~/Backups/AviationLive-$(date +%Y%m%d).bundle --all`.
- Restore: `git clone ~/Backups/AviationLive-YYYYMMDD.bundle AviationLive`. Then recreate `Config/Signing.xcconfig.local` (gitignored) and run `xcodegen generate`.
- A pre-project snapshot from Phase 0 is in `~/Backups/AviationLive/phase0-20261220-211331/`.
- The API key is not in the repo. Keep it in your password manager and re-enter it after a fresh install.
- Keep backups off public services; any private storage, such as an external drive or an encrypted disk image, is fine.

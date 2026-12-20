# AviationLive — Audit Log

Private personal app. Not for publication. This file is in the repo root, outside every Xcode target, and is never added to the app bundle.

---

## Phase 0 — Inspect and protect (2026-12-20)

### Environment
| Item | Finding |
|---|---|
| Mac | MacBook Air, Apple M4, 16 GB RAM, 154 GB free |
| macOS | 27.3 (26C5035r) |
| Xcode | 27.3 (27C47) at `/Applications/Xcode.app`. First-launch components installed during the inspection. |
| Active developer dir | **`/Library/Developer/CommandLineTools`**, not Xcode. Commands are run with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Running `sudo xcode-select -s /Applications/Xcode.app` would fix this permanently (needs your password). |
| Swift | 6.4.4 (Xcode toolchain) |
| iOS SDK | iOS 27.3 (device and simulator) |
| Simulator runtimes | iOS 18.6, iOS 26.3, iOS 26.4. No iOS 27 simulator runtime is installed. |
| Simulators | iPhone 16 family (18.6), iPhone 17 / 17 Pro / Pro Max / Air / 17e (26.x), iPads |
| Physical iPhone | "Negrovske More", **iPhone 15 Pro** (has Dynamic Island), paired with this Mac, currently *unavailable* (not connected or not on the network). Its iOS version is unknown. |
| Signing | 0 code-signing identities in the keychain. Xcode has a **Personal Team (free Apple ID)** registered. No provisioning profiles yet. |
| Tools present | git 2.54, Homebrew, python3, node, gh |
| Tools absent | XcodeGen, Tuist, SwiftLint, SwiftFormat, cloudflared, wrangler |

### Existing files
- `~/Desktop/Projekty/Swift/AviationLive` **did not exist** before this phase. It was created empty.
- `~/Desktop/Projekty/Swift/planesmth` (the session's working folder) is empty.
- Other folders under `Swift/` (`iOS/MeveView`, which has its own Git repo, and `watchOS/`) were only listed, never modified.

### Protection
- Backup before changes: `~/Backups/AviationLive/phase0-20261220-211331/` (`MANIFEST.txt` and a tarball of `planesmth/`). There was no project content to back up yet.
- Git: local repo initialised in `AviationLive` (branch `main`). No remote exists, and none will be added. Development will happen on a local `develop` branch.
- `.gitignore` excludes build output, user data and secret-file patterns.

### Platform requirements and limitations (researched)
**Live Activities and Dynamic Island**
- Requires a Widget Extension target, `NSSupportsLiveActivities = YES` in the app's Info.plist, and iOS 16.1 or later (16.2 or later for the current `ActivityContent` API).
- Static and dynamic data together are capped at **4 KB**, so a photo cannot travel inside the activity state.
- An activity lasts up to **8 h** active, then up to 4 h more on the Lock Screen (12 h maximum).
- The widget extension **cannot do networking** for a Live Activity. The photo must already be on disk in a container the extension can read (**App Group**) or bundled with the app.
- The iPhone 15 Pro supports Dynamic Island. Devices without it fall back to the Lock Screen and banner presentation automatically.
- Remaining time can be rendered with `Text(timerInterval:)` or `.timer` styles. **The system ticks these down with no app updates**, so "1h 42m remaining" stays correct between data updates when based on a real `arr_estimated_utc`.

**ActivityKit push updates**
- Remote updates need APNs, which needs the **Push Notifications capability**. Free Personal Teams **do not support Push Notifications**. This requires the paid Apple Developer Program ($99/yr), **which I will not use without your approval**. It also needs a server to poll AirLabs and send pushes.
- Push budget per hour is undocumented. `NSSupportsLiveActivitiesFrequentUpdates` raises it.

**Background execution**
- iOS gives no continuous background execution. Options:
  - `BGAppRefreshTask`: opportunistic, system-scheduled, often hours apart, so unreliable for tracking.
  - Background location (`UIBackgroundModes: location`): keeps the app alive while you move. It drains battery, needs "Always" permission, and is not useful when you are stationary watching planes. Significant-change wakes happen only after roughly 500 m of movement.
  - Updating the Live Activity locally from the app works whenever the app runs (foreground or a background wake).
- **Realistic free design:** fresh data while the app is open. Once backgrounded, the activity keeps the last known values with a "updated hh:mm" stamp, and the system-rendered countdown keeps ticking. Optional background location is off by default.

**Location permissions**
- `NSLocationWhenInUseUsageDescription` is required. `NSLocationAlwaysAndWhenInUseUsageDescription` is only needed if background location is enabled. Denied and reduced-accuracy states must be handled.

**Free Personal Team consequences**
- Apps signed this way **expire after 7 days** and must be rebuilt and reinstalled from Xcode. This is commonly reported; I have not verified it against Apple documentation.
- Push Notifications, iCloud and some other capabilities are not available. App Groups availability for personal teams must be **verified on first build**, because the photo in the Live Activity depends on it. Fallback: bundled type silhouettes only.
- The device must be in Developer Mode, and the Apple ID must be signed into Xcode (it is).

**Deployment target**
- Proposed: **iOS 18.0**. This provides SwiftUI `Map` with `MapContentBuilder` (iOS 17), modern ActivityKit and the Observation framework, and runs on the 18.6 and 26.x simulators. Your iPhone's iOS version must be at least 18.0. Please confirm it.

### AirLabs v9 (from the official docs, read 2026-12-20)
- Key goes in the `api_key` query parameter. HTTPS only.
- `/flights`: `bbox=SWlat,SWlng,NElat,NElng`, `_fields=...`, filters `hex`, `reg_number`, `flight_icao`, `flight_iata`, `flight_number`, `dep_*`, `arr_*`. No `_limit` is documented for this endpoint.
- **Units are not aviation units:** `alt` is **metres**, `speed` is **km/h** (written "km" in the docs), `v_speed` is km/h, and `updated` is a UNIX timestamp of the last signal. Conversion to ft, kt and NM will be explicit and unit-tested.
- `/flight`: a single closest flight. Gives `model`, `manufacturer`, `dep/arr_time_utc`, `dep/arr_estimated_utc` (+ `_ts`), `duration` (minutes), `status` (`scheduled` / `en-route` / `landed`), `reg_number`. **It has no airline name field** (only codes), so the airline name needs a local lookup table or another source. It will never be guessed.
- Errors: `{"error":{"message","code"}}`. Codes: `unknown_api_key`, `expired_api_key`, `unknown_method`, `wrong_params`, `not_found`, `minute_limit_exceeded`, `hour_limit_exceeded`, `month_limit_exceeded`, `internal_error`. HTTP status codes are not documented.
- The docs mark many fields as Free plan only. Which fields your key actually returns must be checked with real responses.
- No documented response field gives remaining quota or a reset date, so the **reset date will be configurable**.

### Initial architecture proposal
- **Project:** Xcode project with targets `AviationLive` (app), `AviationLiveWidgets` (Live Activity widget extension), and `AviationLiveTests`. A local Swift package `AviationCore` holds models, unit conversion, geo maths, AirLabs client, quota manager and tracking engine, all testable without a simulator.
- **UI:** SwiftUI, `TabView` with Nearby, Explore, Search and Settings, using MapKit `Map` with custom annotations. Uses `@Observable` state and no third-party dependencies.
- **Data flow:** `LocationService`, then `AirLabsClient` (behind the `QuotaManager` gate), then `FlightCache`, then `TrackingEngine` (auto or manual, with hysteresis), then `LiveActivityController`.
- **Quota:** a persistent ledger. Each request is recorded *before* it is sent (failures count too) and kept per endpoint, per day and per month. The reset date is configurable. Defaults: 30 calls/day and 950/month hard cap (50 kept as margin). The daily budget is split between automatic tracking and manual use. Polling happens only in the foreground while tracking, by default every 5 min. Results are cached, so there are no requests on redraw.
- **Secrets:** API key stored in the **iOS Keychain**, entered once in Settings. It is never in source, logs or Git. A backend would only keep the key off the phone. For a single-user private app on your own device, the Keychain is adequate and free. A backend becomes worthwhile only together with APNs (paid). The full trade-off is in Phase 2.
- **Photos:** a `PhotoProvider` protocol with these candidates (Phase 6, terms to be checked first):
  - Planespotters public photo API (lookup by registration or hex; attribution required; terms need checking)
  - Wikimedia Commons (free licences, best for type photos)
  - Bundled silhouette fallback

  Photos are cached in the App Group container.

### Development plan
Phases 1 through 9 as specified, each ending with a pause, an AUDIT.md update and your approval. Mock data first, the real API only after you supply the key.

### Open decisions for you
1. **Project location:** use `~/Desktop/Projekty/Swift/AviationLive` (created) rather than the empty session folder `planesmth`?
2. **Project generation:** install **XcodeGen** (free, via Homebrew) so the Xcode project is generated from a readable `project.yml`? The alternative is to create the project in Xcode yourself.
3. **iOS version** on your iPhone 15 Pro (for the deployment target)?
4. **Paid Apple Developer Program:** not now. This means no APNs, no remote Live Activity updates, and a 7-day reinstall cycle. Confirm this is acceptable.
5. Optionally run `sudo xcode-select -s /Applications/Xcode.app` yourself (otherwise I keep using `DEVELOPER_DIR`).
6. Your AirLabs monthly reset day, if known.

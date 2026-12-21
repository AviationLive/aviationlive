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

---

## Phase 1 — Architecture and interface (2026-12-20)

### Decisions applied
- Project location `~/Desktop/Projekty/Swift/AviationLive`. XcodeGen 2.49.1 installed via Homebrew (approved). `project.yml` is the source of truth. Run `xcodegen generate` after adding or removing files.
- Deployment target **iOS 18.0**. This is an assumption: the iPhone's iOS version is still unconfirmed. Swift 6 language mode with strict concurrency.
- Bundle ID `app.aviationlive.private.AviationLive` (change in `project.yml` if it collides). `DEVELOPMENT_TEAM` is left empty, so select the Personal Team in Xcode when building for the device.
- No third-party dependencies.

### Structure
```
project.yml                     XcodeGen spec (app target + local package + test scheme)
Packages/AviationCore/          Pure Swift, no UI, testable on macOS
  Geo.swift                     Coordinate, Haversine, bearing, destination, BoundingBox (antimeridian split, polar caps)
  Units.swift                   ft/m, kt/km·h/mph, NM/km/mi conversions + AviationFormatter
  Aircraft.swift                Aircraft model (all descriptive fields optional, blanks → nil), FlightStatus
  Filtering.swift               AircraftRanking (distance sort + eligibility with reasons), DataFreshness
  AppSettings.swift             Persisted preferences, canonical units, sanitising, tolerant decoding
  MockAircraft.swift            Deterministic demo traffic incl. edge cases (missing fields, no altitude, stale, ground, too high, too far)
App/
  AviationLiveApp.swift, Views/RootView.swift   TabView: Nearby · Explore · Search · Settings
  Model/AppModel.swift          @Observable app state, refresh orchestration, settings persistence
  Services/LocationService.swift When-in-use Core Location; stops in background
  Services/AircraftDataSource.swift Protocol + DemoAircraftDataSource (AirLabs implementation in Phase 2)
  Views/…                       Nearby, Explore, Search, Settings, shared marker/row/detail views
Screenshots/phase1/             Simulator screenshots
```

### Behaviour implemented
- **Nearby (default):**
  - Map framed to the search circle, user dot, aircraft rotated to heading, out-of-filter aircraft dimmed.
  - List sorted by real great-circle distance, split into "Within filters" and "Outside filters" with the reason for each.
  - Refresh time with a stale indicator, pull to refresh, and location permission states (not asked, denied, locating).
- **Explore:**
  - Full-screen muted map or satellite. Heading-rotated icons.
  - Trails for the selected aircraft or all aircraft.
  - Selection opens a bottom info panel with Details and Track.
  - Map controls: compass, scale, pitch, user location.
  - Refresh fetches the *visible* area only, refuses areas wider than 6° of latitude ("zoom in"), and auto-loads once per launch.
- **Search:**
  - Matches loaded aircraft by flight IATA, ICAO, number, registration (hyphen- and space-insensitive), hex or type.
  - Detects the query kind heuristically.
  - The online AirLabs search row is visible but disabled until Phase 2.
- **Settings:** min and max altitude, radius, units (defaults ft, kt, NM), automatic tracking and interval, daily, automatic and monthly limits, reset day, location status and actions, and Live Activity toggles. Values are stored in metres and converted for display.
- **Detail view:** every field, with "Unavailable" for missing values, a prominent **Track this flight** button and a last-signal freshness label.
- **Demo data** is always labelled with a yellow "Demo data" badge.
- **No requests on redraw.** Nearby fetches only on the first fix, on a move of about 1 km or a radius change (`.task(id:)`), or on manual refresh. Explore fetches once, then only on demand.

### Verification
- **Unit tests (`swift test` in `Packages/AviationCore`): 20/20 pass.** They cover:
  - unit conversions and round trips
  - formatting
  - Haversine against the known HEL–JFK distance
  - destination and bearing inverse
  - bounding boxes (regular, antimeridian split, polar, region split)
  - ranking order and every ineligibility reason, with inclusive boundaries
  - freshness
  - blank-field handling
  - settings sanitising and tolerant decoding
  - mock determinism and coverage
- **Simulator build:** iPhone 17 Pro, iOS 26.4, Debug. BUILD SUCCEEDED with no Swift warnings.
- **Screenshots taken and inspected** (simulated location near Helsinki): `nearby.png`, `nearby-dark.png`, `explore.png`, `search.png`, `settings.png`.
  - Fixed after the first inspection: Nearby was zoomed to street level, and Explore loaded a fallback region before the location fix.

### Not yet verified
- Tap interactions (map selection, opening the sheet, Track button, settings controls) were not exercised. Screenshots were taken via launch arguments, not taps.
- The permission prompt flow was not tested: permission was pre-granted with `simctl`. Denied and not-determined states are implemented but have not been seen.
- Not run on the physical iPhone (not connected). Small screens were not checked.
- Accessibility (VoiceOver, Dynamic Type) was not audited. That belongs to Phase 7.

### Known issues and limits
- Demo aircraft loop every 5 minutes, so they jump back periodically. This affects demo data only.
- Trails for real data will have to be built from positions observed across refreshes. AirLabs `/flights` returns no history.
- Number formatting follows the device locale (for example "25,0 NM" with a decimal comma).
- A circle crossing the antimeridian produces 2 boxes, which will cost **2 API calls**. This is rare, and the quota manager will count both.

---

## Phase 2 — AirLabs API integration (2026-12-20)

### Confirmed by the user
- iPhone runs **iOS 27**. The deployment target stays **iOS 18.0**, which runs on 27 and keeps the installed iOS 26 simulators usable.
- **No paid Apple Developer Program.** Free Personal Team only: no APNs and a roughly 7-day reinstall cycle.
- AirLabs allowance resets **monthly**. The exact day is unknown, so it is a setting (default day 1), to be matched to the AirLabs dashboard.

### Credential storage: decision and trade-offs
| Option | Protection | Cost and complexity | Verdict |
|---|---|---|---|
| Hardcoded or bundled in the app | None: readable from the .ipa, ends up in Git | — | Rejected |
| **iOS Keychain** (chosen) | Encrypted by iOS. `AfterFirstUnlockThisDeviceOnly`: never synced to iCloud and not restorable to another device. Entered once in Settings and never displayed again | Free, no infrastructure | **Chosen** |
| Small backend proxy holding the key | Key never on the phone. The proxy could also cache responses for several devices | Needs hosting, plus its own authentication so it is not an open proxy. Its main benefit (APNs pushes) needs the paid program anyway | Not worth it now. Revisit only together with paid APNs |

Residual risks of the Keychain approach, and the mitigations applied:
- **The key travels in the URL query, as AirLabs documents.** HTTPS encrypts it in transit. Mitigations:
  - an ephemeral `URLSession` with `urlCache = nil`, so URLs are never written to disk;
  - transport errors are rebuilt without `NSURLErrorFailingURL…` (tested);
  - AirLabs error messages are scrubbed of the key (tested);
  - no `print`, `NSLog` or `Logger` anywhere in the code (scanned).
- **A jailbroken device or a debugger attached to the app could read the key.** This is acceptable for a private single-user app on your own phone.
- AirLabs also documents a form-POST style of passing the key, which would keep it out of URLs. This is not used yet because POST support on `/flights` is unverified. To be evaluated with a real key.

### What was implemented
**Core (`AviationCore`, unit-tested):**
- `AirLabsModels.swift`:
  - Tolerant DTOs for `/flights` and `/flight`: numbers accepted as strings, blanks become nil, malformed rows are skipped instead of failing the whole list.
  - Accepts both the `{"response": …}` envelope and a bare payload.
  - Rows without a valid position are dropped.
  - **Units are kept canonical** (alt m, speed km/h) and converted only at display time.
  - `FlightDetail` holds the full model, manufacturer, scheduled, estimated and actual times. Times come from `*_ts`, falling back to `*_utc`; the local-time fields are never used.
  - `arrivalForCountdown` uses the *estimated* arrival, then the scheduled arrival (flagged as scheduled), and otherwise reports nothing. **It never computes an ETA from speed and distance.**
- `AirLabsError.swift`: every documented code is mapped (`unknown_api_key`, `expired_api_key`, `minute_limit_exceeded`, `hour_limit_exceeded`, `month_limit_exceeded`, `wrong_params`, `unknown_method`, `internal_error`), plus unknown codes, HTTP status, network, invalid JSON, quota and missing key. `not_found` means an empty result, not an error.
- `Quota.swift`:
  - `QuotaManager` actor with a persistent ledger (JSON in Application Support, file-protected).
  - **Each call is counted *before* it is sent.** Failures stay counted and are also tallied separately.
  - Usage is tracked per day, per period (configurable reset day), per endpoint, and split into automatic and manual.
  - Limits: daily, automatic share and monthly, with the monthly limit **clamped to 1,000**.
  - AirLabs rate-limit errors pause requests: minute 65 s, hour 1 h, month until the reset date.
  - Calls used outside the app can be entered so the count matches the AirLabs dashboard.
  - `RefreshPolicy` decides whether an automatic refresh is worthwhile (interval elapsed, or moved more than radius/3).
- `AirLabsClient.swift` (actor):
  - HTTPS only. `/flights` sends `bbox` plus a minimal `_fields` list; queries by hex, registration, flight IATA, ICAO or number; `/flight` by IATA or ICAO.
  - Cached for 60 s (area), 2 min (query) and 10 min (detail).
  - **Identical concurrent requests are merged.** A batch of antimeridian boxes is quota-checked as a whole before anything is sent.
  - After a key rejection, no further requests are sent until a new key is saved.
- `Trails.swift`: builds trails from positions observed across refreshes (de-jittered, capped, expiring).

**App:**
- `KeychainStore`: save, read and delete; shape check before saving.
- `AirLabsAircraftDataSource`: wraps the client.
- `AppModel`:
  - Switches between demo and real data (real data needs a key *and* demo turned off).
  - **Automatic Nearby loads are skipped while the last result is fresh** (refresh interval default 5 min, or movement past radius/3). The refresh button and pull-to-refresh are manual.
  - Explore on real data **makes no automatic call**: it waits for ↻ and shows a "1 AirLabs call" hint.
  - Online search is one manual call. Flight details are one manual call, cached, and discarded if AirLabs returns a different airframe (hex mismatch).
- UI:
  - Settings → AirLabs: key entry (secure field, never displayed after saving), remove with confirmation, demo toggle.
  - Settings → API usage: used/1,000 with a percentage bar, remaining, today, automatic today, per endpoint, failed calls, pause reason, reset date, correction for calls used elsewhere, and the limits.
  - Nearby shows a "N left today" chip on real data.
  - Search has an AirLabs section with the parameter chosen automatically.
  - Detail view has a schedule section with a "Load flight details · 1 call" button, a live countdown (`Text(timerInterval:)`) and gates.

### Default budget
- 30 calls/day total, of which 20 are automatic and 10 are reserved for manual use. Monthly cap 950 (50 kept as margin under the 1,000 plan).
- At the default 5-minute interval, 20 automatic calls cover about 1 h 40 min of active tracking a day. Phase 3 will make the tracking interval and budget explicit.

### Verification
- **`swift test`: 48 / 48 pass** (20 from Phase 1 plus 28 new), all against sample responses and a fake transport. They cover:
  - decoding, including units, strings-as-numbers, bad rows, envelope and bare payload, invalid JSON, `not_found`, missing arrival times, and the scheduled-only countdown
  - request shape (HTTPS host and path, bbox order SW lat, SW lng, NE lat, NE lng, `_fields`, the query parameters)
  - caching, merging of concurrent identical requests, no request without a key, antimeridian batch refusal
  - every documented error code, with each call counted and failures counted
  - key-rejected lockout and recovery, minute pause and resume, month pause until reset, HTTP 503
  - **no key in network error text**, and key scrubbed from server messages
  - quota: daily, automatic and manual split, **monthly cap stops at exactly 1,000 calls**, external usage, period boundaries, new period resets, persistence across instances
- Simulator build succeeds; the app launches in demo mode with no faults in the log.
- Source scan: no logging calls, no `http://` URLs, no key-like literals, no App Transport Security exceptions.

### Not yet verified (needs the real key or a device)
- **The real AirLabs response format**: envelope, field presence on the user's plan, and whether `alt` and `speed` really are m and km/h. The fixtures follow the documentation only.
- Whether AirLabs counts `not_found` responses as calls. Counted conservatively.
- Keychain read/write on a device or simulator (code path not run yet).
- Tap-driven UI: saving the key, search, loading details.

---

## Phase 3 — Automatic aircraft tracking (2026-12-20)

### Design
`TrackingEngine` (core, pure value type, unit-tested) decides; `AppModel` feeds it data; `TrackingCard` shows it.

- **Selection:** the nearest aircraft that passes all filters (radius, min and max altitude, known altitude) **and** has a fresh signal (≤ 10 min old). Stale aircraft are never picked.
- **Stability:**
  - An automatic target is **kept while it still qualifies**, even if another aircraft becomes closer. No hopping on distance fluctuations.
  - Once tracked, the filters widen by a hysteresis margin (radius +10 %, at least 1 NM; altitude ±500 ft), so boundary jitter does not drop it.
  - Unknown altitude on an already-tracked aircraft is not treated as proof of ineligibility.
- **Release** (automatic mode), each with a stated reason:
  - it leaves the widened filters;
  - its status is `landed`;
  - it is missing (or its signal is older than 10 min) for more than 2 consecutive *successful* refreshes or more than 10 min;
  - you turn automatic tracking off, stop tracking, or pick a flight manually.

  After a release the next-nearest eligible aircraft is picked, and the just-released one is skipped for that round.
- **Signal loss:** a missing target is kept and flagged "Signal lost · last seen X ago". If it reappears, a "reacquired" event is shown.
- **Failed refreshes** (network, quota, API errors) are **not** fed to the engine, so an outage never looks like a vanished aircraft.
- **Manual priority:** manual mode is never changed by automatic logic or by toggling automatic tracking. "Return to automatic" ends it.
- **Polling:**
  - `runTrackingLoop()` runs only while the scene is active (started and cancelled by `RootView` through `.task(id: scenePhase == .active)`), so there is **no polling in the background**.
  - It polls only when tracking is useful (automatic mode, or a manual target exists) and a location fix exists.
  - Interval = settings (default 5 min) measured from the last fetch, so manual refreshes push the next poll back.
  - **Backoff ×2 and ×4** while automatic mode keeps finding nothing.
  - Before each poll it runs a free local quota check. If the automatic share, the daily or monthly limit, or an AirLabs pause blocks it, the loop waits and the card shows the exact reason.
- **UI (Nearby → tracking card):** AUTO, MANUAL or OFF badge; callsign, type and route; altitude, ground speed and distance; last-signal freshness or "signal lost"; the last tracking event with its time; a countdown to the next refresh or the pause reason; Stop or "Return to automatic". The tracked aircraft is orange on the maps.

### Budget at defaults
At a 5-minute interval, the 20-call automatic share covers about 1 h 40 min of foreground tracking a day, longer when backoff applies. The other 10 calls a day remain for manual use.

### Bug found and fixed during verification
- The first build froze on "Locating…". The polling loop called `refreshNearby` while Nearby's own refresh was already running. That call returned immediately without suspending, so the loop **spun on the main actor** and starved the UI.
- Fix: the loop skips the call while a refresh is running and **always sleeps at least 1 s per iteration**.
- Verified after the fix: the UI renders, automatic tracking picks the target, and app CPU is 0.2 %.
- No API calls were affected: demo data was active.

### Verification
- `swift test`: **60 / 60 pass**. The 12 new tests cover:
  - nearest eligible pick
  - no switch when another aircraft gets closer
  - hysteresis kept and released at the boundaries
  - release on ineligibility with hand-over
  - brief disappearance tolerated, reacquired, then released after 3 misses
  - stale signal counted as missing
  - stale aircraft not picked
  - landed released
  - manual priority, never replaced even when missing or when automatic is toggled
  - stop returns to automatic
  - disabling automatic releases
  - polling backoff and delay
- Simulator (demo data): automatic tracking picked DM101 (nearest eligible), the orange marker shows, and the card displays mode, data, event and the next-refresh countdown. Screenshot: `Screenshots/phase3/nearby-auto.png`.

### Not yet verified
- Real AirLabs data (waiting for the key in the simulator).
- Long-running behaviour (several refresh cycles, signal loss, release) in the live app. The logic is covered by unit tests only.
- Manual tracking of an aircraft *outside* the Nearby area: it is shown as "signal lost" after the next refresh, because Nearby data does not contain it. **Phase 4** will update manual targets with their own query (hex or flight).

---

## Phase 4 — Manual flight tracking (2026-12-20)

### User feedback
- Real key tested by the user in the simulator: "it works".
- The simulator showing Finland comes from `simctl location set 60.2055,24.6559`, which I applied in Phase 1 for screenshots. It is not app behaviour. Change it in DeviceHub's location setting or with `xcrun simctl location <device> clear`.

### Implemented
- **Manual target refresh by its own query.** In manual mode the polling loop sends one `/flights?hex=` request per interval (falling back to flight ICAO, IATA or registration), **instead of** the area request. Tracking works wherever the flight is, and an interval costs 1 call even if the area would need 2.
  - It is counted as *automatic* (timed) usage, so it stays within the automatic share.
  - A failed query is not treated as absence.
- **Engine (core):**
  - `updateManualTarget(found:)` counts misses from the targeted query only. Absence from *area* data no longer affects a manual target, because it may simply be elsewhere.
  - Area data still refreshes it at no cost when it happens to contain it.
- **Endings, explained to the user:**
  - status `landed` in the live data → "tracking ended: landed";
  - after **2 misses**, one `/flight` check (once per loss episode, only if within budget): if AirLabs reports `landed`, the flight is ended with its actual or estimated arrival time;
  - no position for **30 min** → "no position from AirLabs since hh:mm. It may have landed or left coverage."

  An ended target **stays visible** (not replaced by automatic tracking) and polling for it stops. "Return to automatic" or "Stop tracking" clears it.
- **Starting manual tracking:**
  - from Explore (info panel), from any detail sheet ("Track this flight"), and now **directly from AirLabs search results** (Track button per row);
  - on start, one `/flight` details call (manual, cached 10 min, real data only), which provides the model, schedule and estimated arrival for Phase 5.
- **Schedule lookup in Search:** when a flight-number search finds no live aircraft, "Check schedule · 1 call" shows status, route and departure and arrival times. Such flights cannot be tracked until airborne, and the UI says so.
- **Persistence:**
  - `TrackingSnapshot` (mode plus manual target) is saved to UserDefaults on every change and restored on launch. Manual targets older than **12 h** are discarded, and the app falls back to automatic or off.
  - Automatic targets are not persisted; they are re-chosen from fresh data.
- **Tracking card:** shows "Tracking ended: …"; the button reads "Return to automatic" or "Stop tracking" depending on the setting.

### Call cost of manual tracking (defaults)
- 1 call on Track (details), then 1 call per 5 min while the app is open.
- At most 1 extra call per loss episode for the landing check.

### Verification
- `swift test`: **65 / 65 pass**. New tests:
  - targeted update, miss, reacquire
  - ended after 30 min without position; ended targets ignore further data and are not replaced
  - ended on `landed` status
  - ended from flight details, then stop returns to automatic
  - snapshot round trip: restore when fresh, discard when older than 12 h, automatic targets not persisted
  - the manual-priority test was updated for the new rule (area absence does not count)
- Simulator build (`generic/platform=iOS Simulator`): BUILD SUCCEEDED, no Swift warnings.

### Not verified, and why
- **Not run in the simulator this phase.** The user's real key is saved there with demo data off, so every launch costs at least 1 real call. I did not spend the user's quota without asking.
- To check by hand:
  - Track from Search
  - card shows MANUAL
  - kill and relaunch: still MANUAL with the same flight
  - Return to automatic
- `simctl` could not reach CoreSimulatorService while DeviceHub was starting, so the on-disk call counter could not be read.
- Tracking scheduled (not yet airborne) flights is not supported. The schedule is shown instead.

## Phase 5 — Live Activity and Dynamic Island (2026-12-20)

### Implemented
- **`FlightActivityState`** (AviationCore): the activity's content, built only from known data.
  - Title prefers the AirLabs model name ("Airbus A350-900") over the ICAO type code.
  - Operator comes from a curated ICAO→name table (`AirlineDirectory`, about 55 airlines) because `/flight` has no airline name. If the airline is unknown, the text says "Operator unavailable" rather than guessing.
  - Remaining time comes **only** from AirLabs' estimated arrival, falling back to scheduled arrival, which is labelled "left (scheduled)". It is never computed from speed and distance.
  - Encoded size is under 1 KB (limit 4 KB); this is tested.
- **Widget extension `AviationLiveWidgets`** (new XcodeGen target, embedded in the app) with `ActivityConfiguration`:
  - **Lock Screen / banner** (also the presentation on iPhones without Dynamic Island). Left side: type, operator, registration; then ALT and GS; then route `HEL → JFK` and the countdown with "remaining". Right half: photo area, a clean illustration until Phase 6, with the last-position time and a DEMO tag overlaid. Photos will use fill-and-crop, so they are never stretched.
  - **Dynamic Island, compact:** heading-rotated airplane glyph and a countdown timer, or the callsign when no arrival time is known.
  - **Dynamic Island, minimal:** the glyph.
  - **Dynamic Island, expanded:** type and operator, altitude and speed, a large route, the remaining time, and the status (DEMO, update time, signal lost).
  - **States:** missing data shown as "unavailable", signal lost (orange), ended ("Landed hh:mm"), and stale (clock badge, from `context.isStale`).
- **Countdown format.** A system-rendered timer with minute precision, e.g. "1 hour, 42 minutes". It keeps ticking with **no app updates**. An exact "1h 42m" string would need an update every minute, which is impossible while the app is closed. Four SwiftUI formats were compared on screen; the relative "in 2 hours" format was rejected as too coarse.
- **`LiveActivityController`** (app): local ActivityKit updates only (`pushType: nil`).
  - Adopts an activity left from the previous launch and ends duplicates.
  - Starts only in the foreground, with a new activity per aircraft.
  - Re-sends content only when it changes.
  - `staleDate` is the last position time + 2 × refresh interval + 60 s, capped at the arrival time.
  - When a flight ends, the final state stays on the Lock Screen for 30 minutes, then iOS removes it.
  - Stop, turning the setting off, or switching the data source ends the activity immediately.
- **Model:** each change to tracking, details or settings triggers a serialised sync. Each new target gets **one** details call for its model name and arrival time:
  - automatic targets are charged to the automatic budget, and only when Live Activities are enabled;
  - demo data costs nothing.
- **Demo data** now returns synthetic flight details (model name, an arrival time stable within the hour), so the activity is complete in demo mode. Everything stays tagged DEMO.
- **Settings:** iOS permission status, the last start error, and a footer explaining the update limits.
- **Altitude display:** feet are rounded to 25 ft steps. AirLabs reports whole metres, so 11,278 m previously showed a falsely precise "37,001 ft". Metres are unchanged.
- DEBUG `-liveActivityGallery` launch argument renders the real views at system sizes for screenshots.

### Update behaviour (honest limits)
- No push updates: the free Personal Team has no APNs. Content updates only while Aviation Live is open (every refresh interval, 5 min by default).
- While the app is closed, the countdown keeps running (rendered by the system), and after two missed refreshes the activity shows as stale. The app never claims second-by-second updates.
- iOS limits: active for 8 h, then up to 4 h on the Lock Screen.

### Bugs found and fixed during verification
- **"remaining" disappeared.** `ViewThatFits` fell back to the countdown alone because the line was too long. Fixed by putting "remaining" on its own line under the countdown.
- **Activity restarted on every launch.** Automatic targets are not restored, so the first sync saw "no target" and ended the adopted activity, then started a new one 3 s later. Fixed: until automatic tracking has evaluated fresh data, the existing activity is kept. Verified in the `liveactivitiesd` log: after a relaunch the activity was only *updated* (no Ending/Starting).
- Swift 6 `sending` errors on `Activity` (not Sendable). Fixed with local `nonisolated(unsafe)` copies; ActivityKit's update and end calls are thread-safe.

### Verification
- `swift test`: **70 / 70 pass**, including `ActivityStateTests` (title preference, operator lookup, arrival handling, ended text, size) and the new altitude rounding cases.
- Simulator build: BUILD SUCCEEDED, no Swift warnings. `AviationLiveWidgets.appex` is embedded with extension point `com.apple.widgetkit-extension`; `NSSupportsLiveActivities` is true.
- Simulator run, **demo data on** (checked in the app's preferences before launching, so no API calls were made): the `liveactivitiesd` log shows *Starting activity* for the app, an update when the details arrive, and adoption across a relaunch.
- Screenshots in `Screenshots/phase5/`:
  - `gallery.png`: Lock Screen with full, sparse and signal-lost data, and the expanded island
  - `app-tracking.png`: AUTO tracking in demo mode
  - `settings.png`
- Source scan: no logging calls, no `http://`, no key-like literals.

### Not verified, and why
- **The real Dynamic Island and Lock Screen could not be captured.** `simctl io screenshot` does not include the island cut-out or system overlays, and locking the simulator needs UI interaction. The gallery renders the same view code at the documented sizes; the real system chrome (padding, corner radius) will differ slightly.
- **Not tested on the iPhone 15 Pro.** Deploying with the free Personal Team needs Xcode signing set up by the user. The device is the real test of whether the island looks right.
- Unknown airlines show "Operator unavailable". A broader airline list is possible later, either curated or from AirLabs `/airlines` at 1 call, cached.

## Phase 6 — Aircraft photos (2026-12-21)

### Source and licensing decision
- **Wikimedia Commons**: free, no API key, no account. Every file carries its own machine-readable licence and author (`extmetadata`), and **each result is checked**:
  - **accepted:** public domain, CC0, CC BY, CC BY-SA (any version);
  - **rejected:** NonCommercial, NoDerivatives (the image is resized and cropped), GFDL-only (needs the full licence text alongside), fair use, and anything unrecognised.
- **Attribution is always shown:** author and licence on the Live Activity photo (the licence is never truncated, only the author is shortened); author, licence link, source and a link to the original file page in the aircraft detail view.
- **Planespotters.net was not used.** Its API documentation and terms of use returned HTTP 403 to automated reads, so its licence for app use could not be verified. Its public terms (per search snippets) require photographer credit and linking. The provider abstraction (`AircraftPhotoProvider`) allows adding it later if the user confirms the terms. No other source was added.

### Accuracy rules
- A photo is accepted **only if the file title contains the exact registration** as a whole token, with or without the hyphen: "OH-LWAB" does not match "OH-LWA".
- Membership of the "<REG> (aircraft)" category is not enough. The live test showed that category contains a cabin photo with no registration in its name.
- Interior and detail shots are excluded by keyword (cabin, cockpit, engine, seat, model, …).
- If nothing matches: illustration placeholder with "No freely licensed photo of … found". **No photo of a different airframe of the same type** is ever shown.
- **Demo mode never looks up photos.** Demo registrations are invented (e.g. OH-DMA) and could belong to a real aircraft.

### Implementation
- `AircraftPhotos.swift` (AviationCore):
  - `AircraftPhoto`, `AircraftPhotoProvider`, `PhotoLicensePolicy`, `PhotoMatching`;
  - `WikimediaCommonsPhotoProvider`: category lookup first, then file-title search; JPEG, PNG or WebP over https; prefers landscape, then the largest;
  - `PhotoLookupCache` (on disk; found 30 days, not found 7 days; network errors not cached);
  - `PhotoFileStore`: ImageIO downscale to at most 480 px, aspect preserved, JPEG; at most 60 files, least recently used evicted.
- `AircraftPhotoService` (app actor):
  - ephemeral session with no URL cache, and merging of duplicate in-flight lookups;
  - images fetched only from `https://*.wikimedia.org`, at most 8 MB.
- **App Group `group.app.aviationlive.private`** on the app and widget (entitlements generated by XcodeGen). The widget cannot use the network, so it reads the downscaled JPEG from the shared container. Without the group, photos fall back to the placeholder and Settings shows why.
- Live Activity: photo filled and cropped with `Color.clear.overlay { image.scaledToFill() }.clipped()`, so it is never stretched and the overflow never affects layout. The activity state gains `photoAuthor` and `photoLicense`, still under 1 KB.
- Lookups start when a new target is tracked, when its details arrive (they may add the registration), when a detail sheet opens, and when the setting is turned on. **Photos never use AirLabs calls.**
- Settings → Photos: on/off (default on), source, cache size, Clear Photo Cache, and a footer explaining the rules and that the registration is sent to Wikimedia.
- Request header `User-Agent: AviationLive/0.1 (private personal iOS app)`. Wikimedia asks for contact details; none are sent, to keep the user's details private.

### Verification
- `swift test`: **80 / 80 pass**. New tests:
  - licence accept and reject lists
  - registration token matching
  - choosing the best candidate (NC and SVG removed, portrait loses to landscape, the cabin photo is ignored)
  - category → search fallback; only Commons URLs and no e-mail in the User-Agent
  - malformed responses
  - lookup cache expiry and persistence
  - downscaling (1600×1000 → 480×300), invalid data rejected, least-recently-used eviction
  - credit present only together with a photo
- Simulator build: BUILD SUCCEEDED, no Swift warnings.
- **Live end-to-end test** with a real registration (`-liveActivityGallery -galleryPhotoRegistration OH-LWA`; one free Wikimedia lookup, no AirLabs):
  - found "Finnair Airbus A350-941 OH-LWA (22277639503).jpg", CC BY 2.0;
  - stored as 480×360, 23 KB in the App Group container;
  - rendered cropped on the Lock Screen layout with credit: `Screenshots/phase6/gallery-photo.png`.
- Source scan: no logging calls, no `http://` (other than upgrading Commons' protocol-relative links to https).

### Not verified, and why
- **App Groups with the free Personal Team on the device** is unverified; the simulator does not enforce provisioning. If Xcode refuses the capability for the free team, photos are unavailable everywhere (the app reports "Photo storage is unavailable (App Group not enabled)") and the Live Activity shows the placeholder. An app-only fallback cache can be added if the device test shows it is needed.
- The detail-view photo section and Settings → Photos were checked by build and code review, not by screenshot (they need taps; `simctl` cannot tap).
- Commons coverage varies: well-photographed airliners usually match; business jets and small aircraft often will not.

## Phase 7 — Polish (2026-12-21)

### Method
Screenshots were taken **before and after** in dark mode at the largest accessibility text size (`simctl ui … content_size accessibility-extra-extra-extra-large`), plus default size in light and dark: `Screenshots/phase7/before|after/`.

### Found and fixed
- **Live Activity overflowed at large text.** The Lock Screen view has a fixed maximum height (160 pt), and text grew past it: overlapping, "37…".
  - Lock Screen and expanded island: text capped at `xLarge`. Compact and minimal island: capped at `large`.
  - After: fits completely, including the photo credit.
- **Nearby status strip** broke words ("Re-freshed…"): now stacks vertically at accessibility sizes (`AdaptiveStack`), and the filter range wraps instead of truncating.
- **Settings altitude steppers** broke words across three columns ("Mini-mum alti-tude"): label and value now stack above each other.
- **Tracking card** header and stats, and **aircraft rows**, stack at accessibility sizes. The rows' decorative glyph is hidden there.
- **Map "show search area" button** grew to cover the map: capped at `xxxLarge`.
- **Status time on photos** was grey on a bright sky: white with a soft shadow on photos (orange still marks stale or signal lost).
- **Version** showed 1.0: Info.plists now use `$(MARKETING_VERSION)` and `$(CURRENT_PROJECT_VERSION)`, so it shows 0.1.0 (verified in the built app and extension).

### Added
- **App icon:** 1024 px, opaque, drawn by a small CoreGraphics script (white airplane on a blue gradient, no third-party artwork).
- **VoiceOver:**
  - each aircraft row is one element ("DM33, A320, HEL to OUL, 6.4 NM, 6,500 ft");
  - map markers have the button trait and announce tracked, outside filters and stale position.
- **Haptics:** a selection tap when tracking mode changes (track, stop, return to automatic).
- **Empty and error states:**
  - "No aircraft match your filters" now suggests widening the radius or altitude range;
  - network errors on Nearby get a **Try Again** button, labelled "· 1 call" on real data (free on demo data).

### Verification
- `swift test`: 80 / 80 pass. Build: BUILD SUCCEEDED, no Swift warnings. Source scan clean.
- Before and after screenshots compared at accessibility XXXL in dark mode; default size in light and dark.

### Not verified
- VoiceOver was checked by reading the code, not by listening; the simulator cannot drive VoiceOver from the command line.
- Haptics cannot be felt in the simulator.

## Phase 8 — Testing and screenshots (2026-12-21)

### Signing made personal-safe
- `Config/Signing.xcconfig` (committed) holds the defaults and `#include?`s the gitignored `Config/Signing.xcconfig.local`, where the user's `DEVELOPMENT_TEAM` and optionally `BUNDLE_ID_PREFIX` go. An example file is committed.
- Both bundle IDs and the App Group derive from `BUNDLE_ID_PREFIX`. The App Group reaches the code through the Info.plist key `AviationLiveAppGroup`, no longer hard-coded.
- Verified with a throwaway override file: team, bundle ID and App Group all followed it; `git check-ignore` confirmed the file is ignored. The file was then deleted.

### Tests
- `swift test`: **81 / 81 pass** in 15 suites. New: the Live Activity stale-date rule (moved from the app into AviationCore so it can be tested): stale offset, capped at arrival, past arrival ignored, no position, ended.
- **Debug and Release** simulator builds: both succeed, no Swift warnings.
- The Release binary contains **none** of the DEBUG launch options (`strings` count 0).
- Generated entitlements contain the App Group; the app and extension Info.plists carry the same group and version 0.1.0.
- Untested by automation, because it needs ActivityKit or UIKit at run time: `LiveActivityController`, the views. These were covered by the simulator runs in Phases 5–7 and are in the manual checklist.

### Screenshots (`Screenshots/final/`, demo data, nothing spent)
Demo data was confirmed on (read from the app's preferences) before launching.
- 01 Nearby
- 02 aircraft detail (shows that demo aircraft get no photo)
- 03 Explore
- 04 Search
- 05–07 Settings (top, API usage, Photos with cache 23 KB and version 0.1.0)
- 08 Live Activity layouts with a real CC BY photo
- 09–10 Nearby and detail in dark mode

Each capture waited for the screen to stop changing (two identical frames) rather than a fixed delay. Map screens hit the 12 s cap because their countdowns tick every second.
New DEBUG-only hooks: `-openAircraft <id>`, `-settingsScrollTo api|photos|about`.

### Documents
- `INSTALL.md`:
  - free-team installation (account, team ID in the local xcconfig, Developer Mode, trusting the developer, 7-day renewal, app and app-ID limits);
  - a table of signing errors and fixes;
  - first-run notes (the key must be entered on the phone; demo data is on by default);
  - a **14-step manual test checklist** with the expected result and AirLabs call cost for each step.
- Checked against the code: section names and the claim that failed calls are counted.

### Not verified
- Installation on the iPhone 15 Pro, App Groups under the Personal Team, the real Lock Screen and Dynamic Island, VoiceOver by ear, and real-data behaviour (not run to avoid spending calls). All are in the checklist for the user.
- Minor UX note: the detail sheet of the *automatically* tracked aircraft still offers "Track this flight", which promotes it to manual tracking. This is correct behaviour; a clearer label could be considered in review.

## Phase 9 — Final review (2026-12-21)

### Fixed in review
- **A dismissed Live Activity came back.** If the user swiped the activity away, the next sync started a new one for the same aircraft. The controller now remembers the dismissed aircraft and does not restart for it. The memory is cleared when the target changes or Live Activities are turned off.
- **Spec gap from Phase 6: no type-photo fallback.** Spec 5.1 asks for a photo of the same aircraft type when no exact-registration photo exists. Added:
  - `AircraftTypeDirectory`: about 60 common ICAO Doc 8643 designators mapped to model names, a local table with no API call. It also gives the Live Activity a model name when AirLabs details are missing.
  - `PhotoMatching.typeScore`: the family token must appear in the file name. Numbers-only families such as "ATR 72" also need the manufacturer. A variant match (e.g. "A350-9") scores higher, and "A3500" is rejected.
  - Lookup order: exact registration, then same type, then the illustration.
  - Type photos are **always labelled**: a "SIMILAR AIRCRAFT" badge on the Live Activity; "Similar aircraft (model), not REG" in the detail view; adjusted VoiceOver labels.
  - Demo aircraft get type photos only, because their registrations are invented.
- **Commons errors were read as "no photo".** Wikimedia Commons reports problems such as "search too busy" as HTTP 200 with an `error` object. Those responses were parsed as zero results and then cached as "none" for 7 days. This happened during the review. Now:
  - such responses throw and are never cached;
  - "busy" is retried twice (after 1.5 s and 4 s);
  - failed lookups are retried automatically at most every 5 minutes.
  - The two bad cache entries in the simulator were removed.
- **Older Live Activity content still decodes.** `photoIsSimilarType` is optional, and a test decodes content encoded without it.

### Review checklist
| Check | Result |
|---|---|
| Exposed credentials | None. The key is in the Keychain only (`AfterFirstUnlockThisDeviceOnly`). The git history scan (9 commits) found no key values, private keys or team IDs. `Signing.xcconfig.local` is gitignored; the committed example holds the placeholder `ABCDE12345`. The key is never logged or shown after entry. |
| HTTPS only | Yes. airlabs.co and *.wikimedia.org are HTTPS. Downloads are restricted to `https://*.wikimedia.org`. There are no ATS exceptions. The only `http://` strings are the standard plist DOCTYPE lines. |
| Network and battery | AirLabs is polled only in the foreground while tracking, every 5 min by default, and skipped when the device has not moved and data is fresh. There is no background location and no background refresh. The Live Activity updates locally with no push server. Photos are fetched once and cached (30 days found, 7 days none), downscaled to 480 px, and the cache is evicted when it grows past its limit. |
| Quota | Every call is counted before it is sent, failures included. Limits: 30/day (20 automatic, 10 manual), 950/month (50 kept in reserve). The reset day is configurable, and usage from elsewhere can be added. Identical requests are merged. Photo lookups use no AirLabs calls. |
| ActivityKit | Local updates only (`pushType: nil`); a staleDate; ends 30 min after landing; existing activities are adopted on launch; dismissal is respected (fixed above); text is capped with `dynamicTypeSize`; the layouts were captured. |
| Error states | Missing key, invalid or expired key, minute/hour/month limits, quota exhausted, offline, invalid JSON, location denied, no aircraft, signal lost, Commons busy or failed. Each shows a reason and, where useful, a retry. |
| Permissions | Location "When In Use" only, with a purpose string. No background modes, notifications, photo library, contacts or tracking. App Group for the widget photo cache only. |
| Paid services | None. AirLabs free plan (1,000 calls/month), free Apple Personal Team, Wikimedia Commons (free, no key). |
| Dependencies | No third-party Swift packages. Apple frameworks only: SwiftUI, MapKit, CoreLocation, ActivityKit, WidgetKit, ImageIO, Security. XcodeGen 2.49.1 (Homebrew, dev tool only) generates the project from `project.yml`. |
| Publishing | Nothing published. No git remote. The only network requests in this review were Wikimedia Commons lookups (free; registration and type names only). |

### Tests and builds
- `swift test`: **90/90 pass** in 18 suites, including 2 opt-in live Commons tests (`AVIATIONLIVE_NETWORK_TESTS=1`; they ran and passed once).
  - New tests: type directory, type matching rules, type provider labelling, decoding of older content, Commons error not meaning "no photo", busy retry, no retry for other errors.
- Debug and Release simulator builds succeed with no Swift warnings. The Release binary contains 0 debug launch options.

### Screenshots added (`Screenshots/final/`, demo data confirmed on first)
- 11: Dynamic Island compact, minimal, compact without arrival, and expanded; Lock Screen with the exact-registration photo (OH-LWA, CC BY 2.0).
- 12: Live Activity with a **similar-type** photo (A350-900, CC BY-SA 4.0) and the "SIMILAR AIRCRAFT" badge.
- 13: demo aircraft detail with an ATR 72 type photo.
- 14–15: iPhone 17e (smaller screen) Nearby and Live Activity layouts.

### Not verified
- Everything that needs the physical iPhone 15 Pro: installation with the Personal Team, the App Group under free signing, the real Lock Screen and Dynamic Island, VoiceOver by ear, and battery use over a real session.
- Real AirLabs data end to end in this phase. It was not run, to avoid spending the user's calls; the client was verified in Phase 3 with the user's key.
- The type table covers common airliners and business jets only. Codes outside it show the raw ICAO code and get no type photo.

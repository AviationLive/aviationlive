# Installing Aviation Live on your iPhone (free Apple account)

This uses Xcode's free **Personal Team**. Nothing is paid, nothing is uploaded to the App Store, and the
source stays on your Mac.

## Limits of the free Personal Team
- The app stops opening **7 days** after installing. Reinstall from Xcode (step 5) to renew it; your settings,
  API key and caches are kept.
- At most **3 apps** installed this way per device, and about **10 new app IDs per 7 days**. This app uses 2: the app and its Live Activity extension.
- No push notifications, so the Live Activity updates only while the app is open. In between, the countdown keeps
  running and the data is marked stale (see AUDIT.md, Phase 5).

## 1. One-time setup on the Mac
1. Open **Xcode → Settings → Accounts**, press **+**, and sign in with your Apple ID. A "Personal Team" appears.
2. Note the team ID: select the Personal Team. The 10-character ID appears in the team details, or later in
   the Signing & Capabilities tab after step 3.
3. In Terminal:
   ```sh
   cd ~/Desktop/Projekty/Swift/AviationLive
   cp Config/Signing.xcconfig.local.example Config/Signing.xcconfig.local
   open -e Config/Signing.xcconfig.local      # set DEVELOPMENT_TEAM = <your team ID>
   ```
   `Signing.xcconfig.local` is gitignored. Your team ID never enters the repository.

## 2. One-time setup on the iPhone
1. Connect the iPhone by cable (or the same Wi-Fi after the first cable pairing) and unlock it. Tap **Trust** if asked.
2. Enable **Settings → Privacy & Security → Developer Mode**, then restart when asked and confirm.

## 3. Build and install
1. Open `AviationLive.xcodeproj` in Xcode.
2. Choose the **AviationLive** scheme and your iPhone as the destination (top bar).
3. Press **Run** (⌘R).
4. **First launch only:** iOS says the developer is not trusted. On the iPhone open **Settings → General → VPN & Device
   Management**, choose your Apple ID under *Developer App*, and tap **Trust**. Then start the app again.

## 4. If Xcode reports a signing problem
| Message | What to do |
|---|---|
| *The bundle identifier … is not available* | In `Signing.xcconfig.local` set `BUNDLE_ID_PREFIX = com.<yourname>.aviationlive`. The App Group follows automatically. |
| *Personal development teams … do not support the App Groups capability* (or any App Group error) | Tell me. App Groups let the Live Activity read saved photos. Without them, I would add an app-only photo cache, and the Live Activity would show the illustration instead of photos. |
| *Could not launch … untrusted developer* | Step 3.4. |
| *Developer Mode disabled* | Step 2.2. |

## 5. Renewing after 7 days
Connect the phone, open the project, press **Run**. Nothing else changes.

## 6. First run on the phone
- The API key is stored in the iPhone's own Keychain. Enter it again in **Settings → AirLabs**; it is never copied
  from the simulator.
- **Settings → AirLabs → Use demo data** is on by default. Turn it off to use real data (real data costs AirLabs calls).

---

# Manual test checklist (device)

Each line shows the expected result and its cost. Demo data costs nothing. Real data costs AirLabs calls; check
**Settings → API usage** before and after.

| # | Step | Expected | Cost |
|---|---|---|---|
| 1 | Launch with demo data on | Nearby shows the DEMO badge, aircraft around you, AUTO tracking card | 0 |
| 2 | Lock the phone | Live Activity on the Lock Screen: type, operator, registration, ALT, GS, route, countdown, illustration, DEMO | 0 |
| 3 | Unlock, go to the Home Screen | Dynamic Island: airplane glyph and countdown. Long-press: expanded view | 0 |
| 4 | Leave the phone locked about 12 minutes | Activity marked stale (orange clock); countdown still running | 0 |
| 5 | Settings → Live Activity off | Activity disappears immediately | 0 |
| 6 | Demo data off, open Nearby | One area call; real aircraft; the quota chip counts it | 1 |
| 7 | Leave the app open 5 minutes | One automatic refresh; the "Next refresh" countdown restarts | 1 per 5 min |
| 8 | Open a real airliner's detail | Photo with author and licence, or "No freely licensed photo … found" | 0 AirLabs |
| 9 | Track a flight from Search | MANUAL badge; Live Activity switches to that flight; details are loaded once | 1–2 |
| 10 | Force-quit and reopen while tracking | Same activity continues (no flash, no duplicate) | 0–1 |
| 11 | Stop tracking | Activity ends; returns to automatic | 0 |
| 12 | Largest text size (Settings → Accessibility → Display & Text Size) | Screens wrap or stack; the Live Activity still fits | 0 |
| 13 | VoiceOver on, swipe through Nearby | Each aircraft row reads as one sentence; map markers say "tracked"/"stale" | 0 |
| 14 | Airplane mode, pull to refresh | Error with "Try Again · 1 call"; no crash. The attempt **is** counted: calls are reserved before sending, so the app never under-counts | 1 |

# GoDive MVP App Summary

High-level architecture **map** — keep sections short; detail lives in **`cursor/change_log.md`** (unpushed batch), **`docs/`**, and topic docs (**`hybrid_cloud_sync_boundaries.md`**, **`firebase_user_profiles.md`**, **`rules.md`**).

---

## Stack and entry

- **SwiftUI** + **SwiftData** (multiple on-disk stores). **Deployment target: iOS 26**.
- **Hybrid cloud:** **CloudKit** private DB = owner dive log (source of truth). **Firebase** (Auth, Firestore, Storage) = social directory, friends, friend-visible activity projections, catalog CDN, anonymized community sightings (Settings opt-out). See **`cursor/hybrid_cloud_sync_boundaries.md`**.
- **Maps:** **MapKit** by default; **Google Maps SDK** when **`Config/GoogleMapsSecrets.plist`** has a valid key.
- **Entry:** **`GoDiveMVPApp`** → Sign in with Apple → **`ContentView`**. Launch overlay until Home chrome is ready; deferred maintenance (catalog CDN, PhotoKit backfill, CloudKit kick) after first paint.
- **Crash reporting:** MetricKit + local **`CrashReportRecord`** rows; opt-in upload to CloudKit public DB (**Settings → Share crash reports**).
- **UI tests:** **`-GoDiveUITest`** → **`GoDiveUITestRootView`** only (no SwiftData / maps).
- **Release:** **`MockDataSeeding.isLaunchSeedingEnabled`** compile-time **`false`**; **`*_sample.json`** excluded via `EXCLUDED_SOURCE_FILE_NAMES`. Debug: opt-in via **`-GoDiveMockSeed`** launch argument.

---

## External dependencies

SPM pins: **`Package.resolved`** (often gitignored).

| Dependency | Role | Secrets |
|------------|------|---------|
| **Apple CloudKit** | Private dive-log sync; public DB for opt-in crash reports | iCloud capability |
| **Firebase** (Core, Auth, Firestore, Storage) | Social profile, friends, shared projections, optional catalog CDN | **`GoogleService-Info.plist`** (gitignored) |
| **FITSwiftSDK** | **`.fit`** dive + snorkel import | — |
| **Google Maps SDK** | Explore / activity maps when keyed | **`GoogleMapsSecrets.plist`** |
| **Fishial.AI REST** | Optional manual fish ID on dive media | **`FishialSecrets.plist`** |
| **PhotoKit, Contacts, MapKit, Sign in with Apple** | Media, buddy linking, geocode, account | System permissions |

**Google Maps:** API-key tiles only today — no user Google OAuth. Revisit consent/privacy before Places, Routes, or Google Sign-In.

**Fishial:** Off unless configured. User crops one JPEG per identify; results fuzzy-matched to Field Guide catalog. See **`cursor/owasp_secrets_handling.md`**.

---

## App shell and navigation

- **Account:** **`SignInView`** while logged out. New users: welcome interests → profile setup → permissions → optional import → celebration → Home. Returning users see sync loading screen with gate-based progress (**`AccountSyncState`**) until Firebase/CloudKit data lands; 20s timeout shows Home with banner.
- **Root tabs** (all mounted — iOS 26 `TabView` lazy placeholders freeze): **Home**, **Logbook**, **Field Guide**, **Explore**, **Search** (native search role). Tab selection synced from UIKit **`didSelect`** when SwiftUI binding stalls.
- **Navigation:** **`NavigationStack`** pushes; **`hidesBottomTabBarWhenPushed()`** on deep flows. **`NavigationStackPushCoalescing`** prevents double-push.
- **Deep links:** Buddy-tag, like, comment, mention, gear, trip, friend-invite, and push notifications drain pending stores on shell appear / Home chrome ready.
- **What's new:** After the main shell is up, a one-time full-screen page (app blue, logo, and version) lists this version's features as a bold name and a short line. A skipped release is included too, oldest first. A brand-new account skips it. Dismissing stores that version on this device.
- **Orientation:** Portrait by default; dive/snorkel detail unlocks landscape for map / tank / media.

---

## Headers and page wrappers

- **`AppHeader`:** Home / **`AppPage`** roots — brand wordmark, status-bar scrim, measured clearance spacer (never outer top padding on lists).
- **`AppHeaderlessPage`:** Full-bleed pushed flows (logbook, dive detail, Field Guide, trips) — custom top chrome, scroll-under lists.
- **Blue sheet layout:** Home + pushed detail share hero band + overlapping stats panel (**`BlueSheetTabRootPage`** / **`BlueSheetDetailPage`**). Layout reference: **`cursor/blue_sheet_home_vs_detail_layout.md`**.
- **Sheets:** Modal **`.sheet`** uses **`appSheetPresentationChrome()`**; dive overview uses opaque blue embedded panel (**`DiveActivityOverviewEmbeddedPanel`**, minimized + large detents).

---

## Theme and chrome

- **`AppTheme`:** semantic colors, spacing, typography — prefer over ad-hoc RGB.
- **Backgrounds:** **`screenBackgroundGradient`** on most roots; **`WaterBubbleBackground`** on Logbook, Field Guide, Profile, Explore list (not Home or Search results).
- **Chrome:** Liquid Glass toolbar buttons, segmented controls, catalog search fields, list scrims.
- **Launch:** **`LaunchScreen.storyboard`** + **`AppLaunchOverlay`** (dark ocean palette until main shell).

---

## SwiftData models

Canonical fields stored in **metric** (m, °C, psi where applicable); UI formats via **`DiveQuantityFormatting`** + Settings units.

| Model | Role |
|--------|------|
| **`UserProfile`** | Apple ID account; owns dives, snorkels, trips, gear, certs |
| **`DiveActivity`** | Dive summary + relationships (buddies, media, site, equipment, sightings) |
| **`DiveProfilePoint`** | Per-sample depth/time series — **local store only**; full track also in compressed **`profileTrackData`** for sync |
| **`SnorkelActivity`** | Snorkel summary; swim track compressed in **`swimTrackData`**; profile points local |
| **`SnorkelProfilePoint`** | Snorkel GPS/HR samples — local store |
| **`DiveBuddy`** / **`DiveBuddyTag`** | Roster + per-dive tags; friends link via **`linkedFirebaseUID`**. Avatars use a cached GoDive profile photo when one exists, then a photo you added, then a matched contact photo, then initials. |
| **`DiveMediaPhoto`** | PhotoKit pointer + optional preview JPEG + cloud identifier — not full bytes |
| **`DiveSite`** | Catalog / user site; linked from dives on import |
| **`UserDiveSite`** | Synced snapshot for Explore My Sites |
| **`DiveTrip`** / **`DiveTripActivityLink`** / **`DiveTripBuddyLink`** | Trips, linked activities, planned buddies |
| **`MarineLife`** | Field Guide catalog (~1.3k species from bundled JSON) |
| **`SightingInstance`** | Species sighting on a dive (optional media link) |
| **`MarineLifeUserRecord`** | Per-user species overlay (sighted, tagged media) |
| **`ActivityTag`** | Reusable dive/snorkel tags |
| **`EquipmentItem`** / **`Certification`** | Locker gear + training cards |
| **`UserPreferences`** | Synced settings (CloudKit + UserDefaults cache) |

---

## Data storage strategy

- **Four SwiftData configurations:** **user** (private CloudKit), **user-local** (profile points only, no CloudKit), **catalog** (marine life + dive sites, local), **diagnostics** (crash reports, local).
- **No retained import file bytes** after **`.fit`** / **`.uddf`** import.
- **Media bytes** stay in Photos / iCloud Photos; CloudKit syncs pointers + small preview JPEGs.
- **Firebase** holds social data and friend-visible **projections** — not a second dive account. Two-phase buddy media publish (thumbs first, full content background). Activity settings shows a light-blue bar for the share of those bytes Storage has accepted. Full-size photos and videos upload from a file in 8 MiB slices so a dropped connection retries that slice. Shared video is uploaded from the encoded file and tries 1080p, then 720p. Large share photos step down in quality and size until they fit. A share upload is cancelled only after the network has been down with no new bytes for 3 minutes. A slow transfer that is still connected keeps going. Activity Settings counts finished media items (**Upload in progress: 2/8 complete**) and **Retry** continues only the ones still missing. An interrupted upload continues the next time the app is open, or when Wi-Fi returns. One clip encodes at a time while the previous file uploads, and the 1080p pass targets under the 50 MB cap. **Retry** is for a clip that failed export or upload on its own. The failure notice is sent only after that upload has stopped, so it does not appear while the upload or its Live Activity is still running. Leaving the app during a share you just started keeps that upload running and shows the same count in a Live Activity, which Settings can turn off. Dismissing it hides the progress and the upload keeps going. Tapping it opens Activity Settings. A clip that never finishes posts a local notice titled with the site and date; tapping it opens Activity Settings. New failures also appear in the Home bell; shares that were already stuck are not backfilled there. See **`cursor/firebase_user_profiles.md`**, **`cursor/buddy_activity_push_notifications.md`**.
- **Community sightings:** anonymized SiteReports / sightings when enabled (default on).
- **Catalog CDN:** optional Firebase Hosting/Storage refresh after bundled seed (**`CatalogCDNRefresh`**).
- **Catalog review:** each Submit to GoDive document in Firestore opens a GitHub issue, one task per site or species.
- **Delete account:** revokes Apple via Firebase, deletes stored Garmin tokens, wipes Firestore social data, clears local user store.

---

## Data pipeline

- **`MockData/`** — opt-in Debug fixtures only.
- **`Resources/Catalog/`** — **`marine_life.json`**, **`dive_sites.json`** (OpenDiveMap reference).
- **`CatalogAuthoring/`** — offline authoring workflow (not in app target).
- Seeders: **`MarineLifeCatalogSeeder`**, **`DiveSiteReferenceCatalog`**, **`MockDataSeeder`**.

---

## Dive file import

- **Logbook → +** hub: **FIT dive**, **FIT snorkel** (Garmin swim/snorkel), **UDDF** (MacDive etc.), **manual dive** and **manual snorkel** (the name field searches the OpenDiveMap catalog and a tap links that site; **Save site** when the name has no match, map preview; **Done** saves the activity), **Connect device** (placeholder).
- **FIT:** **`FitDiveFileDecoder`** → **`DiveActivity`** or **`SnorkelActivity`**; scuba validates single-gas diving sessions. A `.fit` file shared from another app opens GoDive and is saved as a dive or snorkel. Settings → Garmin says the Connect import is snorkels only.
- **UDDF:** **`UddfDiveFileDecoder`**; may import multiple dives per file; MacDive import guide for bulk.
- **Options per import:** create dive sites, attach library media, duplicate detection (**`DiveActivityDuplicateMatcher`**).
- **Post-import:** chained dive numbers, auto-link equipment with **`autoAdd`**, optional auto-renumber, site association, buddy consolidation. A Garmin FIT file’s watch name matches or creates a **Computer** locker item (manufacturer Garmin); dives link that item, snorkels only add it to the locker.
- **Gaps:** no merge-duplicate UX beyond import block; bulk UDDF does not import MacDive media/locker/certs yet. See **`cursor/todo.md`**.

---

## Friends and sharing

- **Invites:** QR / **`links.godiveios.com/invite/{token}`**; 24h **`friendInvites`**; mutual **`friendships`**.
- **Buddy feed:** Firestore **`sharedDives`** projections; Me \| Buddies pager on Logbook; likes, comments, @mentions. Post headers name tagged divers under the friend (“with Alex” or “with Alex and 2 others”) and show a relative time only for recent posts. On Buddies, two or more friends who logged the same type within 10 minutes at one site collapse into one expandable section; the header stays visible and your own log does not create the group. A trip’s All list still groups you with friends on one card. From the Buddies sheet you can share a snapshot with a GoDive friend who did not record it; they are tagged on your activity as invited until they accept, then shared, and the copy is in their log only after they accept (no air, heart rate, or second community sighting). That invite arrives as a push; tapping it opens your activity with Accept and Decline at the top of the map sheet, and Accept opens their new copy. The comments sheet previews likers (“Alex and 3 others liked your dive”) and expands to the full list; on your activity the like icon opens that sheet.
- **Shared activity detail:** Map shows tagged species as Marine Life chips. Map and Tank omit the tagged-you line; Tank also omits Shared by. A buddy tag plus your own matched log shows **Add to your activity** under the media tabs. A “did not record” share includes photos and videos only when that share’s media setting is on. A match without a tag does not offer the button.
- **Friend profile:** shared stats, activities, media — read-only; distinct from local **`ViewDiveBuddyDetails`**.
- **Owner sharing:** Settings master toggle + per-activity **Activity Settings** (activity / media / private notes). Dive settings also show read-only source and import above delete. New activities default sharing off with optional publish checkpoint banner.
- **Push:** FCM for invite accepted, buddy activity shared (batched, deduped server-side), and “did not record” activity invites.

---

## Notable screens

| Screen | Summary |
|--------|---------|
| **Home** | Featured media carousel (3 daily picks), lifetime stats tiles, top buddies/species leaderboards, notifications bell |
| **Logbook** | Me: merged dives + snorkels, filters, trip grouping for dives and snorkels, swipe delete. Buddies: friend feed with social actions; two or more friends’ matching outings collapse into one section |
| **Dive detail** | Map-first; icon tabs map / tank / media; embedded blue overview sheet; map and photo marine-life tag sheets both browse Field Guide categories with Search-style results; the checkmark stages or clears a tag, and the name or photo opens the species page with Back keeping that selection; landscape on phone sideways. In landscape Media, a tap hides the tab picker and more menu while **Back** stays. Media **Add** offers the system camera, a multi-select Photos picker, or a time-window rescan that only adds new matches (snorkel Media uses the same menu). On iOS 27, species tagged on a dive or snorkel photo or video are written into that item’s Photos caption as soon as you tag them, and removed when the tag is cleared. Tags already saved are written once after you update, when Photos access is already on. |
| **Snorkel detail** | Same shell; map / heart-rate / media; map stats (duration, distance, depth, temperature) edit from the map tab; map and photo marine-life tagging use the same Field Guide category sheet |
| **Field Guide** | Category hub → subcategory → species detail (about, range, similar, tagged dives/media). A custom species can be sent for catalog review and is replaced when the official catalog names it. After What's new, a one-time list can submit custom species and sites already on the phone. |
| **Explore** | Map or list; My Sites vs All Sites; catalog + user sites; add/edit site sheets with searchable country picker + world-scale map pin start. A custom site can be sent for catalog review and is replaced when the catalog names it. Site search on a new dive or snorkel includes sites you created. |
| **Search** | Unified index (dives, snorkels, buddies, sites, species, trips, gear, certs, media). The search icon sits in its own circle. Selecting it opens the keyboard; the X stays on the category tiles and the circle opens the keyboard again. |
| **Profile** | Blue-sheet hero, stats + tagged photos pager, side menu (trips, certs, locker, buddies, settings) |
| **Settings** | Units, tank default, renumber, auto-upload, Garmin connect (new activities each session; past import is manual; session banner while importing and when ready), sharing, notifications, crash reports, sign out / delete |
| **Trips** | Planner list cards match other list-card widths and show the name and dates, countries, up to three buddy avatars, your dive and snorkel count, and a square photo or looping video that advances like the home carousel when the trip has media (on a shared trip, photos and videos buddies shared to the trip are included). Detail has a map hero, stats, Trip Activities, marine life, media, then buddies. Trip Activities, Marine Life, and Media titles show a blue total that follows Me or All. A trip is shared once a GoDive buddy is on it. Me / All opens on Me; All adds activities members shared to the trip, including people who are not GoDive friends, shows each person's avatar in the top left, and otherwise shows a buddy placeholder. All buddy cards match Me, with that buddy’s photo or video on the right; same-outing activities stay separate cards, and Leave group still drops you off that outing. All buddy cards match Me, with that buddy’s photo or video on the right; same-outing activities stay separate cards, and Leave group still drops you off that outing. Per-trip activity sharing stays on until you opt out, and turning it back on includes dives and snorkels already in those dates. A buddy on a previous version still shows friend-shared dives from the trip dates. |
| **Equipment / Certs** | Locker + service reminders; new or edited gear can look up a web photo from its manufacturer, model, and type. Cert OCR from card photos |

Fullscreen photo and video viewers (your log and a friend’s shared media), and landscape Media on a dive, snorkel, or shared activity, pinch-zoom including during playback. The zoom stays after you let go; drag moves around the image, and pinching back out restores swiping between items (and swipe-to-dismiss on fullscreen).

---

## User preferences (high level)

- **`AppUserSettings`:** imperial units, auto-renumber dives, default tank, auto-upload media to dives, buddy-share toggles, upload Live Activity, community sightings, notification prefs.
- Stored values canonical; display layer converts. **`UserPreferences`** syncs most settings via CloudKit.

---

## Not yet built / deferred

- Storing original FIT/UDDF attachments; export; merge/delete-duplicate beyond import guard.
- Full MacDive export parity (media, locker, certs from UDDF bulk).
- Garmin Connect auto-import; CloudKit Sharing (co-edit).
- **`cursor/todo.md`** and **`cursor/rules.md`** for larger deferrals.

---

## Mock data and testing

- **Policy:** Non-trivial code changes need tests (**`GoDiveMVPTests`** unit, **`GoDiveMVPUITests`** UI). See **`.cursor/rules/code-changes-require-tests.mdc`**.
- **Test layout:** Themed suites under **`GoDiveMVPTests/`** (e.g. `DiveActivityMediaTests`, `BuddyFeedTests`) + **`GoDiveMVPTestSupport.swift`** — no single monolithic test file.
- **Debug:** mock JSON seeding available but **off** at launch.
- **Unit tests:** import decoders, duplicate matcher, formatting, deletion, navigation helpers, presentation logic.
- **UI tests:** minimal launch shell test; scheme runs serially (not parallel across sims).
- **Agent builds:** only when user asks or before commit/push (**`.cursor/rules/xcode-workflow.mdc`** via **`workflow-triggers.mdc`**).
- **TestFlight:** **`cursor/testflight_setup.md`**.

---

## Documentation maintenance

When **`GoDiveMVP/`** behavior changes: append **`cursor/change_log.md`** (cleared after push). Touch **`cursor/app_summary.md`** only for architecture / user-visible shifts — **≤2 short sentences** per batch (**`.cursor/rules/ship-workflow.mdc`**).

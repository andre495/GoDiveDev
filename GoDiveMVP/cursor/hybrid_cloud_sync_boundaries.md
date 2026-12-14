# Hybrid Cloud Sync Boundaries

Source of truth for the hybrid architecture on `feature/icloud-hybrid-sync` (Phases **1–4b** + **friends-ready v1** are **implemented**).

**Goal:** Apple-native hybrid strategy. User-generated rows sync through the user’s **iCloud private CloudKit** database; app-provided catalog content stays developer-owned and refreshes from a **Firebase** CDN; media bytes stay in the user’s Photos / iCloud Photos library by default; a **Firebase Auth + Firestore** social directory is friends-ready (no dive log in Firebase). Opt-in **anonymized community sightings** may stage under the owner’s Firebase UID and mirror into a shared collection — never the private CloudKit dive log.

## Current Decision

| Layer | Local store | Cloud owner | Status |
|-------|-------------|-------------|--------|
| User-generated dive log data | SwiftData user store | User iCloud private database (**CloudKit**) | **Phase 2 — live** |
| Media bytes | Photos library | User iCloud Photos | **Phase 3 — live** (bytes never in CloudKit) |
| Media pointers / previews | SwiftData user store | User iCloud private database (**CloudKit**) | **Phase 3 — live** |
| App catalogs | Local catalog cache | GoDive CDN (**Firebase Hosting / Storage**) | **Phase 4 / 4b — live** (optional secrets) |
| Social directory + friends | Firestore `users/{uid}`, `friendInvites`, `friendships` | **Firebase Auth + Firestore** | **Friends graph — live** |
| Friend-visible dive projections | Firestore `users/{uid}/sharedDives` (+ opt-in Storage previews) | **Firebase** (friends-only read) | **Friends share — live** |
| Trip share invites (duplicate + owner sync) | Firestore `users/{uid}/sharedTrips` + `users/{uid}/tripShareInvites` → each party owns a local `DiveTrip` | **Firebase** handoff; **private CloudKit** per user | **Live** |
| Community sighting contributions (opt-out) | SwiftData `SightingInstance` + activity SiteReport (1:1) | Firestore private staging → anonymized `communitySiteReports` + `communitySightings` (with `siteReportId`) + derived CDN similarity | **Live (default on)** |
| Crash reports | Local diagnostics rows | GoDive CloudKit **public** database (opt-in) | Existing |

### Highlighted dependencies

| Stack | Role |
|-------|------|
| **Apple CloudKit** | Dive-log sync (private) + opt-in crash upload (public). Entitlement container **`iCloud.PrimoSoftware.GoDiveMVP`**. |
| **Firebase** (SPM: **Core**, **Auth**, **Firestore**, **Storage**; Hosting/Storage for CDN) | Social directory (display name, interests, avatar) + developer catalog CDN + anonymized community sightings (default on; Settings opt-out). **Never** stores the dive log / FIT / media bytes. |

Option A is the chosen approach:

- Use **SwiftData + CloudKit private** for user-owned structured data (dive log).
- Use **PhotoKit / iCloud Photos** for media storage; sync identifiers and small previews, not full media copies.
- Use **CDN manifests** for app-owned catalogs and heavy reference assets (**Firebase Storage + Hosting**).
- Use **Firebase Auth + Firestore** only as a **social directory** (display name + stable Firebase UID for future friends) — **not** as dive-log sync. Dive data stays on CloudKit / SwiftData.

## Store Split

Phase 1 should split today's single `ModelContainer` into at least two configurations before enabling CloudKit:

| Store | CloudKit | Models / data | Notes |
|-------|----------|---------------|-------|
| User store | `.private("iCloud.PrimoSoftware.GoDiveMVP")` or explicit equivalent | `UserProfile`, dives, buddies, media pointers, sightings, equipment, certifications, trips, user tags/settings overlays | Must become CloudKit-compatible before sync turns on. **Does not** include depth-profile samples. |
| User-local store | `.none` | `DiveProfilePoint` | On-device chart rows; UUID-linked to dives. Full track also synced as **`DiveActivity.profileTrackData`** on the user store. |
| Catalog store | `.none` | Bundled / remote `MarineLife`, reference `DiveSite` cache, app-provided catalog metadata | Developer-owned; refreshed by seeder / CDN. Never uploads to a user's private DB. |
| Diagnostics | `.none` locally, manual CloudKit upload | `CrashReportRecord` | Existing opt-in uploader can keep using CloudKit public records outside SwiftData mirroring. |

CloudKit shape requirements for the user store (addressed for Phase 2 open):

- All relationships **optional** (including to-many) — stored as `*Storage: [T]?` with `@Transient` non-optional accessors.
- No **Codable / transformable** attributes (`NSCodableAttributeType`) — GPS as Doubles; list fields as JSON **`Data`** + `@Transient`.
- Enums as raw **`String`** storage where needed; no `@Attribute(.unique)` on synced models (app-level uniqueness instead).

## User-Synced Models

These rows represent user-created or user-owned data and should sync across the same user's Apple devices once CloudKit shape issues are fixed.

| Model | Sync policy | Notes / required Phase 1 work |
|-------|-------------|-------------------------------|
| `UserProfile` | Sync | Stable Apple user ID already exists (`appleUserIdentifier`). Avoid depending on local UUID as cross-device identity. |
| `DiveActivity` | Sync | Core log entry. Needs defaults/optionals and inverse audit. Keep canonical units. |
| `DiveProfilePoint` | **Local-only** (`GoDiveUserLocal`) + synced via dive blob | Row samples stay local for charts. Full track syncs as compressed **`DiveActivity.profileTrackData`** (`DiveProfileTrackCodec`) — one CloudKit field update per dive, not per sample. |
| `DiveBuddy` | Sync | Contact links are device-local-ish; sync roster name/photo, resolve Contacts opportunistically per device. |
| `DiveBuddyTag` | Sync | Join row. Use stable denormalized IDs plus relationships. |
| `DiveMediaPhoto` | Sync pointer row | Sync `PHCloudIdentifier` + local identifier + preview JPEG. Full asset bytes stay in Photos. |
| `DiveMediaBuddyTag` | Sync | Join row between media / buddy / dive. Needs inverse audit. |
| `ActivityTag` | Sync | User-created reusable tags and dive links. |
| `SightingInstance` | Sync | Replace CloudKit-incompatible unique enforcement with app-level uniqueness by `sightingUUID`. |
| `MarineLifeUserRecord` | Sync | User overlay for catalog species; references catalog UUIDs, not private copies of catalog records. |
| `EquipmentItem` | Sync | Gear photos can sync as blobs if small; consider later asset treatment if photos grow. |
| `DiveActivityEquipmentList` | Sync | Dive-owned equipment grouping. |
| `DiveEquipmentEntry` | Sync | Join row. Preserve denormalized IDs for conflict recovery. |
| `Certification` | Sync | Card images may be larger; keep in Phase 1 but monitor CloudKit payload size / asset requirements. |
| `DiveTrip` | Sync | Trip plans and completed trip records. Catalog planned sites should reference stable site IDs. |
| `DiveTripActivityLink` | Sync | Join row. |
| `DiveTripBuddyLink` | Sync | Join row. |

## Local-Only / Developer-Owned Models

| Model / data | Policy | Reason |
|--------------|--------|--------|
| `DiveProfilePoint` | Local user-local store (+ blob on dive) | Per-sample CloudKit rows blocked export; charts use local rows; sync uses compressed **`profileTrackData`** on **`DiveActivity`**. |
| `MarineLife` bundled catalog rows | Local catalog cache | App-provided source of truth belongs to GoDive CDN / bundled seed, not each user. |
| User-created `MarineLife` (`user-marine-life-*`) | **`UserMarineLife`** in user store | Synced user data; catalog store keeps bundled / CDN `MarineLife` only. |
| `DiveSite` reference catalog / OpenDiveMap rows | Local catalog cache | App/reference source comes from GoDive CDN / OpenDiveMap seed. |
| User-created / edited `DiveSite` rows | **`UserDiveSite`** in user store | Synced user data; OpenDiveMap / CDN reference rows stay on catalog `DiveSite`. |
| OpenDiveMap sites linked from a dive | **`UserDiveSite` snapshot** (same UUID) + local catalog cache | Catalog `DiveSite` alone does not sync — snapshot carries My Sites / resolve across reinstall. |
| `CrashReportRecord` | Local diagnostics; manual opt-in public upload | Not part of private user sync. |
| `SecurityEventRecord` | User store (private CloudKit) + opt-in public upload | Journal mirrors across the user’s devices; developer share is scrubbed public CloudKit (no `ownerProfileID`). |
| Raw FIT / UDDF files | Never sync by default | GoDive does not retain source file bytes today; keep that behavior. |
| Generated preview / session caches | Never sync, except `previewJPEGData` on media rows | Rebuildable or device-specific. |
| App settings in `UserDefaults` | Synced via **`UserPreferences`** (except crash / diagnostic sharing) | Units / tank / renumber / auto-upload / weights / bulk UDDF create-sites mirror through CloudKit; **`shareCrashReports`** and **`shareSecurityEvents`** stay local. |

## Media Boundary

Default behavior:

- Store a local PhotoKit identifier for the current device.
- Add a synced `PHCloudIdentifier` for cross-device lookup.
- Keep `previewJPEGData` synced for fast UI and fallback when the full asset is unavailable.
- Do not upload full photos/videos to GoDive servers or CloudKit assets by default.
- Surface a clear state when a synced media row cannot resolve on the current device (iCloud Photos off, asset deleted, permission missing).

Opt-in future behavior:

- Add explicit export / backup copies only as a user-controlled feature.
- If full media backup is added, use user-owned storage first (iCloud private assets or Files / iCloud Drive), with clear quota messaging.

## Catalog Boundary

Phase 4 app-owned catalog refresh uses a **Firebase Hosting** CDN (HTTPS manifests + JSON; Storage for heavy assets later):

- Bundled seed remains the offline fallback.
- Manifest includes version, minimum app version, checksums (`catalog/v1/manifest.json`).
- **v1 Marine Life:** full JSON upsert via **`CatalogCDNRefresh`** / **`MarineLifeCatalogUpsert`** (optional **`CatalogCDNSecrets.plist`**).
- Assets may use content-addressed immutable URLs later (Phase 4b); manifests use short cache TTL.
- Local cache upserts by stable catalog IDs and prunes removed reference rows while preserving user-created rows and user overlays.
- Android can reuse this catalog API unchanged later.
- Do **not** put user dive data or media bytes in Firebase Hosting/Storage — those stay CDN-only for catalogs.
- Dive site / OpenDiveMap CDN and photo/USDZ CDN are **Phase 4b** (implemented: ODM reference cache + Storage asset URLs; bundled assets remain offline-first).

## Social directory + friends (Firebase Auth + Firestore)

Setup notes in **`cursor/firebase_user_profiles.md`**.

| Doc | Path | Access |
|-----|------|--------|
| Public profile | `users/{firebaseUid}` | Signed-in read; owner write |
| Private Apple link | `users/{firebaseUid}/private/account` | Owner read/write only |
| Friend invites | `friendInvites/{token}` | Creator write; signed-in read by token; redeem updates status |
| Friendships | `friendships/{sortedUidPair}` | Members read/delete; create via open invite |
| Friend-visible dives | `users/{uid}/sharedDives/{diveId}` | Owner write; owner or **active friend** read |
| Shared trip details | `users/{uid}/sharedTrips/{tripId}` | Owner write; owner, **active friend**, or `activityMemberUIDs` member read (invitee materializes a **new** owned `DiveTrip`) |
| Shared-trip activities | `users/{uid}/tripActivityShares/{tripId}/activities/{activityId}` | Owner write; owner, **active friend**, or trip member read. Friendship with the publisher is not required. Default on per trip; opt out in trip settings. Media included; notes omitted |
| Trip share invites | `users/{uid}/tripShareInvites/{inviteId}` | Recipient read; sharer create (`pending` + friendship); recipient accept/decline; sharer revoke |
| Shared media previews | Storage `users/{uid}/sharedMedia/...` | Owner write; public download URL when opted in |
| Ontology sighting staging | `users/{uid}/ontologySightingContributions/{sightingUUID}` | Owner read/write only (Settings opt-in) |
| Ontology SiteReport staging | `users/{uid}/ontologySiteReportContributions/{activityUUID}` | Owner read/write only (Settings opt-in; 1:1 with dive/snorkel) |
| Community sightings | `communitySightings/{contributionId}` | Signed-in **read**; **Admin SDK write only** (ingest CF) |
| Community site reports | `communitySiteReports/{contributionId}` | Signed-in **read**; **Admin SDK write only** (ingest CF) |
| Catalog meta | `catalogMeta/{docId}` | Signed-in **read**; Admin SDK write (e.g. similarity checksum) |
| Species similarity cache | Storage/Hosting `catalog/v1/species_similarity.json` (+ `.meta.json`) | Public read; publish pipeline / scheduled CF write |

Public profile fields: `displayName`, `handle` (reserved, empty), `photoURL`, `interests`, `discoverable`, timestamps, `schemaVersion` (= 2).

- Sign in with Apple still drives **`AccountSession`** / CloudKit `UserProfile`.
- Same Apple credential also signs into **Firebase Auth**; soft-fail if Firebase is unavailable.
- **Friends:** QR / shareable link invites only (no directory search). Soft cap **50** friends; invites expire in **24** hours.
- Friend-visible dive projections: when **Share dives with friends** is on and the user has ≥1 friend, the owner’s app mirrors structured dive details to Firestore for friends to read. **Notes** and **media previews** are **opt-in**. Local edits that touch shared dive fields debounce-upsert the affected dive(s) via **`GoDiveFriendShareRefreshCoordinator`** (SwiftData **`didSave`**). The owner’s SwiftData + private CloudKit remain source of truth. FIT/UDDF originals and full Photos libraries are never uploaded.
- **Trip share invites:** sharing a trip with a GoDive friend writes **`sharedTrips`** + **`tripShareInvites`**; the recipient materializes a **new** owned **`DiveTrip`** (Accept/Decline). Synced fields (title, dates, countries, planned site ids) stay owner-authored — not CloudKit Sharing / co-edit.
- **Trip activity sharing (default on):** each member can opt out on that trip’s settings. While on, their in-trip dives and date-window snorkels, including media, are written under **`tripActivityShares`**. Anyone on that trip can read them, including people who are not GoDive friends. Notes stay on the log. The buddy feed stays friends-only.
- **Community sightings (default on, user can opt out):** when **Contribute sightings to community** is on and Firebase Auth is available, each created/imported dive or snorkel mints a **SiteReport** staging doc (`SiteReportGraphExport` + `OntologySiteReportContributionSync`, 1:1 with the activity). Tag add/remove upserts sighting staging (`SightingGraphExport` schema v3 with opaque **`siteReportId`**) after refreshing that report. Cloud Functions mirror into **`communitySiteReports`** and **`communitySightings`** (species, site ids, depth, time-of-day, date, dive|snorkel, siteReportId — **no** Firebase UID, profile ID, media, notes, or GPS). A **scheduled** Function rebuilds **`species_similarity.json`** (including **sameSiteReport**); the app merges CDN **`sightingScore`** with on-device biology on catalog refresh. Opt-out / activity delete marks staging deleted so ingest Functions remove public rows.
- **Delete account** also wipes invites, friendships, shared dives, shared media, and private ontology contribution staging (public community rows cleaned via Admin ingest).
- `ownerProfileID` for dive rows remains the CloudKit / SwiftData UUID — not the Firebase UID.
- Deferred: `@handle` uniqueness UI; CloudKit Sharing / co-edit of one dive record.

## Conflict and Identity Rules

- Treat Sign in with Apple `appleUserIdentifier` as the stable account key for GoDive profile lookup (CloudKit dive log).
- Treat Firebase Auth UID as the stable key for the **social directory**, friend graph, and friend-visible projections.

- After CloudKit import, **`UserProfileCloudKitIdentityMerge`** collapses duplicate profiles that share the same Apple ID and reassigns `ownerProfileID` rows to one canonical profile (avoids empty logbook after reinstall).
- Treat CloudKit private database ownership as the sync boundary for the **owner’s** devices.
- Buddy-to-buddy **co-editing** of one shared dive record is still out of scope (CloudKit Sharing). Friends see **read-only projections**, not the owner’s CloudKit store.
- Prefer app-level logical uniqueness and tombstones over CloudKit-unsupported uniqueness constraints.
- Preserve denormalized stable UUID/string IDs on join rows so relationships can be repaired after sync conflicts.

## Phase 1 Readiness Checklist

- [x] Define separate user and catalog schemas/configurations (`AppSwiftDataStorePartition`).
- [x] Decide how to split hybrid models (`MarineLife` / `DiveSite` ownership flags + migration note that dual-store needs a type split or user-owned synced model because SwiftData allows each type in only one configuration).
- [x] Add a structural test for CloudKit-compatible user models (defaults/optionals, no unique attributes, explicit inverses).
- [x] Add migration plan from today's single local store to split stores (`hybrid_cloud_sync_phase1_migration.md`).
- [x] Add `PHCloudIdentifier` field design for `DiveMediaPhoto` (`photosCloudIdentifier`).
- [x] Decide whether user preferences move from `UserDefaults` into a synced model (Phase 2: **`UserPreferences`** + `syncedPreferenceKeys`; crash sharing stays local).
- [x] Keep `cloudKitDatabase: .none` until the structural test and migration are green.
- [x] Dual-store migration runner + cross-store relationship removal (Phase 1b/1c).
- [x] Phase 2: enable private CloudKit on the user store only.
- [x] Legacy unified → dual migration **out of scope** for development (clean install / delete app).

## Phase 1 Progress (schema readiness kickoff)

Shipped on `feature/icloud-hybrid-sync`:

- Partition lists + Firebase CDN vendor lock.
- Removed `@Attribute(.unique)` from `MarineLife.uuid` and `SightingInstance.sightingUUID`; app-level uniqueness helpers.
- CloudKit-oriented property defaults on user/catalog models; inverse relationship gaps filled (`DiveMediaPhoto` buddy tags / sightings, `DiveSite` sightings, `UserProfile.marineLifeUserRecords`).
- `ownershipRaw` on `MarineLife` and `DiveSite` with launch backfill.
- `DiveMediaPhoto.photosCloudIdentifier` — captured at attach + launch backfill; resolved to device-local IDs on load/prune (Phase 3).
- Production container opens **dual on-disk stores**; Phase 2 enables **private CloudKit on the user store** (`iCloud.PrimoSoftware.GoDiveMVP`); catalog + diagnostics stay local-only. Legacy unified store migrates once.

## Phase 3 Media Resolve

- Capture **`PHCloudIdentifier.stringValue`** into **`photosCloudIdentifier`** when attaching library media (and backfill legacy rows).
- On other devices / after reinstall: map cloud → **`photosLocalIdentifier`** before PhotoKit load or prune.
- Full media bytes remain in **iCloud Photos**; CloudKit syncs only the pointer row + preview JPEG.

## Phase 4 / 4b Catalog CDN

- Optional **`CatalogCDNSecrets.plist`** → **`ManifestBaseURL`** (Firebase Hosting).
- Launch: bundled seed, then **`CatalogCDNRefresh.refreshIfNeeded`** (Marine Life upsert + OpenDiveMap reference disk cache; version gate + SHA-256).
- Photos/USDZ: Firebase Storage URLs + on-demand disk cache; bundled offline-first.
- Publish notes: **`cursor/catalog_cdn_publish.md`**. User sites stay CloudKit **`UserDiveSite`**.


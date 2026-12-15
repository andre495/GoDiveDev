---
name: ship-release
description: >-
  Plans a GoDive App Store release: version number, one-time migrations for
  existing on-device data, a one-time what's-new sheet, and the checklist
  before upload. Use when shipping a release, bumping MARKETING_VERSION,
  adding a migration or backfill, writing release notes, or when a feature
  changes behavior for logs the user already has.
---

# Ship a GoDive release

A release is the App Store build. Any catch-up ships inside that binary and runs on the phone after upgrade. Continuous integration builds and tests that code. It does not see the user's data.

Day-to-day commit and push stays in **`.cursor/rules/ship-workflow.mdc`**. This skill is the versioned release: catch-up, version number, and the checklist before upload.

## When a feature needs a migration

For each user-visible change, ask: after upgrade, would an existing record look wrong or incomplete until the user repeats an action?

- **Yes** — ship a one-time migration in the same release as the feature.
- **No** — new writes only. Record that in the batch notes and do not add a migrator.

Name the records, the gap, and the pass before writing the feature. A release that changes stored data or a device-local side effect of stored data is not ready without that answer.

## Where it runs

Hook `migrateIfNeeded` or `backfillIfNeeded` from `AppLaunchMaintenance`:

| Work | Tier |
|---|---|
| Local store correctness (shape, ownership, derived fields) | `performEssentialTier` |
| System frameworks, network, or a scan of the whole log | `performDeferredTier` |

Follow **`mainactor-responsibly`**: `Task.detached`, a background `ModelContext`, and no system-framework or CloudKit work on the main actor.

If the pass needs a permission, run only when that permission is already granted. Do not prompt from launch. If an API exists only on a newer OS, gate the pass and leave the stored records valid on older systems. Skip `GoDiveUnitTestHost` when the pass touches a system framework.

## Run once, and safely again

Copy `DiveBuddyLegacyMigration`: a completed key, return immediately when set, set it only after the pass finishes.

| Side effect | Flag |
|---|---|
| Stays on this device (library, files, local-only preferences) | `UserDefaults` on this device. Each device runs its own pass. |
| Lives in the synced log and should happen once per account | A synced preference |

If the pass can be killed mid-way, store a resume cursor and leave the completed flag unset. A second run must produce the same result as one finished run. Missing permission, a missing target, or a thrown error leaves the flag unset so the next launch can retry.

## Holding a feature

When a finished behavior is already in the tree but belongs in a later release, put one constant in `GoDiveReleaseFeatures` in front of that behavior and leave it off. The release that includes it flips the constant on.

What's-new bullets list only features whose switch is on. Do not key the switch off `MARKETING_VERSION`. A remote flag is for changing a build people already have.

## What's new

Each user-visible release can show a one-time sheet after the main shell is up (after the launch overlay and sign-in celebration). Do not present it during onboarding.

Keep the copy in the app, keyed by `MARKETING_VERSION`: a title and a few user-facing bullets. A version with no notes shows nothing.

Store the last marketing version the user dismissed in `UserDefaults` on this device.

| Launch | Behavior |
|---|---|
| Brand-new account, still in sign-up | Store the current marketing version. Do not show the sheet. |
| No stored version, and the main shell opens with no sign-up this launch | Existing install. Show every noted release through this version, oldest first. |
| Stored version matches the current marketing version | Do not show the sheet. |
| Stored version is an earlier noted release | Show each noted release after that one through this version. |
| Stored version has no notes entry | Show every noted release through this version. |
| Build number changes, marketing version does not | Do not show the sheet. |

On dismiss, including drag-to-dismiss, store the current marketing version. Compare the marketing version as an identifier. Do not sort dotted numbers. Skip `GoDiveUnitTestHost`.

## Version number

`MARKETING_VERSION` is `CFBundleShortVersionString`. `CURRENT_PROJECT_VERSION` is `CFBundleVersion`. Settings reads both through `SettingsPresentation.VersionFooter.appLine()` (`GoDive 0.1.1 (1)` while marketing is `0.1.1` and the build is `1`).

- Bump `MARKETING_VERSION` for a user-visible release (`0.1.1` → `0.1.2`).
- Bump `CURRENT_PROJECT_VERSION` for every upload of that version.
- Read the version from the bundle. Do not hardcode a stand-in label.

## Tests

Author tests for the migrator before calling the release ready:

- Empty data completes and sets the flag.
- A second call returns without writing again.
- Partial progress resumes.
- A missing permission or missing target does not set the completed flag.
- The unit-test host does not call system frameworks the pass would touch.

## Release checklist

- [ ] Each user-visible change is classified: migration in this release, or new writes only.
- [ ] The migrator is idempotent, off the main actor, and hooked from `AppLaunchMaintenance`.
- [ ] The completed flag matches the scope (this device vs the account).
- [ ] Tests cover empty, already-done, resume, and failure that must retry.
- [ ] Availability and permission gates match the feature.
- [ ] `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` match the build being uploaded.
- [ ] Settings footer reads the bundle version.
- [ ] The user guide mentions the new behavior on every page that already describes that screen.
- [ ] User-visible changes for this `MARKETING_VERSION` have what's-new bullets. A release with no user-visible changes has no notes entry.
- [ ] Features that wait for a later release are off in `GoDiveReleaseFeatures`. Notes do not mention them.
- [ ] Commit and push follow **`ship-workflow.mdc`** (changelog, preflight, then push).

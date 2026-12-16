import Foundation
import SwiftData
import os

/// One-time / idempotent store work after the production **`ModelContainer`** attaches — off the main actor so launch stays responsive.
enum AppLaunchMaintenance: Sendable {

    private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "LaunchMaintenance")

    static func runInBackground(container: ModelContainer) {
        GoDiveUserLocalPersistentHistoryPruner.startForegroundPurgeObserver(container: container)
        Task.detached(priority: .utility) {
            await performEssentialTier(container: container)
        }
        // Dive-sites JSON + Explore pin snapshot: defer until after Home chrome quiet window
        // so decode does not contend with Gate 2/3 SwiftData I/O. Explore still builds from
        // bundledReference() on demand if the user opens the tab earlier.
        Task.detached(priority: .utility) {
            let delay = AppLaunchPostOverlayPresentation.deferredDiveSitesPrewarmDelaySeconds
            try? await Task.sleep(for: .seconds(delay))
            DiveSiteReferenceCatalog.prewarmBundledReference()
            ExploreSiteScopeSessionCache.prewarmReferenceSnapshot()
        }
        Task.detached(priority: .utility) {
            let delay = AppLaunchPostOverlayPresentation.deferredMaintenanceDelaySeconds
            try? await Task.sleep(for: .seconds(delay))
            await performDeferredTier(container: container)
        }
        // PhotoKit prune / cloud-id backfill — after chrome + long quiet window (not the 2 s tier).
        DiveMediaPhotoKitLaunchMaintenance.schedule(container: container)
    }

    /// Fast, local correctness — dive numbers, migrations, bundled catalog seed.
    private static func performEssentialTier(container: ModelContainer) async {
        let essentialSignpost = AppPerformanceSignpost.begin(.launchEssentialMaintenance)
        defer { AppPerformanceSignpost.end(.launchEssentialMaintenance, signpostID: essentialSignpost) }

        let context = ModelContext(container)
        context.autosaveEnabled = true
        GoDiveUserLocalPersistentHistoryPruner.purgeOpenStoreHistory(container: container)
        do {
            try DiveActivityDiveNumbering.backfillMissingDiveNumbers(modelContext: context)
            try DiveBuddyLegacyMigration.migrateIfNeeded(modelContext: context)

            let seedSignpost = AppPerformanceSignpost.begin(.launchMarineLifeSeed)
            try MarineLifeCatalogSeeder.seedBundledCatalogIfNeeded(context: context)
            AppPerformanceSignpost.end(.launchMarineLifeSeed, signpostID: seedSignpost)

            try MarineLifeCommonNameNormalization.normalizeStoredCatalogIfNeeded(modelContext: context)
            try AppSwiftDataOwnershipBackfill.backfillIfNeeded(modelContext: context)
            try AppSwiftDataHybridRowMigration.migrateIfNeeded(modelContext: context)
            try ActivityFriendShareDefaultsMigration.captureMissingDefaults(modelContext: context)
        } catch {
            log.error("AppLaunchMaintenance essential tier failed: \(String(describing: error), privacy: .private)")
        }
    }

    /// Network, PhotoKit, and large backfills — deferred so the first frame after launch stays responsive.
    private static func performDeferredTier(container: ModelContainer) async {
        let context = ModelContext(container)
        context.autosaveEnabled = true
        do {
            _ = await CatalogCDNRefresh.refreshIfNeeded(modelContext: context)
            try CatalogPromotionSwap.applyStoredMarineLifePromotions(modelContext: context)
            try CatalogPromotionSwap.applyCurrentDiveSitePromotions(modelContext: context)
            try DiveActivityOpenDiveMapSiteBackfill.backfillIfNeeded(modelContext: context)
            try DiveProfileTrackBackfill.backfillIfNeeded(modelContext: context)
            try SnorkelSwimTrackBackfill.backfillIfNeeded(modelContext: context)
            GoDiveUserLocalPersistentHistoryPruner.purgeOpenStoreHistory(container: container)
            try UserDiveSiteDuplicateConsolidation.consolidateIfNeeded(modelContext: context)
            #if canImport(UIKit)
            await GoDiveMediaDiskMaintenance.reclaimEphemeralMediaCaches()
            await DiveMediaPreviewStorage.backfillMissingPreviews(modelContext: context)
            #endif
            // PhotoKit prune + cloud-id backfill: **`DiveMediaPhotoKitLaunchMaintenance`** (later).
            await AppSwiftDataDualStoreFactory.appendCloudKitAccountStatusDiagnostics()
            await syncFirebaseSocialProfileIfNeeded(modelContext: context)
        } catch {
            log.error("AppLaunchMaintenance deferred tier failed: \(String(describing: error), privacy: .private)")
        }
    }

    private static func syncFirebaseSocialProfileIfNeeded(modelContext: ModelContext) async {
        guard
            let profileID = AppLaunchSessionRestorePresentation.loadPersistedProfileID(),
            let profile = try? UserProfileStore.profile(id: profileID, modelContext: modelContext)
        else {
            return
        }
        let activities = (try? modelContext.fetch(FetchDescriptor<DiveActivity>()))?
            .filter { $0.ownerProfileID == profile.id } ?? []
        let totalDiveCount = DiveActivityDiveNumbering.numberedDiveCount(in: activities)
        _ = await GoDiveFirestoreUserProfileSync.syncIfAuthenticated(
            displayName: profile.displayName,
            appleUserIdentifier: profile.appleUserIdentifier,
            interests: GoDiveFirestoreUserProfileMapping.interests(
                doesScubaDiving: profile.doesScubaDiving,
                doesFreeDiving: profile.doesFreeDiving,
                doesSnorkeling: profile.doesSnorkeling
            ),
            totalDiveCount: totalDiveCount
        )
    }
}

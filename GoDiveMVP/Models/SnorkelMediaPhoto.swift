import Foundation
import SwiftData

@Model
final class SnorkelMediaPhoto {

    var id: UUID = UUID()
    var sortOrder: Int = 0
    var mediaKind: String = DiveMediaKind.image.rawValue
    var capturedAt: Date?
    var photosLocalIdentifier: String = ""
    var photosCloudIdentifier: String = ""
    var fishialConfirmedSpeciesName: String = ""
    /// Low-res JPEG poster for instant UI (**`DiveMediaPreviewPersistence`**); full asset still loads from Photos.
    var previewJPEGData: Data?
    /// Original poster's Firebase UID when this row points at their shared media. Empty for a Photos pointer.
    var sourceOwnerFirebaseUID: String = ""
    /// Original activity id (shared dive document id) for an adopted shared-media pointer.
    var sourceActivityID: String = ""
    /// Original media item id on the poster's activity.
    var sourceMediaID: String = ""
    /// Thumbnail URL on the original poster's shared media.
    var sourceThumbnailURL: String = ""
    /// Content URL on the original poster's shared media.
    var sourceContentURL: String = ""

    /// Denormalized for batch **`delete(model:where:)`**.
    var snorkelActivityID: UUID?

    @Relationship(inverse: \SnorkelActivity.mediaPhotosStorage)
    var snorkelActivity: SnorkelActivity?

    @Relationship
    var mediaBuddyTagsStorage: [DiveMediaBuddyTag]? = []
    @Transient
    var mediaBuddyTags: [DiveMediaBuddyTag] {
        get { mediaBuddyTagsStorage ?? [] }
        set { mediaBuddyTagsStorage = newValue }
    }

    @Relationship
    var marineLifeSightingsStorage: [SightingInstance]? = []
    @Transient
    var marineLifeSightings: [SightingInstance] {
        get { marineLifeSightingsStorage ?? [] }
        set { marineLifeSightingsStorage = newValue }
    }

    init(
        id: UUID = UUID(),
        sortOrder: Int = 0,
        mediaKind: DiveMediaKind = .image,
        capturedAt: Date? = nil,
        photosLocalIdentifier: String = "",
        photosCloudIdentifier: String = "",
        fishialConfirmedSpeciesName: String = "",
        previewJPEGData: Data? = nil,
        sourceOwnerFirebaseUID: String = "",
        sourceActivityID: String = "",
        sourceMediaID: String = "",
        sourceThumbnailURL: String = "",
        sourceContentURL: String = "",
        snorkelActivity: SnorkelActivity? = nil
    ) {
        self.id = id
        self.sortOrder = sortOrder
        self.mediaKind = mediaKind.rawValue
        self.capturedAt = capturedAt
        self.photosLocalIdentifier = photosLocalIdentifier
        self.photosCloudIdentifier = photosCloudIdentifier
        self.fishialConfirmedSpeciesName = fishialConfirmedSpeciesName
        self.previewJPEGData = previewJPEGData
        self.sourceOwnerFirebaseUID = sourceOwnerFirebaseUID
        self.sourceActivityID = sourceActivityID
        self.sourceMediaID = sourceMediaID
        self.sourceThumbnailURL = sourceThumbnailURL
        self.sourceContentURL = sourceContentURL
        self.snorkelActivityID = snorkelActivity?.id
        self.snorkelActivity = snorkelActivity
    }
}

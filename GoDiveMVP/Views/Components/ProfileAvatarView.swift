import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Shared accent ring for profile / buddy avatars (**`ProfileAvatarView`**, remote friend photos).
enum ProfileAvatarChrome {
    static func ringLineWidth(diameter: CGFloat) -> CGFloat {
        max(2, diameter / 24)
    }

    @ViewBuilder
    static func accentRingOverlay(diameter: CGFloat) -> some View {
        Circle()
            .strokeBorder(AppTheme.Colors.accentDeep, lineWidth: ringLineWidth(diameter: diameter))
    }
}

/// Circular profile image, optional initials placeholder, or default **person** icon.
struct ProfileAvatarView: View {
    enum PlaceholderBackground: Sendable {
        case surfaceElevated
        case translucentOnDarkBubble

        var color: Color {
            switch self {
            case .surfaceElevated:
                AppTheme.Colors.surfaceElevated
            case .translucentOnDarkBubble:
                Color.white.opacity(0.08)
            }
        }
    }

    let profilePhoto: Data?
    /// GoDive profile image URL. When this is a Firebase Storage URL, it is shown instead of **`profilePhoto`**.
    var photoURL: String? = nil
    var diameter: CGFloat
    var iconFont: Font = .title3
    /// When no image is available, show these initials instead of the person icon (buddy avatars).
    var placeholderInitials: String? = nil
    var placeholderBackground: PlaceholderBackground = .surfaceElevated

    #if canImport(UIKit)
    @State private var decodedImage: UIImage?
    @State private var remoteImage: UIImage?
    @State private var remoteLoadFailed = false
    #endif

    private var profilePhotoCacheKey: String {
        guard let profilePhoto else { return "nil" }
        return ProfileAvatarImageCachePresentation.cacheKey(for: profilePhoto)
    }

    private var remoteCacheKey: String? {
        GoDiveRemoteAvatarPresentation.cacheKey(for: photoURL ?? "")
    }

    private var loadToken: String {
        "\(remoteCacheKey ?? "")|\(profilePhotoCacheKey)"
    }

    var body: some View {
        Group {
            #if canImport(UIKit)
            if let displayedImage {
                Image(uiImage: displayedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
            #else
            placeholder
            #endif
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .overlay {
            ProfileAvatarChrome.accentRingOverlay(diameter: diameter)
        }
        #if canImport(UIKit)
        .task(id: loadToken) {
            await loadAvatarImage()
        }
        #endif
    }

    #if canImport(UIKit)
    private var displayedImage: UIImage? {
        if remoteCacheKey != nil, !remoteLoadFailed {
            return remoteImage ?? GoDiveRemoteAvatarImageCache.shared.cachedImage(for: photoURL)
        }
        return decodedImage
    }

    @MainActor
    private func loadAvatarImage() async {
        if remoteCacheKey != nil {
            remoteLoadFailed = false
            if let cached = GoDiveRemoteAvatarImageCache.shared.cachedImage(for: photoURL) {
                remoteImage = cached
                decodedImage = nil
                return
            }
            let allowsNetwork = AppNetworkConnectivityPresentation.allowsCloudMediaFetch(
                isConnected: AppNetworkConnectivitySnapshot.shared.allowsCloudMediaFetch
            )
            if let loaded = await GoDiveRemoteAvatarImageCache.shared.image(
                for: photoURL,
                allowsNetworkFetch: allowsNetwork
            ) {
                remoteImage = loaded
                decodedImage = nil
                return
            }
            remoteImage = nil
            remoteLoadFailed = true
            decodedImage = await ProfileAvatarImageCache.shared.image(for: profilePhoto)
            return
        }
        remoteImage = nil
        remoteLoadFailed = false
        decodedImage = await ProfileAvatarImageCache.shared.image(for: profilePhoto)
    }
    #endif

    @ViewBuilder
    private var placeholder: some View {
        if let placeholderInitials, !placeholderInitials.isEmpty {
            initialsPlaceholder(placeholderInitials)
        } else {
            personIconPlaceholder
        }
    }

    private var personIconPlaceholder: some View {
        Image(systemName: "person.circle.fill")
            .font(iconFont)
            .foregroundStyle(
                placeholderBackground == .translucentOnDarkBubble
                    ? Color.white.opacity(0.85)
                    : AppTheme.Colors.accent
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(placeholderBackground.color)
    }

    private func initialsPlaceholder(_ initials: String) -> some View {
        Text(initials)
            .font(.system(size: diameter * 0.36, weight: .semibold, design: .rounded))
            .foregroundStyle(
                placeholderBackground == .translucentOnDarkBubble
                    ? Color.white.opacity(0.85)
                    : AppTheme.Colors.accent
            )
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(placeholderBackground.color)
            .accessibilityHidden(true)
    }
}

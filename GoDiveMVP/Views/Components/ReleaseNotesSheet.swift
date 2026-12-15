import SwiftUI

struct ReleaseNotesSheet: View {
    let page: ReleaseNotesPresentationPage
    var onContinue: () -> Void

    var body: some View {
        VStack(spacing: AppTheme.Spacing.lg) {
            if page.releases.count <= 1, let notes = page.releases.first {
                singleRelease(notes)
            } else {
                stackedReleases
            }
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            AppTheme.Colors.screenBackgroundGradient
                .ignoresSafeArea()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Continue", action: onContinue)
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.Colors.accentDeep)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, AppTheme.Spacing.lg)
                .padding(.top, AppTheme.Spacing.sm)
                .padding(.bottom, AppTheme.Spacing.md)
                .accessibilityIdentifier("ReleaseNotes.Continue")
        }
        .accessibilityIdentifier("ReleaseNotes.Sheet")
    }

    private func singleRelease(_ notes: ReleaseNotes) -> some View {
        VStack(spacing: AppTheme.Spacing.lg) {
            Spacer(minLength: AppTheme.Spacing.lg)
            header(title: notes.title, version: notes.version)
            featureList(notes.features)
            Spacer(minLength: 0)
        }
    }

    private var stackedReleases: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
                header(title: page.releases.first?.title ?? "What's new", version: nil)
                ForEach(page.releases) { notes in
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                        Text(verbatim: notes.version)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .accessibilityLabel(Text(verbatim: "Version \(notes.version)"))
                            .accessibilityIdentifier("ReleaseNotes.Version")
                        featureList(notes.features)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func header(title: String, version: String?) -> some View {
        VStack(spacing: AppTheme.Spacing.md) {
            GoDiveLogoPinPresentation.image
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)

            Text(verbatim: title)
                .font(AppTheme.Typography.headerPageTitle.weight(.bold))
                .foregroundStyle(AppTheme.Colors.primaryText)
                .multilineTextAlignment(.center)

            if let version {
                Text(verbatim: version)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .accessibilityLabel(Text(verbatim: "Version \(version)"))
                    .accessibilityIdentifier("ReleaseNotes.Version")
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func featureList(_ features: [ReleaseNoteFeature]) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            ForEach(features) { feature in
                featureLine(feature)
                    .foregroundStyle(AppTheme.Colors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("ReleaseNotes.Feature")
            }
        }
    }

    private func featureLine(_ feature: ReleaseNoteFeature) -> Text {
        var name = AttributedString(feature.name)
        name.font = .body.bold()
        var separator = AttributedString(": ")
        separator.font = .body
        var detail = AttributedString(feature.detail)
        detail.font = .body
        return Text(name + separator + detail)
    }
}

extension View {
    /// Full-screen what's-new page. System `.large` edge-attaches on iOS 26; opaque app background instead of frosted sheet chrome.
    func releaseNotesFullScreenPresentation() -> some View {
        presentationDetents([.large])
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(0)
            .presentationBackground {
                AppTheme.Colors.screenBackgroundGradient
                    .ignoresSafeArea()
            }
    }
}

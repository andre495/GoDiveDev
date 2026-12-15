import SwiftUI

struct ReleaseNotesSheet: View {
    let notes: ReleaseNotes
    var onContinue: () -> Void

    var body: some View {
        VStack(spacing: AppTheme.Spacing.lg) {
            Spacer(minLength: AppTheme.Spacing.lg)

            VStack(spacing: AppTheme.Spacing.md) {
                GoDiveLogoPinPresentation.image
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .accessibilityHidden(true)

                Text(verbatim: notes.title)
                    .font(AppTheme.Typography.headerPageTitle.weight(.bold))
                    .foregroundStyle(AppTheme.Colors.primaryText)
                    .multilineTextAlignment(.center)

                Text(verbatim: notes.version)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .accessibilityLabel(Text(verbatim: "Version \(notes.version)"))
                    .accessibilityIdentifier("ReleaseNotes.Version")
            }
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                ForEach(notes.features) { feature in
                    featureLine(feature)
                        .foregroundStyle(AppTheme.Colors.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("ReleaseNotes.Feature")
                }
            }

            Spacer(minLength: 0)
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

import SwiftUI

struct ReleaseNotesSheet: View {
    let notes: ReleaseNotes
    var onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            Text(notes.title)
                .font(AppTheme.Typography.headerPageTitle)
                .foregroundStyle(AppTheme.Colors.primaryText)
            ForEach(notes.bullets, id: \.self) { bullet in
                Text(bullet)
                    .font(.body)
                    .foregroundStyle(AppTheme.Colors.primaryText)
            }
            Spacer(minLength: 0)
            Button("Continue", action: onContinue)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("ReleaseNotes.Continue")
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
        .padding(.bottom, AppTheme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("ReleaseNotes.Sheet")
    }
}

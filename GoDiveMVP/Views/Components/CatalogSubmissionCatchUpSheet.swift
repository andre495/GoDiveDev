import SwiftUI

/// One-time picker for custom sites and species already saved on this iPhone.
struct CatalogSubmissionCatchUpSheet: View {
    let page: CatalogSubmissionCatchUp.Page
    var onDismiss: () -> Void

    @State private var selection: Set<String> = []

    private var selectAllIsOn: Bool {
        CatalogSubmissionCatchUp.isSelectAllOn(selection: selection, items: page.items)
    }

    private var canSelectAll: Bool {
        !CatalogSubmissionCatchUp.selectableIDs(in: page.items).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            Text("Submit to GoDive")
                .font(AppTheme.Typography.headerPageTitle.weight(.bold))
                .foregroundStyle(AppTheme.Colors.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppTheme.Spacing.lg)

            Text("These sites and species are only on this iPhone. Select any you want GoDive to review for the catalog.")
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AppTheme.Spacing.lg)

            List {
                Button(action: toggleSelectAll) {
                    rowLabel(
                        title: "Select all",
                        subtitle: canSelectAll ? "Sites and species that can be emailed" : "None of these can be emailed yet",
                        isOn: selectAllIsOn
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canSelectAll)
                .accessibilityIdentifier("CatalogSubmissionCatchUp.SelectAll")

                ForEach(page.items) { item in
                    Button {
                        selection = CatalogSubmissionCatchUp.selectionAfterToggle(
                            selection: selection,
                            id: item.id,
                            items: page.items
                        )
                    } label: {
                        rowLabel(title: item.title, subtitle: item.subtitle, isOn: selection.contains(item.id))
                    }
                    .buttonStyle(.plain)
                    .disabled(!item.canSubmit)
                    .accessibilityIdentifier("CatalogSubmissionCatchUp.Row.\(item.id)")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .padding(.top, AppTheme.Spacing.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            AppTheme.Colors.screenBackgroundGradient
                .ignoresSafeArea(edges: .all)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.primaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier("CatalogSubmissionCatchUp.Dismiss")
                Spacer()
            }
            .padding(.horizontal, AppTheme.Spacing.sm)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: submit) {
                Text("Submit to GoDive")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.Colors.accentDeep)
            .controlSize(.large)
            .disabled(CatalogSubmissionCatchUp.batchMessage(selectedIDs: selection, items: page.items) == nil)
            .padding(.horizontal, AppTheme.Spacing.lg)
            .padding(.top, AppTheme.Spacing.sm)
            .padding(.bottom, AppTheme.Spacing.md)
            .accessibilityIdentifier("CatalogSubmissionCatchUp.Submit")
        }
        .accessibilityIdentifier("CatalogSubmissionCatchUp.Sheet")
    }

    private func toggleSelectAll() {
        selection = CatalogSubmissionCatchUp.selectionAfterSelectAllToggle(
            selection: selection,
            items: page.items
        )
    }

    private func submit() {
        guard let message = CatalogSubmissionCatchUp.batchMessage(
            selectedIDs: selection,
            items: page.items
        ) else { return }
        GoDiveMailComposePresentation.present(message, reportingSend: { didSend in
            if didSend {
                onDismiss()
            }
        })
    }

    private func rowLabel(title: String, subtitle: String, isOn: Bool) -> some View {
        HStack(alignment: .center, spacing: AppTheme.Spacing.md) {
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isOn ? AppTheme.Colors.accent : AppTheme.Colors.secondaryText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(AppTheme.Colors.primaryText)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

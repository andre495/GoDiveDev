import SwiftUI

/// One-time picker for custom sites and species already saved on this iPhone.
/// Blue overview-panel sheet: search-result rows, Cancel, and a glass Submit.
struct CatalogSubmissionCatchUpSheet: View {
    let page: CatalogSubmissionCatchUp.Page
    var onDismiss: () -> Void

    @State private var selection: Set<String> = []
    @State private var submittedIDs: Set<String> = []
    @State private var isSubmitting = false
    @State private var submitError: String?

    private var selectAllIsOn: Bool {
        CatalogSubmissionCatchUp.isSelectAllOn(selection: selection, items: page.items)
    }

    private var canSelectAll: Bool {
        !CatalogSubmissionCatchUp.selectableIDs(in: page.items).isEmpty
    }

    private var separatorForeground: Color {
        AppTheme.Colors.textPrimary.opacity(GlobalSearchResultListRowLayout.separatorOpacity)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                Text("These sites and species are only on this iPhone. Select any you want GoDive to review for the catalog.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AppTheme.Spacing.lg)

                if let submitError {
                    Text(verbatim: submitError)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, AppTheme.Spacing.lg)
                }

                List {
                    Button(action: toggleSelectAll) {
                        selectionRow(
                            title: "Select all",
                            subtitle: canSelectAll
                                ? "Sites and species that can be submitted"
                                : "None of these can be submitted yet",
                            systemName: "checklist",
                            isOn: selectAllIsOn
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSelectAll || isSubmitting)
                    .opacity(canSelectAll ? 1 : 0.45)
                    .accessibilityIdentifier("CatalogSubmissionCatchUp.SelectAll")
                    .catalogSubmissionCatchUpListRow()

                    ForEach(page.items) { item in
                        Button {
                            selection = CatalogSubmissionCatchUp.selectionAfterToggle(
                                selection: selection,
                                id: item.id,
                                items: page.items
                            )
                        } label: {
                            selectionRow(
                                title: item.title,
                                subtitle: item.subtitle,
                                systemName: CatalogSubmissionCatchUpSheet.symbolName(for: item.kind),
                                isOn: selection.contains(item.id)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!item.canSubmit || isSubmitting)
                        .opacity(item.canSubmit ? 1 : 0.45)
                        .accessibilityIdentifier("CatalogSubmissionCatchUp.Row.\(item.id)")
                        .catalogSubmissionCatchUpListRow()
                    }
                }
                .listStyle(.plain)
                .listSectionSpacing(0)
                .listRowSpacing(0)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("For review")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: onDismiss,
                        accessibilityIdentifier: "CatalogSubmissionCatchUp.Dismiss"
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: submit,
                        accessibilityIdentifier: "CatalogSubmissionCatchUp.Submit",
                        title: isSubmitting ? "Submitting…" : "Submit",
                        isEnabled: !isSubmitting && hasPendingSelection
                    )
                }
            }
        }
        .diveActivityOverviewPanelModalSheetPresentation()
        .accessibilityIdentifier("CatalogSubmissionCatchUp.Sheet")
    }

    private func toggleSelectAll() {
        selection = CatalogSubmissionCatchUp.selectionAfterSelectAllToggle(
            selection: selection,
            items: page.items
        )
    }

    private var hasPendingSelection: Bool {
        page.items.contains { item in
            selection.contains(item.id) && item.canSubmit && !submittedIDs.contains(item.id)
        }
    }

    private func submit() {
        let pending = page.items.filter { item in
            selection.contains(item.id) && item.canSubmit && !submittedIDs.contains(item.id)
        }
        guard !pending.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        submitError = nil
        Task {
            var failure: String?
            for item in pending {
                guard let message = item.message else { continue }
                do {
                    try await GoDiveCatalogSubmissionUpload.deliver(message)
                    submittedIDs.insert(item.id)
                } catch {
                    failure = GoDiveCatalogSubmissionUpload.userMessage(for: error)
                    break
                }
            }
            isSubmitting = false
            if let failure {
                submitError = failure
            } else {
                onDismiss()
            }
        }
    }

    private func selectionRow(
        title: String,
        subtitle: String,
        systemName: String,
        isOn: Bool
    ) -> some View {
        GlobalSearchResultListRow(
            title: title,
            subtitle: subtitle,
            titleForeground: AppTheme.Colors.textPrimary,
            subtitleForeground: AppTheme.Colors.secondaryText,
            separatorForeground: separatorForeground,
            trailingSymbolName: TaggingSheetSelectionPresentation.selectionSystemName(isSelected: isOn),
            trailingSymbolIsActive: isOn
        ) {
            leadingSymbol(systemName)
        }
    }

    private func leadingSymbol(_ systemName: String) -> some View {
        RoundedRectangle(
            cornerRadius: GlobalSearchResultListRowLayout.artworkCornerRadius,
            style: .continuous
        )
        .fill(AppTheme.Colors.textPrimary.opacity(0.08))
        .overlay {
            Image(systemName: systemName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary.opacity(0.85))
        }
        .accessibilityHidden(true)
    }

    private static func symbolName(for kind: CatalogSubmissionCatchUp.Kind) -> String {
        switch kind {
        case .marineLife: "fish.fill"
        case .diveSite: "mappin.and.ellipse"
        }
    }
}

private extension View {
    func catalogSubmissionCatchUpListRow() -> some View {
        listRowSeparator(.hidden)
            .listSectionSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(
                EdgeInsets(
                    top: 0,
                    leading: AppTheme.Spacing.lg,
                    bottom: 0,
                    trailing: AppTheme.Spacing.lg
                )
            )
    }
}

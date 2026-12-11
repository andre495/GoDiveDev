import SwiftUI

/// Three web image suggestions for the equipment named on the add / edit form.
struct EquipmentImageLookupSheet: View {
    let manufacturer: String
    let model: String
    let gearType: EquipmentGearType
    var onPick: (Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading
    @State private var attempt = 0
    @State private var savingID: String?
    @State private var pickFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
                    phaseContent
                }
                .padding(.horizontal, AppTheme.Spacing.lg)
                .padding(.bottom, AppTheme.Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Lookup image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: EquipmentImageLookup.cancelAccessibilityIdentifier
                    )
                    .disabled(savingID != nil)
                }
            }
        }
        .accessibilityIdentifier(EquipmentImageLookup.sheetAccessibilityIdentifier)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)
        .appSheetPresentationChrome()
        .interactiveDismissDisabled(savingID != nil)
        .task(id: attempt) {
            await load()
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch phase {
        case .loading:
            HStack(spacing: AppTheme.Spacing.md) {
                ProgressView()
                Text("Searching the web…")
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, AppTheme.Spacing.lg)
        case .empty:
            statusBlock(
                message: "No images found for this gear.",
                retryTitle: "Try again"
            )
        case .failed:
            statusBlock(
                message: "Couldn't look up images. Try again.",
                retryTitle: "Try again"
            )
        case .ready(let results):
            ForEach(Array(results.enumerated()), id: \.element.id) { index, candidate in
                resultButton(candidate, index: index)
            }
            if pickFailed {
                Text("Couldn't save that image. Try another.")
                    .font(.footnote)
                    .foregroundStyle(Color.red)
            }
        }
    }

    private func statusBlock(message: String, retryTitle: String) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            Text(message)
                .foregroundStyle(AppTheme.Colors.textPrimary)
            Button(retryTitle) {
                attempt += 1
            }
            .disabled(savingID != nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, AppTheme.Spacing.md)
    }

    private func resultButton(_ candidate: EquipmentImageLookupCandidate, index: Int) -> some View {
        Button {
            Task { await pick(candidate) }
        } label: {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                thumbnail(candidate.thumbnailURL)
                HStack {
                    Text(verbatim: candidate.title)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    Spacer(minLength: AppTheme.Spacing.sm)
                    if savingID == candidate.id {
                        ProgressView()
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(savingID != nil)
        .accessibilityLabel(candidate.title)
        .accessibilityIdentifier(EquipmentImageLookup.resultAccessibilityIdentifier(index: index))
    }

    @ViewBuilder
    private func thumbnail(_ url: URL) -> some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            case .failure:
                Image(systemName: "photo")
                    .font(.title)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            default:
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 160)
        .background(AppTheme.Colors.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func load() async {
        phase = .loading
        pickFailed = false
        guard let query = EquipmentImageLookup.searchQuery(
            manufacturer: manufacturer,
            model: model,
            gearType: gearType
        ) else {
            phase = .failed
            return
        }
        do {
            let results = try await EquipmentImageLookup.liveCandidates(matching: query)
            guard !Task.isCancelled else { return }
            phase = results.isEmpty ? .empty : .ready(results)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed
        }
    }

    private func pick(_ candidate: EquipmentImageLookupCandidate) async {
        guard savingID == nil else { return }
        savingID = candidate.id
        pickFailed = false
        do {
            let data = try await EquipmentImageLookup.liveLocalJPEGData(from: candidate.imageURL)
            guard !Task.isCancelled else { return }
            onPick(data)
            dismiss()
        } catch {
            guard !Task.isCancelled else { return }
            pickFailed = true
            savingID = nil
        }
    }
}

private extension EquipmentImageLookupSheet {
    enum Phase {
        case loading
        case empty
        case failed
        case ready([EquipmentImageLookupCandidate])
    }
}

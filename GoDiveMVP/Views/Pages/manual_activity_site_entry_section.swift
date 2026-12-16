import SwiftUI

enum ManualActivitySiteField: Hashable {
    case siteName
    case region
    case bodyOfWater
    case latitude
    case longitude

    /// Decimal pad has no return key. Text keyboards use the keyboard check instead of a Done bar.
    var keepsKeyboardDoneAccessory: Bool {
        switch self {
        case .latitude, .longitude:
            return true
        case .siteName, .region, .bodyOfWater:
            return false
        }
    }
}

/// Catalog name field, suggestions, and create-site form shared by manual dive and snorkel entry.
struct ManualActivitySiteEntrySection: View {
    var accessibilityPrefix: String
    var footerText: String
    var sectionTitle: String = "Site"
    var nameFieldPrompt: String = "Site name"
    var catalogSites: [ManualSnorkelCatalogSite]

    @Binding var siteQuery: String
    @Binding var selectedSiteID: UUID?
    @Binding var isCreatingNewSite: Bool
    @Binding var savedNewSiteDraft: DiveSiteFormDraft?
    @Binding var newSiteDraft: DiveSiteFormDraft
    @Binding var showsCountryPicker: Bool
    var focusedField: FocusState<ManualActivitySiteField?>.Binding

    @State private var submitToGoDive = false
    @State private var submissionAttachment: GoDiveCatalogSubmission.Attachment?
    @State private var submissionError: String?

    private var selectedCatalogSite: ManualSnorkelCatalogSite? {
        guard let selectedSiteID else { return nil }
        return catalogSites.first { $0.id == selectedSiteID }
    }

    private var siteSuggestions: [ManualSnorkelCatalogSite] {
        if let selectedCatalogSite,
           ManualSnorkelSiteMatching.queryMatchesSelectedSite(siteQuery, site: selectedCatalogSite) {
            return []
        }
        return ManualSnorkelSiteMatching.matching(query: siteQuery, sites: catalogSites)
    }

    private var selectedSiteMatchesQuery: Bool {
        guard let selectedCatalogSite else { return false }
        return ManualSnorkelSiteMatching.queryMatchesSelectedSite(siteQuery, site: selectedCatalogSite)
    }

    private var showsCreateSitePrompt: Bool {
        ManualSnorkelSiteMatching.showsCreateSitePrompt(
            query: siteQuery,
            suggestionCount: siteSuggestions.count,
            selectedSiteMatchesQuery: selectedSiteMatchesQuery
        )
    }

    private var showsNewSiteFields: Bool {
        isCreatingNewSite && showsCreateSitePrompt && savedNewSiteDraft == nil
    }

    private var showsCreateSiteButton: Bool {
        showsCreateSitePrompt && !isCreatingNewSite && savedNewSiteDraft == nil
    }

    private var showsSavedNewSite: Bool {
        guard let savedNewSiteDraft else { return false }
        return showsSavedSite(savedNewSiteDraft, query: siteQuery)
    }

    private var mapPreviewSite: ManualSnorkelCatalogSite? {
        guard !showsNewSiteFields else { return nil }
        guard ManualSnorkelSiteMatching.showsMapPreview(for: selectedCatalogSite) else { return nil }
        return selectedCatalogSite
    }

    private var selectedCountryOption: DiveSiteSelectableCountry? {
        let name = DiveSiteCountryPresentation.canonicalDisplayName(for: newSiteDraft.country)
        guard !name.isEmpty else { return nil }
        let code = DiveSiteCountryPresentation.isoRegionCode(forCountryName: name) ?? ""
        return DiveSiteSelectableCountry(
            name: name,
            isoRegionCode: code,
            flagEmoji: DiveSiteCountryPresentation.flagEmoji(forCountryName: name)
        )
    }

    var body: some View {
        Group {
            siteFieldsSection
            if showsNewSiteFields {
                CatalogSubmissionSection(
                    kind: .diveSite,
                    isOn: $submitToGoDive,
                    isReady: newSiteSubmissionReady,
                    attachment: $submissionAttachment
                )
                Section {
                    Button(action: saveNewSite) {
                        Text(ManualSnorkelSiteMatching.saveSiteButtonTitle)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(AppTheme.Colors.accent)
                    .disabled(!canCommitNewSite)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("\(accessibilityPrefix).SaveSite")
                }
            }
        }
        .alert("Saved on this iPhone", isPresented: submissionErrorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(submissionError ?? "GoDive could not receive this submission.")
        }
    }

    private var submissionErrorBinding: Binding<Bool> {
        Binding(
            get: { submissionError != nil },
            set: { if !$0 { submissionError = nil } }
        )
    }

    private var siteFieldsSection: some View {
        Section {
            TextField(nameFieldPrompt, text: $siteQuery)
                .focused(focusedField, equals: .siteName)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .onSubmit { focusedField.wrappedValue = nil }
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("\(accessibilityPrefix).SiteName")
                .onChange(of: siteQuery) { _, newValue in
                    if let selectedCatalogSite,
                       !ManualSnorkelSiteMatching.queryMatchesSelectedSite(newValue, site: selectedCatalogSite) {
                        selectedSiteID = nil
                    }
                    if let savedNewSiteDraft,
                       !showsSavedSite(savedNewSiteDraft, query: newValue) {
                        self.savedNewSiteDraft = nil
                    }
                }

            ForEach(siteSuggestions) { site in
                Button {
                    choose(site)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(site.siteName)
                            .foregroundStyle(AppTheme.Colors.textPrimary)
                        if !site.placeLine.isEmpty {
                            Text(site.placeLine)
                                .font(.footnote)
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("\(accessibilityPrefix).SiteSuggestion.\(site.id.uuidString)")
            }

            if showsCreateSiteButton {
                Button {
                    isCreatingNewSite = true
                    savedNewSiteDraft = nil
                    selectedSiteID = nil
                    focusedField.wrappedValue = nil
                } label: {
                    Text(ManualSnorkelSiteMatching.createSitePrompt)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(AppTheme.Colors.accent)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("\(accessibilityPrefix).CreateSite")
            }

            if showsSavedNewSite {
                Label("Site saved", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.tabSelected)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("\(accessibilityPrefix).SiteSaved")
            }

            if showsNewSiteFields {
                Button {
                    focusedField.wrappedValue = nil
                    showsCountryPicker = true
                } label: {
                    HStack(spacing: AppTheme.Spacing.sm) {
                        Text("Country")
                            .foregroundStyle(AppTheme.Colors.textPrimary)
                        Spacer(minLength: AppTheme.Spacing.sm)
                        if let country = selectedCountryOption {
                            if let flag = country.flagEmoji, !flag.isEmpty {
                                Text(flag)
                                    .accessibilityHidden(true)
                            }
                            Text(country.name)
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                                .lineLimit(1)
                        } else {
                            Text(DiveSiteFormPresentation.countryPlaceholder)
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.tabUnselected)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("\(accessibilityPrefix).NewSite.Country")

                TextField("Region", text: $newSiteDraft.region)
                    .focused(focusedField, equals: .region)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit { focusedField.wrappedValue = nil }
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("\(accessibilityPrefix).NewSite.Region")

                TextField("Body of water", text: $newSiteDraft.bodyOfWater)
                    .focused(focusedField, equals: .bodyOfWater)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit { focusedField.wrappedValue = nil }
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("\(accessibilityPrefix).NewSite.BodyOfWater")

                Picker("Water type", selection: $newSiteDraft.waterType) {
                    ForEach(DiveWaterType.allCases) { type in
                        Text(type.displayTitle).tag(type)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("\(accessibilityPrefix).NewSite.WaterType")

                DiveSiteCoordinatePickerMapView(
                    latitudeText: $newSiteDraft.latitudeText,
                    longitudeText: $newSiteDraft.longitudeText
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("\(accessibilityPrefix).NewSite.Map")

                TextField("Latitude", text: $newSiteDraft.latitudeText)
                    .focused(focusedField, equals: .latitude)
                    .keyboardType(.decimalPad)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("\(accessibilityPrefix).NewSite.Latitude")

                TextField("Longitude", text: $newSiteDraft.longitudeText)
                    .focused(focusedField, equals: .longitude)
                    .keyboardType(.decimalPad)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("\(accessibilityPrefix).NewSite.Longitude")
            }

            if let mapPreviewSite {
                DiveLocationMapView(
                    coordinate: mapPreviewSite.coordinate,
                    layoutHeight: Self.mapPreviewHeight,
                    sheetHeightFraction: DiveActivityOverviewPanelMetrics.referenceLargeHeightFraction,
                    isUserInteractionEnabled: false
                )
                .frame(height: Self.mapPreviewHeight)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Sheet.cornerRadius, style: .continuous))
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Map preview")
                .accessibilityIdentifier("\(accessibilityPrefix).SiteMapPreview")
            }
        } header: {
            Text(sectionTitle)
        } footer: {
            Text(footerText)
        }
    }

    private var resolvedNewSiteDraft: DiveSiteFormDraft? {
        guard case .newSite(let draft) = ManualSnorkelSiteMatching.newSiteSelection(
            query: siteQuery,
            draft: newSiteDraft
        ) else { return nil }
        return draft
    }

    private var newSiteSubmissionReady: Bool {
        guard let draft = resolvedNewSiteDraft else { return false }
        return GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft)
    }

    private var canCommitNewSite: Bool {
        guard ManualSnorkelSiteMatching.canSaveNewSite(query: siteQuery) else { return false }
        guard submitToGoDive else { return true }
        return GoDiveCatalogSubmissionUpload.allowsSubmit(isReady: newSiteSubmissionReady)
    }

    private func choose(_ site: ManualSnorkelCatalogSite) {
        selectedSiteID = site.id
        siteQuery = site.siteName
        isCreatingNewSite = false
        savedNewSiteDraft = nil
        submitToGoDive = false
        submissionAttachment = nil
        focusedField.wrappedValue = nil
    }

    private func saveNewSite() {
        focusedField.wrappedValue = nil
        guard var draft = resolvedNewSiteDraft else { return }
        guard canCommitNewSite else { return }
        let submission: GoDiveCatalogSubmission.Message?
        if submitToGoDive {
            let siteID = draft.catalogSubmissionSiteID ?? UUID()
            draft.catalogSubmissionSiteID = siteID
            submission = GoDiveCatalogSubmission.diveSiteMessage(
                draft: draft,
                attachment: submissionAttachment,
                reference: siteID.uuidString
            )
        } else {
            submission = nil
        }
        guard !submitToGoDive || submission != nil else { return }
        savedNewSiteDraft = draft
        isCreatingNewSite = false
        selectedSiteID = nil
        submitToGoDive = false
        submissionAttachment = nil
        GoDiveCatalogSubmissionDelivery.deliverAfterSave(submission) {} onFailure: { message in
            submissionError = message
        }
    }

    private func showsSavedSite(_ draft: DiveSiteFormDraft, query: String) -> Bool {
        guard case .newSite(let resolved) = ManualSnorkelSiteMatching.newSiteSelection(
            query: query,
            draft: draft
        ) else { return false }
        return resolved.siteName.compare(
            draft.siteName,
            options: [.caseInsensitive, .diacriticInsensitive]
        ) == .orderedSame
    }

    private static let mapPreviewHeight: CGFloat = 180
}

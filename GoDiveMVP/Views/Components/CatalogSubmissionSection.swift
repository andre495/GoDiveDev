import PhotosUI
import SwiftUI

/// Opt-in “Submit to GoDive” section for species and dive-site forms.
struct CatalogSubmissionSection: View {
    let kind: GoDiveCatalogSubmission.Kind
    @Binding var isOn: Bool
    var isReady: Bool
    @Binding var attachment: GoDiveCatalogSubmission.Attachment?
    var clearsListRowBackgrounds: Bool = true

    @State private var pickerItem: PhotosPickerItem?
    @State private var isLoadingAttachment = false
    @State private var attachmentError: String?

    var body: some View {
        Section {
            Group {
                Toggle(isOn: $isOn) {
                    Text("Submit to GoDive")
                }
                .accessibilityIdentifier(toggleIdentifier)
                .modifier(CatalogSubmissionRowBackground(clears: clearsListRowBackgrounds))

                if isOn {
                    PhotosPicker(
                        selection: $pickerItem,
                        matching: .any(of: [.images, .videos])
                    ) {
                        Label(
                            attachment == nil ? "Add photo or video" : "Replace photo or video",
                            systemImage: "paperclip"
                        )
                    }
                    .disabled(isLoadingAttachment)
                    .accessibilityIdentifier("CatalogSubmission.Attachment")
                    .modifier(CatalogSubmissionRowBackground(clears: clearsListRowBackgrounds))
                    .onChange(of: pickerItem) { _, newItem in
                        guard let newItem else { return }
                        loadAttachment(from: newItem)
                    }

                    if isLoadingAttachment {
                        ProgressView("Preparing photo or video")
                            .modifier(CatalogSubmissionRowBackground(clears: clearsListRowBackgrounds))
                    }

                    if let attachment {
                        HStack {
                            Text(verbatim: attachment.kind == .image ? "Photo attached" : "Video attached")
                                .foregroundStyle(AppTheme.Colors.textPrimary)
                            Spacer(minLength: AppTheme.Spacing.sm)
                            Button("Remove") {
                                self.attachment = nil
                                attachmentError = nil
                            }
                            .accessibilityIdentifier("CatalogSubmission.RemoveAttachment")
                        }
                        .modifier(CatalogSubmissionRowBackground(clears: clearsListRowBackgrounds))
                    }

                    if let attachmentError {
                        Text(verbatim: attachmentError)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .modifier(CatalogSubmissionRowBackground(clears: clearsListRowBackgrounds))
                    }
                }
            }
        } header: {
            Text("GoDive catalog")
        } footer: {
            Text(verbatim: GoDiveCatalogSubmission.footnote(
                kind: kind,
                isOn: isOn,
                isReady: isReady,
                canReachGoDive: GoDiveCatalogSubmissionUpload.isSignedIn
            ))
        }
    }

    private var toggleIdentifier: String {
        switch kind {
        case .marineLife:
            GoDiveCatalogSubmission.marineLifeToggleIdentifier
        case .diveSite:
            GoDiveCatalogSubmission.diveSiteToggleIdentifier
        }
    }

    private func loadAttachment(from item: PhotosPickerItem) {
        attachmentError = nil
        isLoadingAttachment = true
        Task {
            defer {
                isLoadingAttachment = false
                pickerItem = nil
            }
            do {
                guard let picked = try await item.loadTransferable(type: CatalogSubmissionPickedFile.self) else {
                    attachment = nil
                    attachmentError = GoDiveCatalogSubmission.unreadableAttachmentMessage
                    return
                }
                guard isOn else { return }
                attachment = picked.attachment
            } catch let error as GoDiveCatalogSubmission.AttachmentError {
                attachment = nil
                switch error {
                case .tooLarge:
                    attachmentError = GoDiveCatalogSubmission.attachmentTooLargeMessage
                case .unreadable:
                    attachmentError = GoDiveCatalogSubmission.unreadableAttachmentMessage
                }
            } catch {
                attachment = nil
                attachmentError = GoDiveCatalogSubmission.unreadableAttachmentMessage
            }
        }
    }
}

private struct CatalogSubmissionRowBackground: ViewModifier {
    let clears: Bool

    func body(content: Content) -> some View {
        if clears {
            content.listRowBackground(Color.clear)
        } else {
            content
        }
    }
}

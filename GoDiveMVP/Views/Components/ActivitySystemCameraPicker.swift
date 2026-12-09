import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Whether this device can present the system camera (`UIImagePickerController` camera source).
enum ActivitySystemCameraAvailability {
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }
}

/// System camera (`UIImagePickerController`) for a photo or video. Copies the capture to a temp file
/// before returning so Photos can save it after the picker dismisses.
struct ActivitySystemCameraPicker: UIViewControllerRepresentable {
    var onCapture: (ActivityCameraCapture) -> Void
    var onCancel: () -> Void
    var onFailure: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        picker.videoQuality = .typeHigh
        let available = UIImagePickerController.availableMediaTypes(for: .camera) ?? []
        let usable = available.filter {
            ActivityMediaAddMenuPresentation.captureKind(forMediaTypeIdentifier: $0) != nil
        }
        picker.mediaTypes = usable.isEmpty ? [UTType.image.identifier] : usable
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel, onFailure: onFailure)
    }

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (ActivityCameraCapture) -> Void
        let onCancel: () -> Void
        let onFailure: () -> Void

        init(
            onCapture: @escaping (ActivityCameraCapture) -> Void,
            onCancel: @escaping () -> Void,
            onFailure: @escaping () -> Void
        ) {
            self.onCapture = onCapture
            self.onCancel = onCancel
            self.onFailure = onFailure
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let capturedAt = Date()
            let typeIdentifier = info[.mediaType] as? String
            switch ActivityMediaAddMenuPresentation.captureKind(forMediaTypeIdentifier: typeIdentifier) {
            case .video:
                guard let source = info[.mediaURL] as? URL else {
                    onFailure()
                    return
                }
                let destination = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension("mov")
                Task { @MainActor in
                    let copied = await Task.detached {
                        do {
                            try FileManager.default.copyItem(at: source, to: destination)
                            return true
                        } catch {
                            return false
                        }
                    }.value
                    if copied {
                        onCapture(
                            ActivityCameraCapture(kind: .video, fileURL: destination, capturedAt: capturedAt)
                        )
                    } else {
                        onFailure()
                    }
                }
            case .photo:
                guard let image = info[.originalImage] as? UIImage,
                      let data = image.jpegData(compressionQuality: 0.92) else {
                    onFailure()
                    return
                }
                let destination = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension("jpg")
                do {
                    try data.write(to: destination, options: .atomic)
                    onCapture(
                        ActivityCameraCapture(kind: .photo, fileURL: destination, capturedAt: capturedAt)
                    )
                } catch {
                    onFailure()
                }
            case nil:
                onFailure()
            }
        }
    }
}

extension View {
    /// Full-screen system camera, plus an alert when the device has no camera.
    func activitySystemCameraCapture(
        isPresented: Binding<Bool>,
        isUnavailableAlertPresented: Binding<Bool>,
        onCapture: @escaping (ActivityCameraCapture) -> Void,
        onFailure: @escaping () -> Void
    ) -> some View {
        fullScreenCover(isPresented: isPresented) {
            ActivitySystemCameraPicker(
                onCapture: { capture in
                    isPresented.wrappedValue = false
                    onCapture(capture)
                },
                onCancel: {
                    isPresented.wrappedValue = false
                },
                onFailure: {
                    isPresented.wrappedValue = false
                    onFailure()
                }
            )
            .ignoresSafeArea()
        }
        .alert(
            ActivityMediaAddMenuPresentation.cameraUnavailableTitle,
            isPresented: isUnavailableAlertPresented
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: ActivityMediaAddMenuPresentation.cameraUnavailableMessage)
        }
    }
}

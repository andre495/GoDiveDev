import MessageUI
import UIKit

/// Presents **`MFMailComposeViewController`** for a catalog submission.
/// Falls back to a `mailto:` link when Mail is not set up on the device.
enum GoDiveMailComposePresentation {
    private static var activeCoordinator: Coordinator?

    @MainActor
    static func presentAfterSave(
        _ message: GoDiveCatalogSubmission.Message?,
        onFinish: @escaping () -> Void
    ) {
        if let message {
            present(message, onFinish: onFinish)
        } else {
            onFinish()
        }
    }

    @MainActor
    static func present(
        _ message: GoDiveCatalogSubmission.Message,
        onFinish: @escaping () -> Void
    ) {
        present(message, reportingSend: { _ in onFinish() })
    }

    /// **`true`** when Mail sent or saved the message, or when Mail is unavailable and the mailto link opened.
    /// **`false`** when the person cancels the composer.
    @MainActor
    static func present(
        _ message: GoDiveCatalogSubmission.Message,
        reportingSend: @escaping (_ didSend: Bool) -> Void
    ) {
        guard message.recipient == GoDiveCatalogSubmission.reviewInbox else {
            reportingSend(false)
            return
        }
        guard MFMailComposeViewController.canSendMail(),
              let presenter = frontmostViewController() else {
            if let url = GoDiveCatalogSubmission.mailtoURL(for: message) {
                UIApplication.shared.open(url)
            }
            reportingSend(true)
            return
        }

        let composer = MFMailComposeViewController()
        composer.setToRecipients([GoDiveCatalogSubmission.reviewInbox])
        composer.setSubject(message.subject)
        composer.setMessageBody(message.body, isHTML: false)
        if let attachment = message.attachment,
           GoDiveCatalogSubmission.isAllowedAttachment(attachment) {
            composer.addAttachmentData(
                attachment.data,
                mimeType: attachment.mimeType,
                fileName: attachment.filename
            )
        }

        let coordinator = Coordinator { didSend in
            activeCoordinator = nil
            reportingSend(didSend)
        }
        activeCoordinator = coordinator
        composer.mailComposeDelegate = coordinator
        presenter.present(composer, animated: true)
    }

    @MainActor
    private static func frontmostViewController() -> UIViewController? {
        guard let root = keyWindow?.rootViewController else { return nil }
        return walkPresented(from: root)
    }

    @MainActor
    private static func walkPresented(from base: UIViewController) -> UIViewController {
        if let navigation = base as? UINavigationController,
           let visible = navigation.visibleViewController {
            return walkPresented(from: visible)
        }
        if let tab = base as? UITabBarController,
           let selected = tab.selectedViewController {
            return walkPresented(from: selected)
        }
        if let presented = base.presentedViewController {
            return walkPresented(from: presented)
        }
        return base
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }

    private final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        private let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) {
            self.onFinish = onFinish
        }

        func mailComposeController(
            _ controller: MFMailComposeViewController,
            didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            _ = error
            let didSend = result == .sent || result == .saved
            controller.dismiss(animated: true) { [onFinish] in
                onFinish(didSend)
            }
        }
    }
}

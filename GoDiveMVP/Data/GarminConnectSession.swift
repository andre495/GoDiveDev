import AuthenticationServices
import FirebaseAuth
import FirebaseFunctions
import Foundation
import os
import UIKit

enum GarminConnectResult: Equatable, Sendable {
    case connected
    case cancelled
    case failed
}

/// A cancel that arrives immediately is the system rejecting the sign-in sheet, not a tap on Cancel.
enum GarminAuthSessionEnd: Sendable {
    nonisolated static let minimumUserCancelInterval: TimeInterval = 1
    /// Garmin's HTTPS redirect can open the app just after the sign-in sheet is dismissed.
    nonisolated static let universalLinkGraceInterval: TimeInterval = 1

    nonisolated static func classify(isUserCancel: Bool, elapsed: TimeInterval) -> GarminConnectResult {
        if isUserCancel, elapsed >= minimumUserCancelInterval {
            return .cancelled
        }
        return .failed
    }
}

/// The sign-in sheet listens for `godive://`. An HTTPS callback never presents here.
enum GarminAuthBrowserCallback {
    static let scheme = "godive"

    static var session: ASWebAuthenticationSession.Callback {
        .customScheme(scheme)
    }
}

/// Hands Garmin's return link to the connect attempt that is waiting on the sign-in sheet.
@MainActor
final class GarminOAuthReturnRouter {
    static let shared = GarminOAuthReturnRouter()

    private var consumer: (@MainActor (URL) -> Void)?

    func begin(_ consumer: @escaping @MainActor (URL) -> Void) {
        self.consumer = consumer
    }

    func end() {
        consumer = nil
    }

    /// True when `url` is a Garmin return. A waiting connect receives it once.
    @discardableResult
    func receive(_ url: URL) -> Bool {
        guard GarminOAuthCallback.owns(url) else { return false }
        let waiting = consumer
        consumer = nil
        waiting?(url)
        return true
    }
}

protocol GarminConnectTransport: Sendable {
    func authorizationURL(codeChallenge: String, state: String) async throws -> URL
    func exchange(code: String, codeVerifier: String) async throws
    func disconnect() async throws
    func chooseHistoryImport(_ choice: GarminHistoryImportChoice) async throws
    func listHistoryActivities() async throws -> [GarminHistoryActivity]
    func importHistoryActivities(summaryIds: [String]) async throws -> Int
    func pingNewActivities() async throws
}

enum GarminConnectTransportError: Error {
    case unavailable
}

struct GarminFirebaseConnectTransport: GarminConnectTransport {
    private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "GarminConnect")

    func authorizationURL(codeChallenge: String, state: String) async throws -> URL {
        let data = try await call(
            "prepareGarminAuthorization",
            ["codeChallenge": codeChallenge, "state": state]
        )
        guard let raw = data["authorizationURL"] as? String,
              let url = GarminAuthorizationURL.validated(raw)
        else {
            Self.log.error("Garmin authorize URL was rejected")
            throw GarminConnectTransportError.unavailable
        }
        return url
    }

    func exchange(code: String, codeVerifier: String) async throws {
        let data = try await call(
            "exchangeGarminAuthorizationCode",
            ["code": code, "codeVerifier": codeVerifier]
        )
        guard (data["connected"] as? Bool) == true else {
            Self.log.error("Garmin token exchange did not confirm a connection")
            throw GarminConnectTransportError.unavailable
        }
    }

    func disconnect() async throws {
        _ = try await call("disconnectGarminAuthorization", [:])
    }

    func chooseHistoryImport(_ choice: GarminHistoryImportChoice) async throws {
        let data = try await call("chooseGarminHistoryImport", ["mode": choice.rawValue])
        let started = (data["started"] as? Bool) == true
            || (data["started"] as? NSNumber)?.boolValue == true
        if choice != .none, !started {
            Self.log.error("Garmin history import did not start")
            throw GarminConnectTransportError.unavailable
        }
    }

    func listHistoryActivities() async throws -> [GarminHistoryActivity] {
        let data = try await call("listGarminHistoryChoices", [:])
        return GarminHistoryActivity.decodedList(from: data)
    }

    func importHistoryActivities(summaryIds: [String]) async throws -> Int {
        let data = try await callAny("importSelectedGarminActivities", ["summaryIds": summaryIds])
        if let staged = data["staged"] as? Int { return staged }
        if let staged = data["staged"] as? NSNumber { return staged.intValue }
        return 0
    }

    func pingNewActivities() async throws {
        _ = try await call("pingGarminActivities", [:])
    }

    private func call(_ name: String, _ payload: [String: String]) async throws -> [String: Any] {
        try await callAny(name, payload)
    }

    private func callAny(_ name: String, _ payload: [String: Any]) async throws -> [String: Any] {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured, Auth.auth().currentUser != nil else {
            Self.log.error("Garmin connect skipped: Firebase session unavailable")
            throw GarminConnectTransportError.unavailable
        }
        do {
            let result = try await Functions.functions(region: "us-central1")
                .httpsCallable(name)
                .call(payload)
            return result.data as? [String: Any] ?? [:]
        } catch {
            Self.log.error("Garmin callable failed")
            throw GarminConnectTransportError.unavailable
        }
    }
}

@MainActor
final class GarminConnectSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let transport: GarminConnectTransport
    private var webSession: ASWebAuthenticationSession?
    private var pending: GarminOAuthPKCE.Pending?

    override init() {
        transport = GarminFirebaseConnectTransport()
        super.init()
    }

    init(transport: GarminConnectTransport) {
        self.transport = transport
        super.init()
    }

    func connect() async -> GarminConnectResult {
        let pending = GarminOAuthPKCE.makePending()
        self.pending = pending
        let authorizeURL: URL
        do {
            authorizeURL = try await transport.authorizationURL(
                codeChallenge: pending.challenge,
                state: pending.state
            )
        } catch {
            return .failed
        }

        let callback = await waitForCallback(url: authorizeURL)
        webSession = nil
        switch callback {
        case .cancelled:
            return .cancelled
        case .failed:
            return .failed
        case .url(let url):
            guard case .success(let parsed) = GarminOAuthCallback.parse(url),
                  GarminOAuthCallback.matchesState(parsed.state, expected: pending.state)
            else {
                return .failed
            }
            do {
                try await transport.exchange(code: parsed.code, codeVerifier: pending.verifier)
                return .connected
            } catch {
                return .failed
            }
        }
    }

    func disconnect() async -> Bool {
        do {
            try await transport.disconnect()
            return true
        } catch {
            return false
        }
    }

    func chooseHistoryImport(_ choice: GarminHistoryImportChoice) async -> GarminHistoryImportStart {
        do {
            try await transport.chooseHistoryImport(choice)
            return choice == .none ? .skipped : .started
        } catch {
            return .failed
        }
    }

    func listHistoryActivities() async -> [GarminHistoryActivity]? {
        do {
            return try await transport.listHistoryActivities()
        } catch {
            return nil
        }
    }

    func pingNewActivities() async {
        do {
            try await transport.pingNewActivities()
        } catch {
            return
        }
    }

    func importHistoryActivities(summaryIds: [String]) async -> Bool {
        let ids = summaryIds.filter(GarminHistoryPresentation.isSummaryID)
        guard !ids.isEmpty else { return false }
        do {
            let staged = try await transport.importHistoryActivities(summaryIds: ids)
            return staged > 0
        } catch {
            return false
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            if let window = Self.keyWindow() {
                return window
            }
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
                preconditionFailure("Garmin sign-in needs a window scene")
            }
            return scene.windows.first ?? UIWindow(windowScene: scene)
        }
    }

    private enum Callback {
        case url(URL)
        case cancelled
        case failed
    }

    private func waitForCallback(url: URL) async -> Callback {
        let startedAt = Date()
        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Callback) -> Void = { value in
                let shouldResume = resumed.withLock { flag -> Bool in
                    if flag { return false }
                    flag = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: value)
                }
            }
            let session = ASWebAuthenticationSession(
                url: url,
                callback: GarminAuthBrowserCallback.session,
                completionHandler: { callbackURL, error in
                    let code = (error as NSError?)?.code
                    let elapsed = Date().timeIntervalSince(startedAt)
                    Task { @MainActor in
                        if let callbackURL {
                            GarminOAuthReturnRouter.shared.end()
                            finish(.url(callbackURL))
                            return
                        }
                        // The sheet often closes when iOS opens the HTTPS redirect as a universal link.
                        try? await Task.sleep(for: .seconds(GarminAuthSessionEnd.universalLinkGraceInterval))
                        GarminOAuthReturnRouter.shared.end()
                        let isUserCancel = code == ASWebAuthenticationSessionError.canceledLogin.rawValue
                        switch GarminAuthSessionEnd.classify(isUserCancel: isUserCancel, elapsed: elapsed) {
                        case .cancelled:
                            finish(.cancelled)
                        case .connected, .failed:
                            finish(.failed)
                        }
                    }
                }
            )
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            GarminOAuthReturnRouter.shared.begin { [weak self] incoming in
                finish(.url(incoming))
                self?.webSession?.cancel()
            }
            if !session.start() {
                GarminOAuthReturnRouter.shared.end()
                finish(.failed)
            }
        }
    }

    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }
}

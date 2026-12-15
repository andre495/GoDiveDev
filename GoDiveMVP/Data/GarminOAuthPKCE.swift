import CryptoKit
import Foundation

/// PKCE values and callback checks for Garmin Connect sign-in.
/// The client secret never appears here.
nonisolated enum GarminOAuthPKCE: Sendable {
    struct Pending: Equatable, Sendable {
        let verifier: String
        let challenge: String
        let state: String
    }

    static func makePending() -> Pending {
        let verifier = randomToken(byteCount: 32)
        let state = randomToken(byteCount: 32)
        return Pending(
            verifier: verifier,
            challenge: codeChallenge(for: verifier),
            state: state
        )
    }

    static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URL(Data(digest))
    }

    static func isUnreservedToken(_ value: String, min: Int, max: Int) -> Bool {
        guard value.count >= min, value.count <= max else { return false }
        return value.unicodeScalars.allSatisfy(isUnreserved)
    }

    private static func randomToken(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        precondition(status == errSecSuccess)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func isUnreserved(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value >= 65 && scalar.value <= 90 { return true }
        if scalar.value >= 97 && scalar.value <= 122 { return true }
        if scalar.value >= 48 && scalar.value <= 57 { return true }
        switch scalar {
        case "-", ".", "_", "~":
            return true
        default:
            return false
        }
    }
}

nonisolated enum GarminOAuthCallback: Sendable {
    static let redirectURI = URL(string: "https://links.godiveios.com/oauth/garmin")!

    struct Success: Equatable, Sendable {
        let code: String
        let state: String
    }

    enum Rejection: Equatable, Sendable, Error {
        case denied
        case unusable
    }

    static func parse(_ url: URL) -> Result<Success, Rejection> {
        guard isCallback(url) else { return .failure(.unusable) }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value, !error.isEmpty {
            return error == "access_denied" ? .failure(.denied) : .failure(.unusable)
        }
        guard let code = items.first(where: { $0.name == "code" })?.value,
              let state = items.first(where: { $0.name == "state" })?.value,
              GarminOAuthPKCE.isUnreservedToken(code, min: 8, max: 512),
              GarminOAuthPKCE.isUnreservedToken(state, min: 43, max: 128)
        else {
            return .failure(.unusable)
        }
        return .success(Success(code: code, state: state))
    }

    static func matchesState(_ state: String, expected: String) -> Bool {
        state == expected && GarminOAuthPKCE.isUnreservedToken(state, min: 43, max: 128)
    }

    /// True for Garmin's HTTPS redirect and the `godive://` bounce, even when the query is unusable.
    static func owns(_ url: URL) -> Bool {
        isCallback(url)
    }

    private static func isCallback(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()
        if scheme == "https", host == "links.godiveios.com", url.path == "/oauth/garmin" {
            return true
        }
        if scheme == "godive", host == "oauth", url.path == "/garmin" {
            return true
        }
        return false
    }
}

/// Accept only Garmin's authorize endpoint before opening it in the browser.
nonisolated enum GarminAuthorizationURL: Sendable {
    static func validated(_ string: String) -> URL? {
        guard let components = URLComponents(string: string),
              components.scheme == "https",
              components.host == "connect.garmin.com",
              components.path == "/oauth2Confirm",
              let url = components.url
        else {
            return nil
        }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        guard value("response_type") == "code",
              value("code_challenge_method") == "S256",
              value("redirect_uri") == GarminOAuthCallback.redirectURI.absoluteString,
              let challenge = value("code_challenge"),
              let state = value("state"),
              let clientID = value("client_id"),
              GarminOAuthPKCE.isUnreservedToken(challenge, min: 43, max: 128),
              GarminOAuthPKCE.isUnreservedToken(state, min: 43, max: 128),
              !clientID.isEmpty
        else {
            return nil
        }
        return url
    }
}

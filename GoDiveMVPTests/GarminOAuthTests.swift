import AuthenticationServices
import CryptoKit
import Foundation
import Testing
@testable import GoDiveMVP

struct GarminOAuthTests {
    @Test func pendingVerifierAndChallengeMatchPKCERules() {
        let pending = GarminOAuthPKCE.makePending()
        #expect(GarminOAuthPKCE.isUnreservedToken(pending.verifier, min: 43, max: 128))
        #expect(GarminOAuthPKCE.isUnreservedToken(pending.state, min: 43, max: 128))
        #expect(pending.challenge == GarminOAuthPKCE.codeChallenge(for: pending.verifier))
        #expect(pending.challenge != pending.verifier)

        let digest = SHA256.hash(data: Data(pending.verifier.utf8))
        let expected = Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        #expect(pending.challenge == expected)
    }

    @Test func callbackParsesGarminRedirectAndRejectsOtherHosts() {
        let state = String(repeating: "a", count: 43)
        let code = "d6a8b166c9b74e6fade0e081e26f2212"
        let url = URL(string: "https://links.godiveios.com/oauth/garmin?code=\(code)&state=\(state)")!
        #expect(GarminOAuthCallback.parse(url) == .success(.init(code: code, state: state)))
        #expect(GarminOAuthCallback.matchesState(state, expected: state))
        #expect(GarminOAuthCallback.matchesState(state, expected: String(repeating: "b", count: 43)) == false)

        let denied = URL(string: "https://links.godiveios.com/oauth/garmin?error=access_denied&state=\(state)")!
        #expect(GarminOAuthCallback.parse(denied) == .failure(.denied))

        let foreign = URL(string: "https://evil.example/oauth/garmin?code=\(code)&state=\(state)")!
        #expect(GarminOAuthCallback.parse(foreign) == .failure(.unusable))

        let appReturn = URL(string: "godive://oauth/garmin?code=\(code)&state=\(state)")!
        #expect(GarminOAuthCallback.parse(appReturn) == .success(.init(code: code, state: state)))
        #expect(GarminOAuthCallback.owns(url))
        #expect(GarminOAuthCallback.owns(appReturn))
        #expect(GarminOAuthCallback.owns(URL(string: "https://links.godiveios.com/invite/abc")!) == false)
    }

    @Test @MainActor func returnRouterDeliversOneGarminLinkWhileConnectIsWaiting() {
        let router = GarminOAuthReturnRouter()
        let state = String(repeating: "a", count: 43)
        let url = URL(string: "https://links.godiveios.com/oauth/garmin?code=d6a8b166c9b74e6fade0e081e26f2212&state=\(state)")!
        var received: [URL] = []
        router.begin { received.append($0) }
        #expect(router.receive(url))
        #expect(router.receive(url))
        #expect(received == [url])

        router.begin { received.append($0) }
        router.end()
        #expect(router.receive(url))
        #expect(received == [url])
        #expect(router.receive(URL(string: "https://links.godiveios.com/invite/abc")!) == false)
    }

    @Test func signInSheetListensForTheAppScheme() {
        let callback = GarminAuthBrowserCallback.session
        let appReturn = URL(string: "godive://oauth/garmin?code=abc&state=xyz")!
        let httpsReturn = URL(string: "https://links.godiveios.com/oauth/garmin?code=abc")!
        #expect(callback.matchesURL(appReturn))
        #expect(callback.matchesURL(httpsReturn) == false)
    }

    @Test func authSessionTreatsAnImmediateCancelAsFailure() {
        #expect(GarminAuthSessionEnd.classify(isUserCancel: true, elapsed: 0.1) == .failed)
        #expect(GarminAuthSessionEnd.classify(isUserCancel: false, elapsed: 3) == .failed)
        #expect(
            GarminAuthSessionEnd.classify(
                isUserCancel: true,
                elapsed: GarminAuthSessionEnd.minimumUserCancelInterval
            ) == .cancelled
        )
    }

    @Test func authorizationURLMustBeGarminHTTPS() {
        let state = String(repeating: "c", count: 43)
        let challenge = String(repeating: "d", count: 43)
        let raw = "https://connect.garmin.com/oauth2Confirm?client_id=client-id&response_type=code&code_challenge=\(challenge)&code_challenge_method=S256&redirect_uri=https://links.godiveios.com/oauth/garmin&state=\(state)"
        #expect(GarminAuthorizationURL.validated(raw) != nil)
        #expect(GarminAuthorizationURL.validated(raw.replacingOccurrences(of: "https://", with: "http://")) == nil)
        #expect(GarminAuthorizationURL.validated(raw.replacingOccurrences(of: "connect.garmin.com", with: "evil.example")) == nil)
    }
}

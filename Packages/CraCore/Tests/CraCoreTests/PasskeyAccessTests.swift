import CraCore
import Testing

/// Settings ▸ Privacy ▸ Passkeys: the managed entitlement comes first, then a passkey app on the Mac, then the
/// person's answer to macOS's prompt.
@Suite struct PasskeyAccessTests {
    typealias Access = PasskeyAccess

    @Test func missingCapabilityStopsBeforeCallingSystemProviders() {
        var checks: [String] = []
        func configured() -> Bool { checks.append("setup"); return false }
        func authorization() -> Access.Authorization { checks.append("permission"); return .authorized }
        let unsigned = Access(hasEntitlement: false, deviceConfigured: configured(), authorization: authorization())
        #expect(unsigned == .needsEntitlement)
        #expect(checks.isEmpty)
        let signed = Access(hasEntitlement: true, deviceConfigured: configured(), authorization: authorization())
        #expect(signed == .notSetUp)
        #expect(checks == ["setup"])
    }

    @Test func viaDoesNotAdvertiseAnUnrelatedBrowsersEntitlement() {
        for state in [Access.needsEntitlement, .notSetUp, .notAsked, .allowed, .denied] {
            #expect(!state.viaExplanation.contains("Cra"))
            #expect(!state.viaExplanation.contains("crabrowser"))
            #expect((1...75).contains(state.viaExplanation.count))
        }
        #expect(Access.needsEntitlement.viaExplanation.contains("签名"))
        #expect(Access.denied.viaExplanation.contains("Via"))
    }

    @Test func chromiumGroupMustMatchThisSignedApplicationExactly() {
        let id = "TEAM.example.browser"
        #expect(Access.hasPasskeyGroup(applicationID: id, groups: ["other", id + ".webauthn"]))
        for group in [id, id + ".webauthn-uvk", id + ".*", "TEAM.example.browser.test.webauthn"] {
            #expect(!Access.hasPasskeyGroup(applicationID: id, groups: [group]))
        }
        #expect(!Access.hasPasskeyGroup(applicationID: "", groups: [".webauthn"]))
        #expect(!Access.hasPasskeyGroup(applicationID: nil, groups: nil))
    }

    @Test func aBuildWithoutTheEntitlementNeverAsks() {
        for configured in [true, false, nil] as [Bool?] {
            for authorization in [Access.Authorization.notDetermined, .denied, .authorized] {
                let access = Access(hasEntitlement: false, deviceConfigured: configured, authorization: authorization)
                #expect(access == .needsEntitlement)
                #expect(access.action == nil)
            }
        }
    }

    @Test func aMacWithoutAPasskeyAppSendsToAutoFillSettings() {
        let access = Access(hasEntitlement: true, deviceConfigured: false, authorization: .notDetermined)
        #expect(access == .notSetUp)
        #expect(access.action == .openAutoFillSettings)
        #expect(access.explanation.contains("AutoFill & Passwords"))
    }

    @Test func theAnswerDecidesOnceThePasskeyAppIsThere() {
        #expect(Access(hasEntitlement: true, deviceConfigured: true, authorization: .notDetermined) == .notAsked)
        #expect(Access(hasEntitlement: true, deviceConfigured: true, authorization: .authorized) == .allowed)
        #expect(Access(hasEntitlement: true, deviceConfigured: true, authorization: .denied) == .denied)
    }

    /// Before macOS 26.2 macOS can't say whether a passkey app is set up; the answer alone decides.
    @Test func olderMacOSGoesByTheAnswer() {
        #expect(Access(hasEntitlement: true, deviceConfigured: nil, authorization: .notDetermined) == .notAsked)
        #expect(Access(hasEntitlement: true, deviceConfigured: nil, authorization: .authorized) == .allowed)
    }

    @Test func onlyNotAskedAsksAndOnlySystemSettingsUndoesANo() {
        #expect(Access.notAsked.action == .ask)
        #expect(Access.denied.action == .openPrivacySettings)
        #expect(Access.denied.explanation.contains("Passkeys Access for Web Browsers"))
        #expect(Access.allowed.action == nil)
        #expect(Access.allowed.isReady)
        #expect(!Access.notAsked.isReady)
    }

    /// The row's description is one short line in every state (Victor, 18 Dec 2026: "make them all very short and
    /// precise"); the longest had run to three lines.
    @Test func everyExplanationIsOneShortLine() {
        for access in [Access.needsEntitlement, .notSetUp, .notAsked, .allowed, .denied] {
            #expect(access.explanation.count <= 75, "\(access): \(access.explanation)")
            #expect(!access.explanation.isEmpty)
        }
    }
}

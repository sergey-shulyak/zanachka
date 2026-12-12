import Foundation
import LocalAuthentication
import Testing
@testable import AppFeature

@Suite struct AppLockErrorTests {
    @Test func onlyAMissingPasscodeOpensWithoutAsking() {
        let code = { (c: LAError.Code) in NSError(domain: LAError.errorDomain, code: c.rawValue) }
        #expect(DeviceOwnerAuthenticator.opensWithoutAsking(code(.passcodeNotSet)))
        #expect(!DeviceOwnerAuthenticator.opensWithoutAsking(code(.biometryLockout)))
        #expect(!DeviceOwnerAuthenticator.opensWithoutAsking(code(.notInteractive)))
        #expect(!DeviceOwnerAuthenticator.opensWithoutAsking(NSError(domain: "other", code: LAError.Code.passcodeNotSet.rawValue)))
        #expect(!DeviceOwnerAuthenticator.opensWithoutAsking(nil))
    }
}

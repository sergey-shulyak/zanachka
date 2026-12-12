import SwiftUI

/// The notice that the app has nothing to do with the bank; one string for onboarding, connect and Settings.
public struct NotAffiliatedNote: View {
    public init() {}

    public var body: some View {
        Text("notAffiliated", bundle: .module)
    }
}

import SwiftUI

/// Symbols the system set has none of, drawn in Icons.xcassets.
extension Image {
    public static var piggyBank: Image { Image("piggybank", bundle: .module) }

    /// A coin's own icon; nil for money.
    public static func coin(_ currency: String) -> Image? {
        switch currency {
        case "BTC": Image(systemName: "bitcoinsign.circle")
        case "ETH": Image("ethereum.circle", bundle: .module)
        case "USDT": Image("tether.circle", bundle: .module)
        default: nil
        }
    }
}

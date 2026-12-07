import Domain
import Foundation
import SQLiteData

/// Local only: the latest Binance price of one coin in USDT, which counts as USD. Each device fetches its own.
@Table
public struct CryptoPrice: Identifiable, Sendable, Equatable {
    /// The coin, e.g. BTC.
    public let id: String
    public var usdt = 0.0
    public var fetchedAt = Date(timeIntervalSince1970: 0)

    public init(coin: String, usdt: Double, fetchedAt: Date) {
        self.id = coin
        self.usdt = usdt
        self.fetchedAt = fetchedAt
    }
}

extension Store {
    /// Coins without an NBU rate; USDT is valued as USD.
    public static let pricedCoins = Money.coins.subtracting(["USDT"])

    public func save(prices: [CryptoPrice]) throws {
        try database.write { db in
            for p in prices { try CryptoPrice.upsert { p }.execute(db) }
        }
    }

    public func cryptoPrices() throws -> [CryptoPrice] {
        try database.read { try CryptoPrice.order(by: \.id).fetchAll($0) }
    }

    /// Coins that holdings are in and that need a price.
    public func coinsNeedingPrices() throws -> [String] {
        Set(try holdings().map(\.currency)).intersection(Self.pricedCoins).sorted()
    }
}

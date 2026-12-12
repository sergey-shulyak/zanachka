import Foundation

public struct MonobankAccount: Decodable, Equatable, Sendable {
    public var id: String
    public var type: String
    public var currencyCode: Int
    public var maskedPan: [String]?
    public var iban: String?
    public var balance: Int
    /// Minor units; absent on accounts without a credit line.
    public var creditLimit: Int?
}

public struct MonobankJar: Decodable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var currencyCode: Int
    public var balance: Int
    public var goal: Int?
}

public struct ClientInfo: Decodable, Equatable, Sendable {
    public var accounts: [MonobankAccount]
    public var jars: [MonobankJar]?
}

public struct StatementItem: Decodable, Equatable, Sendable {
    public var id: String
    public var time: Int
    public var description: String
    public var mcc: Int
    public var originalMcc: Int?
    public var hold: Bool
    public var amount: Int
    public var operationAmount: Int
    public var currencyCode: Int
    public var commissionRate: Int?
    public var cashbackAmount: Int?
    public var balance: Int
    public var comment: String?
    public var counterName: String?
    public var counterIban: String?
    public var counterEdrpou: String?
}

public struct MonobankResponse<Value: Sendable>: Sendable {
    public var status: Int
    public var value: Value
}

public enum MonobankError: Error, Equatable, Sendable {
    case noToken
    /// `status` is 429 when the bank refused, nil when the request was not sent.
    case rateLimited(wait: TimeInterval, status: Int?)
    case http(status: Int)
    /// Holds the field name only, never a value.
    case decoding(status: Int, field: String)
    case network(code: Int)
}

/// One request per 60 s for the whole token, statements and client-info alike.
public actor MonobankAPI {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    public static let interval: TimeInterval = 61
    /// The bank accepts at most 31 days + 1 hour.
    public static let window: TimeInterval = 31 * 24 * 3600 + 3600
    public static let pageSize = 500

    private let tokens: any TokenStore
    private let now: @Sendable () -> Date
    private let transport: Transport
    private var lastCall: Date?

    public init(
        tokens: any TokenStore,
        now: @escaping @Sendable () -> Date = { Date() },
        transport: @escaping Transport = MonobankAPI.liveTransport()
    ) {
        self.tokens = tokens
        self.now = now
        self.transport = transport
    }

    /// Reads the token once and keeps it in memory for this client's life, so a sync that goes on with the phone
    /// locked never reads the Keychain again; nil without a token.
    public static func once(
        _ tokens: any TokenStore,
        now: @escaping @Sendable () -> Date = { Date() },
        transport: @escaping Transport = MonobankAPI.liveTransport()
    ) -> MonobankAPI? {
        tokens.token().map { MonobankAPI(tokens: InMemoryTokenStore($0), now: now, transport: transport) }
    }

    public static func liveTransport() -> Transport {
        let session = URLSession(configuration: .ephemeral)
        return { request in
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    public func clientInfo() async throws(MonobankError) -> MonobankResponse<ClientInfo> {
        try await call("/personal/client-info")
    }

    /// Newest first, at most 500 items. `account` is an account id or a jar id.
    public func latestStatement(account: String) async throws(MonobankError) -> MonobankResponse<[StatementItem]> {
        let to = Int(now().timeIntervalSince1970)
        return try await call("/personal/statement/\(account)/\(to - Int(Self.window))/\(to)")
    }

    /// Newest first, at most 500 items; the range must fit in one window.
    public func statement(account: String, from: Date, to: Date) async throws(MonobankError) -> [StatementItem] {
        let response: MonobankResponse<[StatementItem]> = try await call(
            "/personal/statement/\(account)/\(Int(from.timeIntervalSince1970))/\(Int(to.timeIntervalSince1970))")
        return response.value
    }

    private func call<Value: Decodable & Sendable>(
        _ path: String
    ) async throws(MonobankError) -> MonobankResponse<Value> {
        guard let token = tokens.token() else { throw .noToken }
        let started = now()
        if let lastCall {
            let wait = lastCall.addingTimeInterval(Self.interval).timeIntervalSince(started)
            if wait > 0 { throw .rateLimited(wait: wait, status: nil) }
        }
        lastCall = started

        var request = URLRequest(url: URL(string: "https://api.monobank.ua\(path)")!)
        request.setValue(token, forHTTPHeaderField: "X-Token")
        let data: Data
        let status: Int
        do {
            (data, status) = try await transport(request)
        } catch {
            throw .network(code: (error as NSError).code)
        }
        if status == 429 { throw .rateLimited(wait: Self.interval, status: status) }
        guard (200..<300).contains(status) else { throw .http(status: status) }
        do {
            return MonobankResponse(status: status, value: try JSONDecoder().decode(Value.self, from: data))
        } catch {
            throw .decoding(status: status, field: Self.field(in: error))
        }
    }

    private static func field(in error: any Error) -> String {
        let path: [any CodingKey] =
            switch error {
            case DecodingError.keyNotFound(let key, let context): context.codingPath + [key]
            case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context),
                DecodingError.dataCorrupted(let context):
                context.codingPath
            default: []
            }
        return path.last { $0.intValue == nil }?.stringValue ?? "?"
    }
}

/// ISO 4217 numeric codes monobank uses, to the letter codes the app stores.
public enum CurrencyCode {
    static let letters = [
        980: "UAH", 840: "USD", 978: "EUR", 826: "GBP", 985: "PLN", 203: "CZK", 756: "CHF", 124: "CAD",
        392: "JPY", 949: "TRY", 156: "CNY", 208: "DKK", 752: "SEK", 578: "NOK",
    ]

    public static func letters(_ numeric: Int) -> String { letters[numeric] ?? String(numeric) }
}

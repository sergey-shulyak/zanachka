import Foundation
import Synchronization
import Testing

@testable import MonoAPI

private final class FakeTokens: TokenStore {
    func token() -> String? { "fake" }
    func save(_ token: String) throws {}
    func delete() {}
}

private final class Clock: Sendable {
    let now = Mutex(Date(timeIntervalSince1970: 1_790_000_000))
    func advance(_ s: TimeInterval) { now.withLock { $0 += s } }
}

/// Answers once, then nothing, like the Keychain after the phone locks.
private final class LockingTokens: TokenStore {
    let reads = Mutex(0)
    func token() -> String? { reads.withLock { $0 += 1; return $0 == 1 ? "fake" : nil } }
    func save(_ token: String) throws {}
    func delete() {}
}

@Suite struct MonobankAPITests {
    @Test func onceReadsTheTokenOnlyOnce() async throws {
        let clock = Clock()
        let tokens = LockingTokens()
        let sent = Mutex<[String?]>([])
        let api = try #require(MonobankAPI.once(tokens, now: { clock.now.withLock { $0 } }) { request in
            sent.withLock { $0.append(request.value(forHTTPHeaderField: "X-Token")) }
            return (Data("[]".utf8), 200)
        })
        let from = Date(timeIntervalSince1970: 1_789_000_000)
        _ = try await api.statement(account: "a", from: from, to: from + 3600)
        clock.advance(61)
        _ = try await api.statement(account: "a", from: from, to: from + 3600)
        #expect(tokens.reads.withLock { $0 } == 1)
        #expect(sent.withLock { $0 } == ["fake", "fake"])
        #expect(MonobankAPI.once(tokens) == nil)
    }

    @Test func pacesRequestsAt61Seconds() async throws {
        let clock = Clock()
        let api = MonobankAPI(tokens: FakeTokens(), now: { clock.now.withLock { $0 } }) { _ in (Data("[]".utf8), 200) }
        let from = Date(timeIntervalSince1970: 1_789_000_000)
        _ = try await api.statement(account: "a", from: from, to: from + 3600)
        await #expect(throws: MonobankError.rateLimited(wait: 61, status: nil)) {
            _ = try await api.statement(account: "a", from: from, to: from + 3600)
        }
        clock.advance(61)
        _ = try await api.statement(account: "a", from: from, to: from + 3600)
    }

    @Test func requestsTheGivenRangeAndMapsATooManyRequestsReply() async throws {
        let paths = Mutex<[String]>([])
        let api = MonobankAPI(tokens: FakeTokens(), now: { Date() }) { request in
            paths.withLock { $0.append(request.url!.path) }
            return (Data(), 429)
        }
        await #expect(throws: MonobankError.rateLimited(wait: 61, status: 429)) {
            _ = try await api.statement(account: "acc", from: Date(timeIntervalSince1970: 100), to: Date(timeIntervalSince1970: 200))
        }
        #expect(paths.withLock { $0 } == ["/personal/statement/acc/100/200"])
    }

    @Test func windowIs31DaysAndAnHour() {
        #expect(MonobankAPI.window == 31 * 86_400 + 3_600)
        #expect(CurrencyCode.letters(980) == "UAH" && CurrencyCode.letters(840) == "USD")
    }
}

@Suite struct CreditLimitDecodingTests {
    @Test func creditLimitPresentAndAbsent() throws {
        let with = #"{"id":"a","type":"black","currencyCode":980,"balance":12000000,"creditLimit":11000000}"#
        let without = #"{"id":"a","type":"black","currencyCode":980,"balance":5}"#
        #expect(try JSONDecoder().decode(MonobankAccount.self, from: Data(with.utf8)).creditLimit == 11_000_000)
        #expect(try JSONDecoder().decode(MonobankAccount.self, from: Data(without.utf8)).creditLimit == nil)
    }
}

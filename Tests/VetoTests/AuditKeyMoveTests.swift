import Foundation
import Security
import Testing
import os
@testable import MiniBoxCore

/// The first signed build moves the image keys from a file to the Keychain. The settings and an image that is being made may
/// ask for the same key at that moment. A Keychain in memory stands in for the one of the Mac.
@Suite struct AuditKeyMoveTests {
    private final class Fake: Sendable {
        let items = OSAllocatedUnfairLock(initialState: [String: Data]())
        let onMiss = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil), onUpdate = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)

        private static func account(_ query: CFDictionary) -> String { (query as NSDictionary)[kSecAttrAccount as String] as? String ?? "" }
        private static func data(_ query: CFDictionary) -> Data { (query as NSDictionary)[kSecValueData as String] as? Data ?? Data() }
        private static func once(_ hook: OSAllocatedUnfairLock<(@Sendable () -> Void)?>) { hook.withLock { let act = $0; $0 = nil; return act }?() }

        var calls: MiniBoxImageKeychainStorage.Calls {
            .init(copy: { query, result in
                let account = Self.account(query)
                guard let data = self.items.withLock({ $0[account] }) else { Self.once(self.onMiss); return errSecItemNotFound }
                result?.pointee = data as NSData
                return errSecSuccess
            }, update: { query, change in
                Self.once(self.onUpdate)
                let account = Self.account(query), data = Self.data(change)
                return self.items.withLock { if $0[account] == nil { return errSecItemNotFound }; $0[account] = data; return errSecSuccess }
            }, add: { query in
                let account = Self.account(query), data = Self.data(query)
                return self.items.withLock { if $0[account] != nil { return errSecDuplicateItem }; $0[account] = data; return errSecSuccess }
            }, delete: { query in
                let account = Self.account(query)
                return self.items.withLock { $0.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess }
            })
        }
    }

    /// What `act` does on another thread in the middle of the move, and what is there after both.
    private func move(at hook: KeyPath<Fake, OSAllocatedUnfairLock<(@Sendable () -> Void)?>>,
                      _ act: @escaping @Sendable (MiniBoxImageKeychainStorage) -> Void) throws -> (read: String?, after: String?) {
        let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(temporary) }
        let root = URL(fileURLWithPath: String(cString: temporary)).appendingPathComponent("audit-key-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = MiniBoxProtectedSecretStore(directoryURL: root.appendingPathComponent("secrets", isDirectory: true)), fake = Fake()
        try file.save(token: "old", service: "s", account: "a")
        let storage = MiniBoxImageKeychainStorage(fallbackStore: file, usesKeychain: true, calls: fake.calls)
        let done = DispatchSemaphore(value: 0)
        fake[keyPath: hook].withLock { $0 = {
            Thread.detachNewThread { act(storage); done.signal() }
            // With the fix the other thread waits for the move, so this one goes on.
            _ = done.wait(timeout: .now() + 0.3)
            done.signal()
        } }
        let read = storage.read(service: "s", account: "a")
        done.wait()
        Thread.sleep(forTimeInterval: 0.1)
        return (read, storage.read(service: "s", account: "a"))
    }

    @Test func twoReadsAtTheSameTimeBothSeeTheKey() throws {
        let seen = OSAllocatedUnfairLock<String?>(initialState: nil)
        let result = try move(at: \.onMiss) { storage in let key = storage.read(service: "s", account: "a"); seen.withLock { $0 = key } }
        #expect(result.read == "old" && result.after == "old" && seen.withLock { $0 } == "old")
    }

    @Test func aNewKeyIsNotReplacedByTheOldOne() throws {
        #expect(try move(at: \.onUpdate) { $0.save(secret: "new", service: "s", account: "a") }.after == "new")
    }

    @Test func aDeletedKeyDoesNotComeBack() throws {
        #expect(try move(at: \.onUpdate) { $0.delete(service: "s", account: "a") }.after == nil)
    }
}

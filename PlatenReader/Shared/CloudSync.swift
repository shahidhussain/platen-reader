import Foundation

// What Platen shares between the reader's devices (iPhone, iPad, Mac), and
// how: iCloud key-value storage, a small store Apple keeps in step between
// every device signed in to the same iCloud account. There is no login and
// no server of ours: the system's own iCloud service does the syncing, so
// the app opens no connection of its own. With no account, or the setting
// off, nothing is read or written.
//
// Two things are shared, each under a book's identity key (the same
// path-independent key its local record uses, docs/per-book-data.md):
//
// - the last place in the book ("pos.<key>", PositionSync.swift);
// - its bookmarks, highlights and notes ("ann.<key>", AnnotationSync.swift).
//
// This file is what they have in common: the store (and its stand-ins for
// tests and automated runs), the one setting, this installation's number,
// and hearing of other devices' changes. Apple allows 1 MB and 1,024 keys
// in all; each of the two keeps within its own share of that.

/// The part of iCloud key-value storage Platen uses, so the logic can be
/// tested with a stand-in (and never touches iCloud in tests).
protocol CloudKeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    /// Stores the value, or removes the key when it is nil.
    func set(_ data: Data?, forKey key: String)
    var allKeys: [String] { get }
    /// Asks the system to fetch what other devices wrote and send ours.
    func synchronize()
}

/// The real store: the system's iCloud key-value storage for this app (the
/// `com.apple.developer.ubiquity-kvstore-identifier` entitlement). Without
/// the entitlement or an iCloud account it simply keeps nothing.
final class UbiquitousKeyValueStore: CloudKeyValueStore {
    private let store = NSUbiquitousKeyValueStore.default

    func data(forKey key: String) -> Data? { store.data(forKey: key) }

    func set(_ data: Data?, forKey key: String) {
        if let data { store.set(data, forKey: key) } else { store.removeObject(forKey: key) }
    }

    var allKeys: [String] { Array(store.dictionaryRepresentation.keys) }

    func synchronize() { store.synchronize() }
}

#if DEBUG
/// A store in memory, for automated runs (see `CloudSync.store`).
final class MemoryKeyValueStore: CloudKeyValueStore {
    private var values: [String: Data] = [:]
    /// The place returned for every book that has no entry of its own.
    var fake: CloudPosition?

    func data(forKey key: String) -> Data? {
        if let value = values[key] { return value }
        guard key.hasPrefix(PositionSync.prefix) else { return nil }
        return fake.flatMap { try? JSONEncoder().encode($0) }
    }

    func set(_ data: Data?, forKey key: String) { values[key] = data }
    var allKeys: [String] { Array(values.keys) }
    func synchronize() {}
}
#endif

/// The store, the setting and the news of other devices' changes, shared by
/// `PositionSync` and `AnnotationSync`.
final class CloudSync {
    static let shared = CloudSync()

    /// Settings › Sync with iCloud (on unless turned off). The key keeps
    /// its first name, from when only the place was shared.
    static let enabledKey = "syncPositionWithICloud"

    private let injected: CloudKeyValueStore?
    private let defaults: UserDefaults
    private var observer: NSObjectProtocol?
    private var changeHandlers: [(prefix: String, handler: ([String]) -> Void)] = []
    private var offHandlers: [() -> Void] = []

    /// - Parameter store: nil means iCloud, made only when first needed.
    init(store: CloudKeyValueStore? = nil, defaults: UserDefaults = AppDefaults.store) {
        self.injected = store
        self.defaults = defaults
    }

    /// iCloud's store, or a stand-in.
    private(set) lazy var store: CloudKeyValueStore = {
        if let injected { return injected }
        #if DEBUG
        // Automated runs (PLATEN_TEST_HOME) never touch the reader's iCloud:
        // they get a store of their own, in memory. PLATEN_FAKE_CLOUD_POSITION
        // ("<place>|<fraction>|<device>") pretends another device has just
        // read every book to that place, to check the question.
        let environment = ProcessInfo.processInfo.environment
        if environment["PLATEN_TEST_HOME"] != nil || environment["PLATEN_FAKE_CLOUD_POSITION"] != nil {
            let memory = MemoryKeyValueStore()
            if let fake = environment["PLATEN_FAKE_CLOUD_POSITION"]?.split(separator: "|").map(String.init), fake.count == 3 {
                memory.fake = CloudPosition(position: fake[0], fraction: Double(fake[1]) ?? 0, time: Date(),
                                            device: fake[2], installation: "fake")
            }
            return memory
        }
        #endif
        let real = UbiquitousKeyValueStore()
        // Another device's change arriving: tell whoever shares those keys.
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default, queue: .main
        ) { [weak self] note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            self?.externalChange(keys)
        }
        real.synchronize()
        return real
    }()

    // MARK: - The setting

    /// Settings › Sync with iCloud: on unless turned off. Off, nothing is
    /// read from or written to iCloud.
    var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            guard newValue != isEnabled else { return }
            defaults.set(newValue, forKey: Self.enabledKey)
            if !newValue { offHandlers.forEach { $0() } }
            log.info("iCloud sync \(newValue ? "on" : "off", privacy: .public)")
        }
    }

    /// Called when the setting is turned off (to drop what was waiting to
    /// be written).
    func onTurnedOff(_ handler: @escaping () -> Void) { offHandlers.append(handler) }

    /// A short random number for this installation, made once and kept.
    private(set) lazy var installation: String = {
        let key = "positionSyncInstallation"
        if let saved = defaults.string(forKey: key) { return saved }
        let made = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        defaults.set(made, forKey: key)
        return made
    }()

    // MARK: - The store

    /// Asks iCloud for what other devices have written (when a book opens).
    func refresh() {
        guard isEnabled else { return }
        store.synchronize()
    }

    /// Removes every entry under a prefix (Settings › Advanced › Clear).
    func removeAll(prefix: String) {
        for key in store.allKeys where key.hasPrefix(prefix) { store.set(nil, forKey: key) }
        store.synchronize()
    }

    // MARK: - Changes from other devices

    /// Calls `handler` with the books (their keys, without the prefix)
    /// whose entries under `prefix` another device has changed.
    func onChange(prefix: String, _ handler: @escaping ([String]) -> Void) {
        changeHandlers.append((prefix, handler))
    }

    /// Another device changed these keys (iCloud says so; tests say so too).
    func externalChange(_ keys: [String]) {
        guard isEnabled else { return }
        for (prefix, handler) in changeHandlers {
            let books = keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
            if !books.isEmpty { handler(books) }
        }
    }
}

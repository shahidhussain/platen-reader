import Foundation

// Reading position across the reader's devices (iOS ↔ Mac), through iCloud
// key-value storage: a small store Apple keeps in step between every device
// signed in to the same iCloud account. There is no login and no server of
// ours: the system's own iCloud service does the syncing, and with no
// account (or the setting off) nothing here does anything, and books open
// where this device last left them, as before.
//
// Only the last place in each book is shared, never bookmarks, highlights or
// anything else. Each book has one entry, under its identity key (the same
// path-independent key its local record uses, docs/per-book-data.md), so the
// same book matches on every device wherever its file is kept:
//
//     "pos.<key>" → {"p": "<where>", "f": 0.62, "t": 1765190000, "d": "iPhone", "i": "3fa9c1d2"}
//
// - p: the place: the EPUB's CFI, or `page:<index>` for a PDF;
// - z: a PDF's zoom, when the reader zoomed (absent when fitted);
// - f: how far through the book (0–1), to say "62%" in the question;
// - t: when that place was reached (seconds since 1970);
// - d: the device's name, for the question ("Continue from iPhone…");
// - i: a short random number for this installation of the app, so a device
//   never offers its own place back to itself.
//
// Apple allows 1 MB and 1,024 keys in all; an entry is about 150 bytes, and
// only the 500 most recently read books are kept (the oldest are removed as
// new ones are written). Apple also limits how often an app may write, so
// places go up when a book closes, when the app goes to the background, and
// at most every 30 seconds while reading (`PositionSync.note`).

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
/// A store in memory, for automated runs (see `PositionSync.cloud`).
final class MemoryKeyValueStore: CloudKeyValueStore {
    private var values: [String: Data] = [:]
    /// Returned for every book that has no entry of its own.
    var fake: CloudPosition?

    func data(forKey key: String) -> Data? {
        values[key] ?? fake.flatMap { try? JSONEncoder().encode($0) }
    }

    func set(_ data: Data?, forKey key: String) { values[key] = data }
    var allKeys: [String] { Array(values.keys) }
    func synchronize() {}
}
#endif

/// One book's place, as shared through iCloud.
struct CloudPosition: Codable, Equatable {
    /// The place: an EPUB CFI, or `page:<index>` for a PDF.
    var position: String
    /// A PDF's zoom, if the reader zoomed.
    var zoom: Double?
    /// How far through the book, 0–1.
    var fraction: Double
    /// When the reader reached this place.
    var time: Date
    /// The device it was read on ("iPhone", "Studio Mac").
    var device: String
    /// The installation that wrote it (`PositionSync.installation`).
    var installation: String

    enum CodingKeys: String, CodingKey {
        case position = "p", zoom = "z", fraction = "f", time = "t", device = "d", installation = "i"
    }

    init(position: String, zoom: Double? = nil, fraction: Double, time: Date, device: String, installation: String) {
        self.position = position
        self.zoom = zoom
        self.fraction = fraction
        self.time = time
        self.device = device
        self.installation = installation
    }

    // Written compactly: whole seconds, the fraction to four places.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position = try c.decode(String.self, forKey: .position)
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom)
        fraction = try c.decode(Double.self, forKey: .fraction)
        time = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .time))
        device = try c.decodeIfPresent(String.self, forKey: .device) ?? ""
        installation = try c.decodeIfPresent(String.self, forKey: .installation) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(position, forKey: .position)
        try c.encodeIfPresent(zoom.map { ($0 * 100).rounded() / 100 }, forKey: .zoom)
        try c.encode((fraction * 10_000).rounded() / 10_000, forKey: .fraction)
        try c.encode(time.timeIntervalSince1970.rounded(), forKey: .time)
        try c.encode(String(device.prefix(40)), forKey: .device)
        try c.encode(installation, forKey: .installation)
    }
}

/// This device's own place in a book, to weigh against the shared one.
struct LocalPosition: Equatable {
    var position: String
    var fraction: Double?
    /// When the reader reached it here.
    var time: Date?
}

/// What to do with the shared place when a book opens (or when a newer one
/// arrives while it is open).
enum PositionDecision: Equatable {
    /// Stay where this device was.
    case stay
    /// Go straight there: this device has never opened the book.
    case jump(CloudPosition)
    /// Ask first ("Continue from iPhone at 62%?"), staying put until the
    /// reader chooses.
    case offer(CloudPosition)
}

final class PositionSync {
    static let shared = PositionSync()

    /// The key prefix of Platen's entries, so Clear removes only these.
    static let prefix = "pos."
    /// Settings › Sync Reading Position with iCloud (on unless turned off).
    static let enabledKey = "syncPositionWithICloud"
    /// The most books kept (Apple's limit is 1,024 keys and 1 MB in all).
    static let defaultLimit = 500
    /// The least time between two writes of one book while reading.
    static let writeInterval: TimeInterval = 30
    /// How far apart (as a share of the book) two places must be to count
    /// as different: half a percent, about two pages of a novel. Nearer
    /// than that, asking would be more bother than help. PDFs compare pages.
    static let nearEnough = 0.005

    /// The device's name, for the question on other devices. Each app sets
    /// it at launch (UIKit and AppKit are not available here).
    static var deviceName = ""

    private let defaults: UserDefaults
    private let limit: Int
    private let now: () -> Date
    /// Places noted since they were last written, by book key.
    private var pending: [String: CloudPosition] = [:]
    /// When each book was last written.
    private var lastWrite: [String: Date] = [:]
    private var observer: NSObjectProtocol?

    /// - Parameter store: nil means iCloud, made only when first needed.
    init(store: CloudKeyValueStore? = nil, defaults: UserDefaults = AppDefaults.store,
         limit: Int = PositionSync.defaultLimit, now: @escaping () -> Date = Date.init) {
        self.injected = store
        self.defaults = defaults
        self.limit = limit
        self.now = now
    }

    private let injected: CloudKeyValueStore?
    private lazy var cloud: CloudKeyValueStore = {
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
        // Another device's change arriving: tell the open books.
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

    /// Settings › Sync Reading Position with iCloud: on unless turned off.
    /// Off, nothing is read from or written to iCloud.
    var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            guard newValue != isEnabled else { return }
            defaults.set(newValue, forKey: Self.enabledKey)
            if !newValue { pending.removeAll() }
            log.info("position sync \(newValue ? "on" : "off", privacy: .public)")
        }
    }

    /// A short random number for this installation, made once and kept.
    lazy var installation: String = {
        let key = "positionSyncInstallation"
        if let saved = defaults.string(forKey: key) { return saved }
        let made = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        defaults.set(made, forKey: key)
        return made
    }()

    // MARK: - Reading

    /// The shared place in a book, if there is one (and syncing is on).
    func cloudPosition(forKey key: String) -> CloudPosition? {
        guard isEnabled, let data = cloud.data(forKey: Self.prefix + key) else { return nil }
        return try? JSONDecoder().decode(CloudPosition.self, from: data)
    }

    /// Asks iCloud for what other devices have written (when a book opens).
    func refresh() {
        guard isEnabled else { return }
        cloud.synchronize()
    }

    /// What to do with the shared place in a book, given this device's own
    /// (nil if it has never opened the book). Always `.stay` when off.
    func decision(forKey key: String, local: LocalPosition?) -> PositionDecision {
        guard isEnabled else { return .stay }
        return Self.decide(local: local, cloud: cloudPosition(forKey: key), installation: installation)
    }

    /// What to do with the shared place, for a book this device has (or
    /// has not) read before. Newest wins, but a different place is never
    /// jumped to without asking, except on a device that has never had the
    /// book open, which simply starts there.
    static func decide(local: LocalPosition?, cloud: CloudPosition?, installation: String) -> PositionDecision {
        guard let cloud, cloud.installation != installation else { return .stay }
        guard let local else { return .jump(cloud) }
        // Older than (or as old as) this device's own place: stay.
        if let localTime = local.time, cloud.time <= localTime { return .stay }
        return isMateriallyDifferent(local, cloud) ? .offer(cloud) : .stay
    }

    /// Whether two places are far enough apart to be worth asking about.
    static func isMateriallyDifferent(_ local: LocalPosition, _ cloud: CloudPosition) -> Bool {
        if local.position == cloud.position { return false }
        // PDFs: any other page is a different place.
        if let a = page(local.position), let b = page(cloud.position) { return a != b }
        guard let fraction = local.fraction else { return true }
        return abs(fraction - cloud.fraction) >= nearEnough
    }

    private static func page(_ position: String) -> Int? {
        position.hasPrefix("page:") ? Int(position.dropFirst(5)) : nil
    }

    // MARK: - Writing

    /// The reader reached a place. It is written at once if this book has
    /// not been written for 30 seconds, otherwise kept until the next
    /// write (`flush`, when the book closes or the app steps back).
    func note(key: String, position: String, zoom: Double? = nil, fraction: Double) {
        guard isEnabled else { return }
        let entry = CloudPosition(position: position, zoom: zoom, fraction: min(max(fraction, 0), 1),
                                  time: now(), device: Self.deviceName, installation: installation)
        pending[key] = entry
        if let last = lastWrite[key], now().timeIntervalSince(last) < Self.writeInterval { return }
        flush(key: key)
    }

    /// Writes a book's noted place now (the book is closing, or the app is
    /// going to the background).
    func flush(key: String) {
        guard isEnabled, let entry = pending.removeValue(forKey: key),
              let data = try? JSONEncoder().encode(entry) else { return }
        cloud.set(data, forKey: Self.prefix + key)
        lastWrite[key] = now()
        evict()
    }

    /// Writes every noted place.
    func flushAll() {
        for key in Array(pending.keys) { flush(key: key) }
    }

    /// Keeps only the most recently read books, removing the oldest.
    private func evict() {
        let keys = cloud.allKeys.filter { $0.hasPrefix(Self.prefix) }
        guard keys.count > limit else { return }
        let decoder = JSONDecoder()
        let dated = keys.map { key -> (String, Date) in
            let time = cloud.data(forKey: key).flatMap { try? decoder.decode(CloudPosition.self, from: $0) }?.time
            return (key, time ?? .distantPast) // unreadable entries go first
        }
        for (key, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(keys.count - limit) {
            cloud.set(nil, forKey: key)
        }
    }

    /// Settings › Advanced › Clear: removes every place this app shared, as
    /// well as the local records. Done even with the setting off, as
    /// clearing means clearing everywhere.
    func clear() {
        pending.removeAll()
        lastWrite.removeAll()
        for key in cloud.allKeys where key.hasPrefix(Self.prefix) { cloud.set(nil, forKey: key) }
        cloud.synchronize()
    }

    // MARK: - Changes from other devices

    /// Called when another device's place arrives while a book is open.
    static let didChangeNotification = Notification.Name("PlatenPositionSyncDidChange")

    private func externalChange(_ keys: [String]) {
        guard isEnabled else { return }
        let books = keys.filter { $0.hasPrefix(Self.prefix) }.map { String($0.dropFirst(Self.prefix.count)) }
        guard !books.isEmpty else { return }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self, userInfo: ["keys": books])
    }
}

// MARK: - The question

/// The words of the question asked when a newer place arrives from another
/// device, the same in both apps (each shows it its own way: a sheet on the
/// Mac, an alert on iOS; `ReaderBaseViewController+PositionOffer`).
enum PositionOfferText {
    /// "Continue from iPhone at 62%?"
    static func title(_ offer: CloudPosition) -> String {
        let percent = offer.fraction.formatted(.percent.precision(.fractionLength(0)))
        let device = offer.device.isEmpty ? String(localized: "another device") : offer.device
        return String(localized: "Continue from \(device) at \(percent)?")
    }

    /// When it was read there: "Read there 2 hours ago. Stay keeps your
    /// place here."
    static func message(_ offer: CloudPosition, now: Date = Date()) -> String {
        // Within the minute, "now" would read oddly ("Read there now").
        if now.timeIntervalSince(offer.time) < 60 {
            return String(localized: "Read there a moment ago. Stay keeps your place here.")
        }
        let when = offer.time.formatted(.relative(presentation: .named, unitsStyle: .wide))
        return String(localized: "Read there \(when). Stay keeps your place here.")
    }

    static var continueButton: String { String(localized: "Continue") }
    static var stayButton: String { String(localized: "Stay") }
}

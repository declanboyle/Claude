import DiaryCore
import Foundation
import Observation
import Security
import UIKit

enum DiaryPaper: String, CaseIterable, Identifiable {
    case ivory, white, parchment, grey
    var id: Self { self }
    var name: String { switch self { case .ivory: "Ivory"; case .white: "White"; case .parchment: "Parchment"; case .grey: "Grey" } }
    var color: UIColor {
        switch self {
        case .ivory: UIColor(hex: 0xFAF6EC)
        case .white: UIColor(hex: 0xFDFDFB)
        case .parchment: UIColor(hex: 0xF3EAD6)
        case .grey: UIColor(hex: 0xEEEDEA)
        }
    }
}

enum DiaryRuling: String, CaseIterable, Identifiable {
    case plain, ruled, dotted
    var id: Self { self }
    var name: String { rawValue.capitalized }
}

enum DiaryInk: String, CaseIterable, Identifiable {
    case blueBlack, charcoal, sepia, forest, oxblood
    var id: Self { self }
    var name: String {
        switch self { case .blueBlack: "Blue-black"; case .charcoal: "Charcoal"; case .sepia: "Sepia"; case .forest: "Forest"; case .oxblood: "Oxblood" }
    }
    var color: UIColor {
        switch self {
        case .blueBlack: UIColor(hex: 0x2B3E5C)
        case .charcoal: UIColor(hex: 0x262523)
        case .sepia: UIColor(hex: 0x5E4128)
        case .forest: UIColor(hex: 0x2C4A3B)
        case .oxblood: UIColor(hex: 0x6A2A2C)
        }
    }
}

extension PenHand.ID {
    var name: String {
        switch self { case .correspondent: "Correspondent"; case .copperplate: "Copperplate"; case .chancery: "Chancery"; case .scholar: "Scholar" }
    }
}

enum WritingPace: String, CaseIterable, Identifiable {
    case unhurried, natural, quick
    var id: Self { self }
    var name: String { rawValue.capitalized }
    var speed: Double { switch self { case .unhurried: 0.6; case .natural: 1; case .quick: 2 } }
}

enum WritingInput: String, CaseIterable, Identifiable {
    /// Fingers write until a Pencil is used; from then on they scroll.
    case automatic, pencilOnly, pencilAndFinger
    var id: Self { self }
    var name: String { switch self { case .automatic: "Automatic"; case .pencilOnly: "Pencil only"; case .pencilAndFinger: "Pencil and finger" } }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Everything the writer can adjust, saved as it changes.
@MainActor @Observable
final class Preferences {
    @ObservationIgnored private let defaults: UserDefaults

    var paper: DiaryPaper { didSet { set(paper.rawValue, "paper") } }
    var ruling: DiaryRuling { didSet { set(ruling.rawValue, "ruling") } }
    var penInk: DiaryInk { didSet { set(penInk.rawValue, "penInk") } }
    var penWidth: Double { didSet { set(penWidth, "penWidth") } }
    var input: WritingInput { didSet { set(input.rawValue, "input") } }
    var hasUsedPencil: Bool { didSet { set(hasUsedPencil, "hasUsedPencil") } }

    var hand: PenHand.ID { didSet { set(hand.rawValue, "hand") } }
    var diaryInk: DiaryInk { didSet { set(diaryInk.rawValue, "diaryInk") } }
    var animates: Bool { didSet { set(animates, "animates") } }
    var pace: WritingPace { didSet { set(pace.rawValue, "pace") } }
    var personality: Personality { didSet { set(try? JSONEncoder().encode(personality), "personality") } }

    var remembers: Bool { didSet { set(remembers, "remembers") } }
    var asksBeforeRemembering: Bool { didSet { set(asksBeforeRemembering, "asksBeforeRemembering") } }
    /// Nothing written before this may be recalled. Moved forward when memory is cleared.
    var memoryHorizon: Date { didSet { set(memoryHorizon, "memoryHorizon") } }
    /// Whether an image of hard-to-read writing may be sent to be read.
    var allowsReadingHelp: Bool { didSet { set(allowsReadingHelp, "allowsReadingHelp") } }

    var hasSeenIntroduction: Bool { didSet { set(hasSeenIntroduction, "hasSeenIntroduction") } }
    private(set) var serverAddress: String { didSet { set(serverAddress, "serverAddress") } }
    private(set) var connection: Connection?

    private func set(_ value: Any?, _ key: String) { defaults.set(value, forKey: key) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func pick<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init) ?? fallback
        }
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        paper = pick("paper", .ivory); ruling = pick("ruling", .plain)
        penInk = pick("penInk", .charcoal)
        penWidth = defaults.object(forKey: "penWidth") as? Double ?? 2.6
        input = pick("input", .automatic); hasUsedPencil = flag("hasUsedPencil", false)
        hand = pick("hand", .correspondent); diaryInk = pick("diaryInk", .blueBlack)
        animates = flag("animates", true); pace = pick("pace", .natural)
        personality = defaults.data(forKey: "personality").flatMap { try? JSONDecoder().decode(Personality.self, from: $0) } ?? Personality()
        remembers = flag("remembers", true); asksBeforeRemembering = flag("asksBeforeRemembering", true)
        memoryHorizon = defaults.object(forKey: "memoryHorizon") as? Date ?? .distantPast
        allowsReadingHelp = flag("allowsReadingHelp", true)
        hasSeenIntroduction = flag("hasSeenIntroduction", false)
        let address = defaults.string(forKey: "serverAddress") ?? ""
        serverAddress = address
        connection = Connection(address: address, token: Keychain.token() ?? "")
    }

    var fingersWrite: Bool {
        switch input { case .automatic: !hasUsedPencil; case .pencilOnly: false; case .pencilAndFinger: true }
    }

    func connect(_ connection: Connection) throws {
        try Keychain.setToken(connection.token)
        serverAddress = connection.url.absoluteString
        self.connection = connection
    }

    func disconnect() {
        try? Keychain.setToken(nil)
        connection = nil
    }
}

/// Keeps the diary's access token in the system keychain, on this iPad only.
enum Keychain {
    struct Failure: Error { let status: OSStatus }

    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "EnchantedDiary", kSecAttrAccount: "server-token",
    ]

    static func token() -> String? {
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return (result as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    static func setToken(_ token: String?) throws {
        SecItemDelete(item as CFDictionary)
        guard let token else { return }
        var attributes = item
        attributes[kSecValueData] = Data(token.utf8)
        attributes[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}

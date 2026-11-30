import AppKit
import CryptoKit
import Foundation
import IOKit
import Observation
import Security

/// Everything Pro adds. Pro is NEW features only: nothing that ships free is ever locked
/// (claude/pro-plan.md → "Everything you can do by hand stays free, forever").
enum ProFeature: String, CaseIterable, Identifiable {
    case agents, automations, lyrics, wardrobe, games, themes, sync

    var id: Self { self }

    var title: String {
        switch self {
        case .agents: "Agent Island"
        case .automations: "Automations"
        case .lyrics: "Synced lyrics"
        case .wardrobe: "Pip Wardrobe"
        case .games: "More games"
        case .themes: "Glass themes"
        case .sync: "Sync your Macs"
        }
    }

    var symbol: String {
        switch self {
        case .agents: "terminal"
        case .automations: "wand.and.stars"
        case .lyrics: "quote.bubble"
        case .wardrobe: "tshirt"
        case .games: "gamecontroller"
        case .themes: "paintpalette"
        case .sync: "arrow.triangle.2.circlepath.icloud"
        }
    }

    var blurb: String {
        switch self {
        case .agents: "Claude Code and Codex in the notch: see what they're doing, approve requests, hear when they finish."
        case .automations: "Saved presets like “Under 10 MB” and watch folders that compress new screenshots for you."
        case .lyrics: "Lyrics that follow the song on the Music page."
        case .wardrobe: "Hats, seasonal outfits and shiny skins for your pet."
        case .games: "Catch and Hop, two more mini games for the Play page."
        case .themes: "Honey, Ocean, Rose and more tints for the glass."
        case .sync: "Your settings, presets and pet follow you to every Mac, through iCloud Drive."
        }
    }
}

/// A signed licence, issued by the licence server after a purchase is checked.
/// Stored in the Keychain; verified offline with the public key below.
struct ProLicense: Codable, Equatable {
    var plan: String            // "pro" | "supporter"
    var email: String
    var seats: Int
    var device: String          // DeviceID.current when issued
    var provider: String        // "lemonsqueezy" | "mayar"
    var instance: String        // seat id, used to free the seat
    var keyHint: String         // last 4 characters of the licence key
    var issued: Date

    var isSupporter: Bool { plan == "supporter" }
    var planTitle: String { isSupporter ? "Supporter" : "Pro" }
}

/// Licence + 14-day trial. One network call at activation (and one to free a seat);
/// nothing phones home after that.
@Observable
@MainActor
final class ProStore {
    static let trialDays = 14

    /// The Cloudflare Worker in server/license-worker. Change after deploying it.
    static let licenseServer = URL(string: "https://goble-license.famaulana.workers.dev")!
    /// Ed25519 public key (raw 32 bytes, base64) printed by `node scripts/pro/make-license-keys.mjs`.
    nonisolated static let publicKeyBase64 = "REPLACE_WITH_PUBLIC_KEY_FROM_make-license-keys"
    static let buyGlobalURL = URL(string: "https://goble.lemonsqueezy.com/buy/pro")!
    static let buyIndonesiaURL = URL(string: "https://famaulana.myr.id/pl/goble-notch-pro")!

    /// Lets App Intents and other non-view code ask "is Pro on?".
    static weak var current: ProStore?

    private(set) var license: ProLicense?
    private(set) var trialStart: Date?
    private(set) var busy = false
    var lastError: String?

    init() {
        if let token = Keychain.read("license"), let lic = Self.verify(token) { license = lic }
        if let raw = Keychain.read("trialStart"), let t = Double(raw) { trialStart = Date(timeIntervalSince1970: t) }
        Self.current = self
    }

    // MARK: State

    var trialDaysLeft: Int {
        guard let trialStart else { return 0 }
        let end = trialStart.addingTimeInterval(Double(Self.trialDays) * 86_400)
        return max(0, Int((end.timeIntervalSinceNow / 86_400).rounded(.up)))
    }

    var isTrialActive: Bool { license == nil && trialDaysLeft > 0 }
    var trialEnded: Bool { license == nil && trialStart != nil && trialDaysLeft == 0 }
    var canStartTrial: Bool { license == nil && trialStart == nil }

    var isPro: Bool {
        #if DEBUG
        // Building it yourself in Debug? Pro is on. Settings → Goble Pro can simulate free.
        if !UserDefaults.standard.bool(forKey: "pro.simulateFree") { return true }
        #endif
        return license != nil || isTrialActive
    }

    func has(_ feature: ProFeature) -> Bool { isPro }

    /// Supporter licence: golden Pip + a line in the credits.
    var isSupporter: Bool {
        #if DEBUG
        if !UserDefaults.standard.bool(forKey: "pro.simulateFree") { return true }
        #endif
        return license?.isSupporter == true
    }

    /// Supporters who asked to be credited (Settings → Goble Pro → Thank you). Added by hand each release.
    static let supporters: [String] = []

    var statusLine: String {
        if let license { return "\(license.planTitle) · \(license.email)" }
        if isTrialActive { return "Pro trial · \(trialDaysLeft) day\(trialDaysLeft == 1 ? "" : "s") left" }
        if trialEnded { return "Free · trial ended" }
        return "Free"
    }

    // MARK: Trial

    func startTrial() {
        guard canStartTrial else { return }
        let now = Date.now
        trialStart = now
        Keychain.write(String(now.timeIntervalSince1970), for: "trialStart")   // survives reinstalls
    }

    /// True once, the first launch after the trial ran out (for the one quiet toast).
    func consumeTrialEndedNotice() -> Bool {
        guard trialEnded, !UserDefaults.standard.bool(forKey: "pro.trialEndNoticeShown") else { return false }
        UserDefaults.standard.set(true, forKey: "pro.trialEndNoticeShown")
        return true
    }

    // MARK: Activate / deactivate

    func activate(key raw: String) async {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        busy = true; lastError = nil
        defer { busy = false }
        do {
            let reply = try await Self.post("activate", ["key": key, "device": DeviceID.current, "deviceName": DeviceID.name])
            guard let token = reply["token"] as? String else {
                lastError = reply["error"] as? String ?? "The licence server didn't accept this key."
                return
            }
            guard let lic = Self.verify(token) else {
                lastError = "The licence couldn't be verified. Please update Goble Notch."
                return
            }
            Keychain.write(token, for: "license")
            license = lic
        } catch {
            lastError = "Couldn't reach the licence server. Check your connection and try again."
        }
    }

    /// Frees this Mac's seat so the key can be used on another Mac.
    func deactivate() async {
        guard license != nil else { return }
        busy = true; lastError = nil
        defer { busy = false }
        if let token = Keychain.read("license") {
            _ = try? await Self.post("deactivate", ["token": token])
        }
        Keychain.delete("license")
        license = nil
    }

    private static func post(_ path: String, _ body: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: licenseServer.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: request)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    // MARK: Verification (offline)

    /// Token = base64url(payload JSON) "." base64url(Ed25519 signature of those payload bytes).
    nonisolated static func verify(_ token: String) -> ProLicense? {
        let parts = token.split(separator: ".")
        guard parts.count == 2,
              let payload = Data(base64URL: String(parts[0])),
              let signature = Data(base64URL: String(parts[1])),
              let keyData = Data(base64Encoded: publicKeyBase64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              key.isValidSignature(signature, for: payload) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let license = try? decoder.decode(ProLicense.self, from: payload),
              license.device == DeviceID.current else { return nil }
        return license
    }
}

// MARK: - Device identity (hashed; the raw hardware UUID never leaves the Mac)

enum DeviceID {
    static let current: String = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
        let digest = SHA256.hash(data: Data(("goble-notch:" + (uuid ?? "unknown")).utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }()

    static var name: String { Host.current().localizedName ?? "Mac" }
}

// MARK: - Keychain (generic passwords, this app only)

enum Keychain {
    private static let service = "app.goble.GobleNotch.pro"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, for account: String) {
        delete(account)
        let attrs: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                                    kSecValueData as String: Data(value.utf8)]
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

extension Data {
    init?(base64URL: String) {
        var s = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        self.init(base64Encoded: s)
    }
}

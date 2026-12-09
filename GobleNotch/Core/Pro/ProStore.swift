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
    var provider: String        // "goble" (our codes) | "lemonsqueezy" | "mayar"
    var instance: String        // seat id, used to free the seat and to renew
    var keyHint: String         // last 4 characters of the licence key
    var issued: Date
    var exp: Date?              // renewed silently via /refresh (docs/LICENSING.md)
    var v: Int?                 // token format version (2 = has exp)

    var isSupporter: Bool { plan == "supporter" }
    var planTitle: String { isSupporter ? "Supporter" : "Pro" }

    /// Tokens from before `exp` existed count as expiring 30 days after issue.
    var expires: Date { exp ?? issued.addingTimeInterval(LicenseTiming.tokenLifetime) }

    func freshness(at now: Date) -> LicenseFreshness {
        if now < expires.addingTimeInterval(-LicenseTiming.renewWindow) { return .fresh }
        if now < expires { return .renewSoon }
        if now < expires.addingTimeInterval(LicenseTiming.graceAfterExpiry) { return .grace }
        return .lapsed
    }
}

/// Where a licence is in its 30-day life. Pro stays on for everything but `.lapsed`.
enum LicenseFreshness: Equatable {
    case fresh          // more than 7 days left: nothing to do
    case renewSoon      // last 7 days: renew quietly (at most once a day)
    case grace          // past exp, server unreachable: Pro stays on for 14 more days
    case lapsed         // past the grace period: Pro off until a renewal gets through
}

enum LicenseTiming {
    static let tokenLifetime: TimeInterval = 30 * 86_400
    static let renewWindow: TimeInterval = 7 * 86_400
    static let graceAfterExpiry: TimeInterval = 14 * 86_400
    static let refreshInterval: TimeInterval = 86_400
}

/// What the licence server answered. `error` is a code (invalid_key, revoked, seats_full,
/// not_activated, rate_limited, upstream_error, server_error…), `message` a readable fallback.
struct LicenseReply: Sendable {
    var status: Int
    var token: String?
    var error: String?
    var message: String?
    var ok: Bool { (200..<300).contains(status) }
}

/// Sends one JSON request to the licence server. Throws only when the server can't be reached.
typealias LicenseTransport = @Sendable (_ path: String, _ body: [String: String]) async throws -> LicenseReply

/// The licence server's addresses, tried in order with the last one that answered first.
/// Moves on to the next address ONLY when a server can't be reached (no connection, DNS, TLS or
/// connection reset, timeout, a non-JSON proxy page). A real answer, even an error such as
/// revoked / invalid_key / seats_full, is final: the same Worker sits behind every address.
final class LicenseServerList: @unchecked Sendable {
    typealias Send = @Sendable (_ server: URL, _ path: String, _ body: [String: String]) async throws -> LicenseReply

    let servers: [URL]
    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var preferred: URL?
    static let defaultsKey = "pro.licenseServer"

    /// `defaults` nil keeps the preference in memory only (tests).
    init(servers: [URL], defaults: UserDefaults?) {
        self.servers = servers
        self.defaults = defaults
        preferred = defaults?.string(forKey: Self.defaultsKey).flatMap(URL.init(string:)).flatMap { servers.contains($0) ? $0 : nil }
    }

    /// Servers in the order they'll be tried: the last one that answered, then the rest as listed.
    var order: [URL] {
        let first = lock.withLock { preferred }
        guard let first else { return servers }
        return [first] + servers.filter { $0 != first }
    }

    func post(_ path: String, _ body: [String: String], send: Send) async throws -> LicenseReply {
        var lastError: Error = URLError(.cannotConnectToHost)
        for server in order {
            do {
                let reply = try await send(server, path, body)
                remember(server)
                return reply
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    private func remember(_ server: URL) {
        let changed: Bool = lock.withLock {
            defer { preferred = server }
            return preferred != server
        }
        if changed { defaults?.set(server.absoluteString, forKey: Self.defaultsKey) }
    }
}

/// Small key/value secret store (the Keychain in the app, memory in tests).
protocol ProSecureStore {
    func read(_ account: String) -> String?
    /// False when the value couldn't be saved (Keychain locked, access denied…).
    @discardableResult func write(_ value: String, for account: String) -> Bool
    func delete(_ account: String)
}

struct KeychainStore: ProSecureStore {
    func read(_ account: String) -> String? { Keychain.read(account) }
    @discardableResult func write(_ value: String, for account: String) -> Bool { Keychain.write(value, for: account) == errSecSuccess }
    func delete(_ account: String) { Keychain.delete(account) }
}

/// Licence + 14-day trial. The licence is verified offline; online calls are activation,
/// freeing a seat, and a quiet renewal in the last week of each 30-day licence.
@Observable
@MainActor
final class ProStore {
    /// Pro is switched off (2026-12-09): every Pro and Supporter feature is free for everyone and
    /// the licence server is shut down. While this is true `isPro` / `isSupporter` / `has(_:)` are
    /// always true, the app never reads the Keychain licence or trial, never contacts the licence
    /// server (no activation, renewal, trial), and every buy / licence / trial UI is hidden.
    /// Set it to false to bring licensing back (the Worker in server/license-worker would need
    /// redeploying first; see docs/LICENSING.md).
    nonisolated static let everythingFree = true

    static let trialDays = 14

    /// The Cloudflare Worker in server/license-worker, reachable at two addresses. Tried in order
    /// (last one that answered first): some ISPs block workers.dev (XL) or have reset famaulana.com
    /// (Linknet). Tokens are Ed25519-signed and verified offline, so a relay can't forge a licence.
    /// scripts/pro/preflight.sh checks every entry is https.
    nonisolated static let licenseServers: [URL] = [
        URL(string: "https://licence.famaulana.com")!,
        URL(string: "https://goble-license.farhanagungmaulana.workers.dev")!,
    ]
    /// Ed25519 public key (raw 32 bytes, base64) printed by `node scripts/pro/make-license-keys.mjs`.
    /// scripts/pro/preflight.sh (run by scripts/release.sh) refuses to ship the placeholder.
    nonisolated static let publicKeyBase64 = "7TViEz7SvECrPfpzl27J0zij2WlV6zixrrTkrV1aQCw="
    /// Creem (merchant of record) payment links; the Worker's /webhook/creem mints and emails the GOBLE code.
    static let buyGlobalURL = URL(string: "https://www.creem.io/payment/prod_38FVcC98AUueKOlQdKrE6g")!
    static let buySupporterGlobalURL = URL(string: "https://www.creem.io/payment/prod_7TDBvccDHS7aTTP7HgPVQf")!
    /// Mayar (QRIS, Rupiah). Hidden until Mayar's purchase lookup is verified end to end (docs/LICENSING.md).
    static let buyIndonesiaURL = URL(string: "https://famaulana.myr.id/pl/goble-notch-pro")!
    static let mayarEnabled = false

    /// Lets App Intents and other non-view code ask "is Pro on?".
    static weak var current: ProStore?

    /// The licence when it's usable (verified and not past its grace period).
    private(set) var license: ProLicense?
    private(set) var trialStart: Date?
    private(set) var busy = false
    var lastError: String?
    /// A short, persistent explanation in Settings → Goble Pro (licence revoked, seat not freed…).
    var notice: String?
    /// Neutral feedback for resend / reset ("If that address bought Goble Pro…").
    var info: String?
    /// Activation said every seat is taken: Settings offers "Free my Macs".
    private(set) var offerReset = false
    /// A reset code was emailed: Settings shows the code field.
    private(set) var resetCodeSent = false

    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let storage: ProSecureStore
    @ObservationIgnored private let transport: LicenseTransport
    @ObservationIgnored private let publicKey: String
    @ObservationIgnored private let device: String
    @ObservationIgnored private var refreshing = false
    /// False while `everythingFree` is on: no Keychain reads, no trial, no server calls.
    @ObservationIgnored let licensingEnabled: Bool

    /// `licensingEnabled` defaults to `!everythingFree`; tests pass true to exercise the licence logic.
    init(now: @escaping () -> Date = { .now },
         storage: ProSecureStore = KeychainStore(),
         transport: @escaping LicenseTransport = ProStore.livePost,
         publicKey: String = ProStore.publicKeyBase64,
         device: String = DeviceID.current,
         registerAsCurrent: Bool = true,
         licensingEnabled: Bool = !ProStore.everythingFree) {
        self.now = now
        self.storage = storage
        self.transport = transport
        self.publicKey = publicKey
        self.device = device
        self.licensingEnabled = licensingEnabled
        if registerAsCurrent { Self.current = self }
        guard licensingEnabled else { return }   // everything free: no licence or trial bookkeeping
        if let token = storage.read("license"), let lic = Self.verify(token, publicKey: publicKey, device: device),
           lic.freshness(at: now()) != .lapsed {
            license = lic
        }
        if let raw = storage.read("trialStart"), let t = Double(raw) { trialStart = Date(timeIntervalSince1970: t) }
    }

    // MARK: State

    var trialDaysLeft: Int {
        guard let trialStart else { return 0 }
        let end = trialStart.addingTimeInterval(Double(Self.trialDays) * 86_400)
        return max(0, Int((end.timeIntervalSince(now()) / 86_400).rounded(.up)))
    }

    var isTrialActive: Bool { license == nil && trialDaysLeft > 0 }
    var trialEnded: Bool { license == nil && trialStart != nil && trialDaysLeft == 0 }
    var canStartTrial: Bool { licensingEnabled && license == nil && trialStart == nil }

    var isPro: Bool {
        if Self.everythingFree { return true }
        #if DEBUG
        // Building it yourself in Debug? Pro is on. Settings → Goble Pro can simulate free.
        if !UserDefaults.standard.bool(forKey: "pro.simulateFree") { return true }
        #endif
        return license != nil || isTrialActive
    }

    func has(_ feature: ProFeature) -> Bool { isPro }

    /// Supporter licence: golden Pip + a line in the credits.
    var isSupporter: Bool {
        if Self.everythingFree { return true }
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
        guard licensingEnabled, canStartTrial else { return }
        let start = now()
        trialStart = start
        storage.write(String(start.timeIntervalSince1970), for: "trialStart")   // survives reinstalls
    }

    /// True once, the first launch after the trial ran out (for the one quiet toast).
    func consumeTrialEndedNotice() -> Bool {
        guard licensingEnabled, trialEnded, !UserDefaults.standard.bool(forKey: "pro.trialEndNoticeShown") else { return false }
        UserDefaults.standard.set(true, forKey: "pro.trialEndNoticeShown")
        return true
    }

    // MARK: Activate / deactivate

    func activate(key raw: String) async {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard licensingEnabled, !key.isEmpty else { return }
        busy = true; lastError = nil; info = nil
        defer { busy = false }
        do {
            let reply = try await transport("activate", ["key": key, "device": device, "deviceName": DeviceID.name])
            guard let token = reply.token else {
                offerReset = reply.error == "seats_full"
                lastError = Self.message(for: reply)
                return
            }
            guard let lic = Self.verify(token, publicKey: publicKey, device: device) else {
                lastError = "The licence couldn't be verified. Please update Goble Notch."
                return
            }
            guard storage.write(token, for: "license") else {
                lastError = Self.keychainError
                return
            }
            storage.delete("lastRefresh")
            license = lic
            notice = nil; offerReset = false; resetCodeSent = false
        } catch {
            lastError = "Couldn't reach the licence server. Check your connection and try again."
        }
    }

    /// Frees this Mac's seat so the key can be used on another Mac. Pro turns off here even when
    /// the server can't be reached; the seat can then be freed with "Free my Macs".
    func deactivate() async {
        guard licensingEnabled, license != nil else { return }
        busy = true; lastError = nil; info = nil
        defer { busy = false }
        var freed = false
        if let token = storage.read("license") {
            freed = (try? await transport("deactivate", ["token": token]))?.ok == true
        }
        storage.delete("license")
        storage.delete("lastRefresh")
        license = nil
        notice = freed ? nil : "Pro is off on this Mac, but its seat couldn't be freed on the server. If activating on another Mac says all seats are taken, use “Free my Macs”."
    }

    // MARK: Renewal (silent, at most once a day, only in the last week or after exp)

    /// Renews the licence when it's within 7 days of expiry (or past it). Offline: keeps Pro until
    /// exp + 14 days. Drops Pro early only when the server explicitly says revoked / invalid.
    /// Returns true when Pro turned on or off, so the caller can start/stop Pro services.
    @discardableResult
    func refreshIfNeeded() async -> Bool {
        let wasPro = license != nil
        guard licensingEnabled, !refreshing,
              let token = storage.read("license"),
              let current = Self.verify(token, publicKey: publicKey, device: device) else { return false }
        let at = now()
        let state = current.freshness(at: at)
        if state == .lapsed { license = nil }      // until a renewal gets through
        guard state != .fresh else { return wasPro != (license != nil) }
        // Daily throttle counts only real server answers, and never holds back a lapsed licence
        // (Pro is already off; trying at each launch/wake is the quickest way back).
        if state != .lapsed, let last = storage.read("lastRefresh").flatMap(Double.init),
           at.timeIntervalSince1970 - last < LicenseTiming.refreshInterval {
            return wasPro != (license != nil)
        }
        refreshing = true
        defer { refreshing = false }
        do {
            let reply = try await transport("refresh", ["token": token])
            storage.write(String(at.timeIntervalSince1970), for: "lastRefresh")
            if let fresh = reply.token, let lic = Self.verify(fresh, publicKey: publicKey, device: device) {
                // Use it this session even if saving fails; the old token still renews next time.
                license = lic
                notice = storage.write(fresh, for: "license") ? nil : Self.keychainError
            } else if let code = reply.error, Self.rejectingCodes.contains(code) {
                storage.delete("license")
                license = nil
                notice = Self.removedNotice(for: code)
            }
            // rate_limited / upstream_error / server_error: keep the licence, try again tomorrow.
        } catch {
            // Offline: nothing changes; `.grace` keeps Pro on, `.lapsed` already turned it off.
        }
        return wasPro != (license != nil)
    }

    nonisolated static let keychainError = "Couldn't save the licence in the Keychain. Unlock your login keychain (Keychain Access) and try again."

    /// Server answers that mean "this Mac's licence is really gone", not "try later".
    nonisolated static let rejectingCodes: Set<String> = ["revoked", "invalid_key", "not_activated"]

    nonisolated static func removedNotice(for code: String) -> String {
        switch code {
        case "revoked": "Goble Pro was turned off on this Mac: the licence was refunded or revoked. If that's a mistake, reply to your receipt email."
        case "not_activated": "Goble Pro was turned off on this Mac because its seat was freed. Paste your key again to reactivate."
        default: "Goble Pro was turned off on this Mac: the licence key is no longer valid. Contact support if that's a mistake."
        }
    }

    // MARK: Self-service: resend key, free my Macs

    /// Emails every key bought with this address. The reply is the same whether or not it bought.
    func resend(email raw: String) async {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard licensingEnabled, !email.isEmpty else { return }
        busy = true; lastError = nil; info = nil
        defer { busy = false }
        do {
            let reply = try await transport("resend", ["email": email])
            if reply.ok { info = "If that address bought Goble Pro, the key is on its way. Check your inbox and spam folder." }
            else { lastError = Self.message(for: reply) }
        } catch {
            lastError = "Couldn't reach the licence server. Check your connection and try again."
        }
    }

    /// Emails a one-time code to the address that bought `key`.
    func requestReset(key raw: String) async {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard licensingEnabled, !key.isEmpty else { return }
        busy = true; lastError = nil; info = nil
        defer { busy = false }
        do {
            let reply = try await transport("reset-request", ["key": key])
            if reply.ok {
                resetCodeSent = true
                info = "We emailed a reset code to the address that bought this key. Paste it below."
            } else {
                lastError = Self.message(for: reply)
            }
        } catch {
            lastError = "Couldn't reach the licence server. Check your connection and try again."
        }
    }

    /// Frees every Mac on `key` with the emailed code, then activates this Mac.
    func reset(key raw: String, code: String) async {
        guard licensingEnabled else { return }
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true; lastError = nil; info = nil
        do {
            let reply = try await transport("reset", ["key": key, "code": code.trimmingCharacters(in: .whitespacesAndNewlines)])
            busy = false
            guard reply.ok else { lastError = Self.message(for: reply); return }
            offerReset = false; resetCodeSent = false
            await activate(key: key)
        } catch {
            busy = false
            lastError = "Couldn't reach the licence server. Check your connection and try again."
        }
    }

    func cancelReset() {
        offerReset = false; resetCodeSent = false; info = nil
    }

    /// Readable text for a server error code.
    nonisolated static func message(for reply: LicenseReply) -> String {
        switch reply.error {
        case "invalid_key": "This licence key isn't valid. Check your receipt email, or use “Email my key” below."
        case "revoked": "This licence was refunded or revoked. If that's a mistake, reply to your receipt email."
        case "seats_full": "This key is already active on all its Macs. Use “Move to another Mac” on one of them, or free them all here."
        case "rate_limited": "Too many tries. Please wait a few minutes and try again."
        case "invalid_code": "That reset code is wrong or has expired. Request a new one."
        case "not_activated": "This Mac's seat was freed. Paste your key again to reactivate."
        case "upstream_error", "server_error": "The licence server had a problem. Please try again in a minute."
        default: reply.message ?? "The licence server didn't accept this key."
        }
    }

    // MARK: Network

    /// Remembers which licence server answered last (UserDefaults), shared by every live request.
    nonisolated static let liveServers = LicenseServerList(servers: licenseServers, defaults: .standard)

    nonisolated static let livePost: LicenseTransport = { path, body in
        // Belt and braces: with everything free the live client never goes online.
        if everythingFree { throw URLError(.cancelled) }
        return try await liveServers.post(path, body, send: send)
    }

    /// One request to one server. Throws when it can't be reached or doesn't answer with our JSON.
    nonisolated static func send(to server: URL, path: String, body: [String: String]) async throws -> LicenseReply {
        var request = URLRequest(url: server.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 12
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // The Worker always answers JSON. Anything else (captive portal, ISP block page, a proxy's
        // 502/503/504 HTML) is as good as offline, so the next server gets a try.
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], !json.isEmpty else {
            throw URLError(.badServerResponse)
        }
        return LicenseReply(status: status, token: json["token"] as? String,
                            error: json["error"] as? String, message: json["message"] as? String)
    }

    // MARK: Verification (offline)

    /// Token = base64url(payload JSON) "." base64url(Ed25519 signature of those payload bytes).
    /// Doesn't judge `exp`: see `ProLicense.freshness(at:)`.
    nonisolated static func verify(_ token: String) -> ProLicense? {
        verify(token, publicKey: publicKeyBase64, device: DeviceID.current)
    }

    nonisolated static func verify(_ token: String, publicKey: String, device: String) -> ProLicense? {
        let parts = token.split(separator: ".")
        guard parts.count == 2,
              let payload = Data(base64URL: String(parts[0])),
              let signature = Data(base64URL: String(parts[1])),
              let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              key.isValidSignature(signature, for: payload) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let license = try? decoder.decode(ProLicense.self, from: payload),
              license.device == device else { return nil }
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

    @discardableResult
    static func write(_ value: String, for account: String) -> OSStatus {
        delete(account)
        let attrs: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                                    kSecValueData as String: Data(value.utf8)]
        return SecItemAdd(attrs as CFDictionary, nil)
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

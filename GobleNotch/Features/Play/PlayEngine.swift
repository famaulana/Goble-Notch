import Foundation
import Observation

enum PetState: Equatable { case napping, idle, happy, eating, walking }

/// Pip, Goble Notch's own pet (original design, drawn in code: no sprite assets to ship),
/// plus a tiny runner game. Needs are computed from timestamps when read — no timers.
@Observable
@MainActor
final class PlayEngine: NotchFeature {
    static var chinHeight: CGFloat { Tokens.Closed.chinHeight }

    private(set) var petState: PetState = .napping
    private(set) var lastFed: Date
    private(set) var lastPetted: Date
    var mode: Mode = .pet
    /// The Play page playground (pet position, ball, food, hearts).
    @ObservationIgnored let world = FetchWorld()
    private(set) var highScores: [Mode: Int]

    enum Mode: String, CaseIterable {
        case pet = "Pip", runner = "Runner", catcher = "Catch", hop = "Hop"
        /// Catch and Hop are Goble Pro → More games.
        var isPro: Bool { self == .catcher || self == .hop }
        var scoreKey: String { self == .runner ? "runner.high" : "game.high.\(rawValue.lowercased())" }
    }

    var page: PageID? { .play }

    init() {
        let d = UserDefaults.standard
        lastFed = d.object(forKey: "pip.fed") as? Date ?? .now
        lastPetted = d.object(forKey: "pip.petted") as? Date ?? .now
        highScores = Dictionary(uniqueKeysWithValues: Mode.allCases.map { ($0, d.integer(forKey: $0.scoreKey)) })
    }

    /// 1 = full, 0 = starving; empties over ~8 h.
    var fullness: Double { max(0, 1 - Date.now.timeIntervalSince(lastFed) / (8 * 3600)) }
    /// Empties over ~4 h without attention.
    var happiness: Double { max(0, 1 - Date.now.timeIntervalSince(lastPetted) / (4 * 3600)) }

    func notchDidChange(open: Bool) {
        petState = open ? .idle : .napping
    }

    func pageWillAppear() { petState = .walking }
    func pageDidDisappear() { petState = .idle }

    func feed() {
        world.feed()
        lastFed = .now
        if !DemoMode.isEnabled { UserDefaults.standard.set(lastFed, forKey: "pip.fed") }
        flash(.eating)
    }

    func pet() {
        world.pat()
        lastPetted = .now
        if !DemoMode.isEnabled { UserDefaults.standard.set(lastPetted, forKey: "pip.petted") }
        flash(.happy)
    }

    /// A fetch or game round counts as attention.
    func played() {
        lastPetted = .now
        if !DemoMode.isEnabled { UserDefaults.standard.set(lastPetted, forKey: "pip.petted") }
    }

    func highScore(for mode: Mode) -> Int { highScores[mode] ?? 0 }

    func report(score: Int, for mode: Mode) {
        played()
        guard score > highScore(for: mode) else { return }
        highScores[mode] = score
        if !DemoMode.isEnabled { UserDefaults.standard.set(score, forKey: mode.scoreKey) }
    }

    private func flash(_ state: PetState) {
        withNotchAnimation(.zonePop) { petState = state }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            withNotchAnimation(.notch) { self?.petState = .walking }
        }
    }
}

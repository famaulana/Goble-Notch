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
    private(set) var highScore: Int

    enum Mode: String, CaseIterable { case pet = "Pip", runner = "Runner" }

    var page: PageID? { .play }

    init() {
        let d = UserDefaults.standard
        lastFed = d.object(forKey: "pip.fed") as? Date ?? .now
        lastPetted = d.object(forKey: "pip.petted") as? Date ?? .now
        highScore = d.integer(forKey: "runner.high")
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
        UserDefaults.standard.set(lastFed, forKey: "pip.fed")
        flash(.eating)
    }

    func pet() {
        world.pat()
        lastPetted = .now
        UserDefaults.standard.set(lastPetted, forKey: "pip.petted")
        flash(.happy)
    }

    /// A fetch or game round counts as attention.
    func played() {
        lastPetted = .now
        UserDefaults.standard.set(lastPetted, forKey: "pip.petted")
    }

    func report(score: Int) {
        guard score > highScore else { return }
        highScore = score
        UserDefaults.standard.set(score, forKey: "runner.high")
    }

    private func flash(_ state: PetState) {
        withNotchAnimation(.zonePop) { petState = state }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            withNotchAnimation(.notch) { self?.petState = .walking }
        }
    }
}

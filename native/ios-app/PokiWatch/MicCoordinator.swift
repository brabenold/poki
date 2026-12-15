//
//  MicCoordinator.swift
//  PokiWatch
//
//  One owner for the microphone: the always-on ear and hold-to-talk both want it, and a watch
//  mic — and a shared audio session — is theirs only one at a time.
//

import Foundation
import Observation

/// Whoever holds the mic. The ear takes it for one window at a time; a thumb on the bear takes it
/// over — the ear's open window ends early rather than fighting the hold for the same file and
/// session. Ownership is a value both sides poll: cheap, and no callbacks to get wrong.
@Observable
final class MicCoordinator {
    enum Owner { case none, ear, hold }
    private(set) var owner: Owner = .none

    /// The ear, at the top of a window. False means a hold is down — wait it out.
    func takeEar() -> Bool {
        guard owner != .hold else { return false }
        owner = .ear
        return true
    }

    /// The ear, at the end of a window (or when a hold takes over mid-window).
    func releaseEar() {
        if owner == .ear { owner = .none }
    }

    /// A thumb just went down on the bear: the mic is the hold's now, whoever had it.
    func takeHold() {
        owner = .hold
    }

    /// The hold is done — recording finished or thrown away.
    func releaseHold() {
        if owner == .hold { owner = .none }
    }

    /// True when the ear's open window has been taken over and should end early.
    var earInterrupted: Bool { owner == .hold }
}

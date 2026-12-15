//
//  AlwaysListen.swift
//  PokiWatch
//
//  The always-on ear: while its switch is on, the watch listens constantly — short windows,
//  one after another — and ships only the ones somebody spoke in.
//

import Foundation
import Observation
import WatchKit

/// Always-on listening, as Poki's phone app has it, brought to the wrist.
///
/// The honest shape of it on watchOS: nothing may transcribe here, and Apple grants extended
/// runtime session types only to workouts, mindfulness and their kin — listening is none of them.
/// So the ear runs while Poki is open on the watch (an untyped extended runtime session keeps it
/// alive when the wrist drops), recording in windows of a few seconds; a window loud enough to
/// have speech in it crosses to the phone. The phone transcribes it, and words that came back go
/// straight into Poki's chat — nobody is watching the wrist to review them, so the review beat is
/// skipped in this mode. Leaving the app — the crown, another app — ends it, and the settings
/// page says so rather than pretending the switch is still doing something.
@Observable
final class AlwaysListen {
    private let link: PhoneLink
    private weak var talk: TalkSession?
    private let mic: MicCoordinator
    @ObservationIgnored private let voice = VoiceCapture()

    private(set) var isOn = false
    /// What the ear is doing, in one line for the toggle's caption.
    private(set) var line = "Off"
    /// How loud right now, 0…1, while a window is open.
    var level: Double { voice.level }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var extended: WKExtendedRuntimeSession?
    @ObservationIgnored private var keeper: RuntimeKeeper?

    init(link: PhoneLink, talk: TalkSession, mic: MicCoordinator) {
        self.link = link
        self.talk = talk
        self.mic = mic
    }

    /// A window loud enough to be worth the trip. −50 dB is silence on a watch mic; speech at the
    /// wrist lands well above 0.25 of that scale, and the hum of a room stays under it.
    private static let speechFloor = 0.28
    /// One window's length: long enough for a sentence to start, short enough that a reply to
    /// something you said isn't minutes late.
    private static let windowSeconds = 5.0

    func start() {
        guard !isOn else { return }
        guard voice.permission == .granted else {
            line = talk?.needsMic == true ? "Allow the mic in Settings" : "Hold the bear once to allow the mic"
            Task { _ = await voice.requestPermission() }
            return
        }
        isOn = true
        line = "Listening…"
        beginExtendedRuntime()
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.isOn {
                // Hold-to-talk owns the mic while a thumb is down: the ear waits it out.
                if self.talk?.isRecording == true || self.talk?.isPressing == true {
                    try? await Task.sleep(for: .milliseconds(400))
                    continue
                }
                await self.window()
            }
        }
    }

    func stop() {
        isOn = false
        strikes = 0
        line = "Off"
        loop?.cancel()
        loop = nil
        Task { @MainActor in await voice.discard() }
        extended?.invalidate()
        extended = nil
    }

    /// One window: record, measure, ship if spoken into. Any failure ends the window, not the ear —
    /// the next window tries again.
    private func window() async {
        guard mic.takeEar() else {
            try? await Task.sleep(for: .milliseconds(400))
            return
        }
        guard voice.start() else {
            mic.releaseEar()
            line = "Mic wouldn't open"
            try? await Task.sleep(for: .seconds(2))
            return
        }
        line = "Listening…"
        // The window in small beats: a thumb going down takes the mic mid-window (the coordinator
        // flips), and the ear hands it over rather than fighting the hold for the same session.
        var waited = 0.0
        var interrupted = false
        while waited < Self.windowSeconds {
            try? await Task.sleep(for: .milliseconds(250))
            waited += 0.25
            if mic.earInterrupted || Task.isCancelled || !isOn { interrupted = true; break }
        }
        if interrupted {
            await voice.discard()
            mic.releaseEar()
            return
        }
        guard let clip = await voice.finish() else { mic.releaseEar(); return }
        mic.releaseEar()
        let loud = voice.peak
        guard loud >= Self.speechFloor else { return }
        guard !Task.isCancelled, isOn else { return }
        line = "Heard something…"
        guard let heard = await link.hear(clip) else {
            guard !Task.isCancelled, isOn else { return }
            line = link.lastError ?? "Didn't catch that"
            try? await Task.sleep(for: .milliseconds(800))
            return
        }
        // The switch may have been flipped while the phone transcribed: nothing ships after
        // shutoff — off means off.
        guard !Task.isCancelled, isOn else { return }
        // Room noise sometimes transcribes to nothing meaningful; a word or two of substance is
        // the bar for spending the owner's chat on it.
        let words = heard.split(separator: " ").count
        guard words >= 2 else {
            line = "Listening…"
            return
        }
        line = "Sending…"
        talk?.sendDirect(heard)
        try? await Task.sleep(for: .milliseconds(600))
        line = "Listening…"
    }

    /// Keeps the app awake when the wrist drops, so the ear keeps listening — the same session
    /// watchOS gives workout apps. Started over when it ends: watchOS ends these sessions on a
    /// timer, and the ear means to go on.
    private func beginExtendedRuntime() {
        keeper = RuntimeKeeper(owner: self)
        let session = WKExtendedRuntimeSession()
        session.delegate = keeper
        extended = session
        session.start()
    }

    /// True while a session is being held or restarted — the keeper reads it.
    fileprivate var running: Bool { isOn }

    /// Sessions that died in a row for a reason a retry can't fix. Two strikes and the ear
    /// stops in the open — a switch that says on while nothing listens is a lie.
    @ObservationIgnored fileprivate var strikes = 0

    fileprivate func restart(_ session: WKExtendedRuntimeSession, reason: WKExtendedRuntimeSessionInvalidationReason) {
        guard isOn else { return }
        extended = nil
        switch reason {
        case .expired:
            // Normal end of a session's time: a fresh one carries on.
            strikes = 0
        case .resignedFrontmost:
            // Poki left the watch face — someone pressed the crown or opened another app. An
            // untyped session can't run then and no retry changes that: the ear stops honestly.
            stop()
            line = "Stopped — reopen Poki on your watch to listen"
            return
        default:
            strikes += 1
            guard strikes < 2 else {
                stop()
                line = "Stopped — reopen Poki on your watch to listen"
                return
            }
        }
        // A short beat, then a fresh session: starting one the instant the last expired is
        // refused, and an ear that stops when the wrist drops is no ear at all.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.isOn else { return }
            self.beginExtendedRuntime()
        }
    }
}

/// The extended runtime session's delegate: restart when the system ends the session.
private final class RuntimeKeeper: NSObject, WKExtendedRuntimeSessionDelegate {
    weak var owner: AlwaysListen?
    init(owner: AlwaysListen) { self.owner = owner }

    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}
    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}
    func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession, didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: (any Error)?) {
        Task { @MainActor in self.owner?.restart(extendedRuntimeSession, reason: reason) }
    }
}

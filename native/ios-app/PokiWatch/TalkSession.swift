//
//  TalkSession.swift
//  PokiWatch
//
//  Hold, talk, let go, review, send — with no opinion about what it looks like.
//  From Harbor's watch (2026-10).
//

import SwiftUI
import Observation

/// The whole hold-to-talk flow, with the drawing taken out: the bear page is a skin over this.
@Observable
final class TalkSession {
    private let link: PhoneLink
    private let mic: MicCoordinator
    @ObservationIgnored private let voice = VoiceCapture()

    /// True between letting go and the words coming back from the phone.
    private(set) var isThinking = false
    /// Whatever just went wrong, held long enough to read.
    private(set) var trouble: String?
    /// Set when the mic still has to be asked for.
    private(set) var needsMic = false
    /// Heard and waiting on you in the panel. Nothing has been sent yet.
    private(set) var pending: String?
    /// Just sent: cleared by the page once it has landed in the chat.
    private(set) var sent: String?
    /// True while a finger is down — the pages above read this to stop the watch paging away mid-press.
    var isPressing = false

    var isRecording: Bool { voice.isRecording }
    /// How loud you are, 0…1. A skin can breathe on this or ignore it.
    var level: Double { voice.level }

    init(link: PhoneLink, mic: MicCoordinator) {
        self.link = link
        self.mic = mic
    }

    // MARK: The gesture

    /// Thumb down and held. Starts the mic, or explains why it can't.
    func begin() {
        switch voice.permission {
        case .granted:
            needsMic = false
            // The mic is the hold's now: the always-on ear's open window ends early rather than
            // fighting this recording for the same session.
            mic.takeHold()
            if !voice.start() {
                mic.releaseHold()
                report("Mic wouldn't open")
            }
        case .unasked:
            // The system prompt takes a moment and this press is over by the time it's answered:
            // this hold is spent asking. The next one records.
            needsMic = true
            Task { _ = await voice.requestPermission() }
        case .denied:
            needsMic = true
        }
    }

    /// Thumb up. Stop, send the clip to the phone for the words, show them, then wait for the arrow.
    func end() {
        guard voice.isRecording else { mic.releaseHold(); return }
        isThinking = true
        Task { @MainActor in
            guard let clip = await voice.finish() else {
                mic.releaseHold()
                isThinking = false
                report("Hold a moment longer")
                return
            }
            mic.releaseHold()
            let heard = await link.hear(clip)
            isThinking = false
            guard let heard else {
                report(link.lastError ?? "Didn't catch that")
                return
            }
            hold(heard)
        }
    }

    /// Typed (or dictated through the system sheet) instead of held: straight into the review beat.
    func typed(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        hold(clean)
    }

    /// Words already transcribed — the always-on listener ships its clips without the review beat,
    /// so this is only for flows that want the panel.
    private func hold(_ text: String) {
        withAnimation(.snappy(duration: 0.45, extraBounce: 0.12)) { pending = text }
    }

    /// The arrow: send it.
    func sendPending() {
        guard let text = pending else { return }
        withAnimation(.snappy(duration: 0.45, extraBounce: 0.08)) { pending = nil; sent = text }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(480))
            let accepted = await link.ask(text)
            if accepted {
                await link.refreshChat()
            } else {
                // The phone refused it (busy on another task): the words go back to the panel
                // rather than vanishing — they were never said to Poki.
                sent = nil
                hold(text)
            }
        }
    }

    /// Send words straight, no panel: the always-on listener's path. A mishear goes anyway — the
    /// whole point of always-on is that nobody is watching the wrist.
    func sendDirect(_ text: String) {
        sent = text
        Task { @MainActor in
            let accepted = await link.ask(text)
            try? await Task.sleep(for: .seconds(2))
            if accepted { await link.refreshChat() }
            sent = nil
        }
    }

    /// The bubble has landed (ChatPage).
    func landed() {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { sent = nil }
    }

    /// The ✕: throw it away. Hold the bear to say it again.
    func editPending() {
        withAnimation(.snappy(duration: 0.4, extraBounce: 0.1)) { pending = nil }
        report("Hold to say it again")
    }

    // MARK: What to say about it

    var statusText: String {
        if isRecording { return "Listening…" }
        if isThinking { return "…" }
        if let trouble { return trouble }
        if needsMic {
            return voice.permission == .denied ? "Allow the mic in Settings" : "Hold again to talk"
        }
        guard link.isActivated else { return "Connecting to your iPhone…" }
        guard link.isReachable else { return "Can't reach your iPhone" }
        switch link.status {
        case .idle:            return "Hold to talk"
        case .sending:         return "Sending…"
        case .sent:            return "Sent"
        case .failed(let why): return why
        }
    }

    var statusColour: Color {
        if trouble != nil { return .orange.opacity(0.95) }
        if isRecording { return .red.opacity(0.9) }
        switch link.status {
        case .failed: return .red.opacity(0.95)
        case .sent:   return .green.opacity(0.95)
        default:      return .white.opacity(0.8)
        }
    }

    private func report(_ message: String) {
        trouble = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            trouble = nil
        }
    }
}

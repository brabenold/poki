#if os(iOS)
import Foundation
import OSLog
import Speech
import WatchConnectivity

/// Poki on Apple Watch: the phone's half. The watch is a remote — it records and the phone hears
/// (Speech) and asks Poki's chat; the answer goes back to the wrist and the exchange lands in the
/// chat here, as a voice task does. The contract is Shared/Watch/WatchWire.swift.
///
/// Started once from PokiApp's init. The session is always up (it's cheap, and the watch needs an
/// answer); there is no switch on the phone — the watch is a companion, as the widgets are.
@MainActor
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()
    private static let log = Logger(subsystem: "nz.zheha.poki", category: "WatchBridge")
    nonisolated(unsafe) private let recognizer = SFSpeechRecognizer()

    /// The owner's chat, installed once at startup. Weak: the app owns it.
    private weak var chat: ChatModel?
    /// Bumped on every change to the chat; rides in the context, and the watch refetches when it moves.
    private var chatVersion = 0
    private var lastSeenRevision: UInt64 = 0
    private var watchTask: Task<Void, Never>?

    static func install(chat: ChatModel) {
        shared.chat = chat
        shared.start()
    }

    private override init() {
        super.init()
    }

    private func start() {
        guard WCSession.isSupported() else { Self.log.info("no WatchConnectivity on this device"); return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        watchChat()
    }

    /// Watches the chat's entries once a second: a bump of the version the watch reads, so it
    /// refetches while a reply grows. Cheap, and it never misses a change the way a fire-and-forget
    /// observation can.
    private func watchChat() {
        watchTask?.cancel()
        watchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                guard let self, let chat = self.chat else { continue }
                if chat.entriesRevision != self.lastSeenRevision {
                    self.lastSeenRevision = chat.entriesRevision
                    self.chatVersion &+= 1
                    self.push()
                }
            }
        }
    }

    // MARK: Out

    /// What the watch should know, kept in the application context: the system holds the latest one
    /// and hands it over whenever the watch app next runs.
    private func push(reply: [String: Any]? = nil) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        guard session.isPaired, session.isWatchAppInstalled else { return }
        var context: [String: Any] = [WatchWire.chatVersion: chatVersion]
        if let reply {
            context[WatchWire.reply] = reply
        } else if let kept = session.applicationContext[WatchWire.reply] {
            context[WatchWire.reply] = kept
        }
        do {
            try session.updateApplicationContext(context)
        } catch {
            Self.log.error("push: failed — \(error.localizedDescription)")
        }
    }

    // MARK: In

    /// Hand words to the chat. True only when the chat took them: a phone mid-task accepts one
    /// task at a time and `send` drops the rest without a sound, so acceptance is checked before
    /// the watch is told its words went in — otherwise the wrist would show the running task's
    /// answer as the answer to a request that never happened.
    private func accept(_ text: String) -> Int? {
        guard let chat else { return nil }
        guard !chat.running, ChatModel.delegatedBusy == nil else { return nil }
        let before = chat.entries.count
        chat.send(spoken: text)
        // Accepted means the words entered the conversation as a delivered row; the busy drop and
        // the delegated-task refusal both fail this.
        guard chat.entries.count > before else { return nil }
        return before
    }

    /// Wait for the task those words started, gather what Poki said, and answer the wrist.
    private func answer(_ text: String, before: Int) async {
        guard let chat else { return }
        // The model loop is fire-and-forget: wait for it to end, then gather what Poki said. The cap
        // keeps a stuck task from holding the wrist's panel forever; partial words still go.
        var waited = 0.0
        try? await Task.sleep(for: .seconds(1))
        while chat.running, waited < 150 {
            try? await Task.sleep(for: .milliseconds(700))
            waited += 0.7
        }
        var words: [String] = []
        for entry in chat.entries.dropFirst(before) {
            if case .poki(let text) = entry.kind { words.append(text) }
        }
        let answer = words.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let final = answer.isEmpty
            ? "Poki is on it — the steps are in the chat on your iPhone."
            : String(answer.prefix(900))
        let reply: [String: Any] = [WatchWire.kind: WatchWire.Kind.reply.rawValue, WatchWire.asked: text,
                                    WatchWire.answer: final, WatchWire.at: Date.now.timeIntervalSince1970 * 1000]
        let session = WCSession.default
        if session.isReachable {
            session.sendMessage(reply, replyHandler: nil) { error in
                Self.log.error("reply: \(error.localizedDescription)")
            }
        }
        push(reply: reply)
        Self.log.info("ask: answered \(final.count) chars after \(waited, format: .fixed(precision: 1))s")
    }

    /// A clip from the wrist → the words. On-device when the recogniser can; the words never leave
    /// the phone. The phone already carries Speech's permission line for dictation.
    nonisolated private func hear(_ audio: Data) async -> [String: Any] {
        guard let recognizer, recognizer.isAvailable else {
            return [WatchWire.error: "Speech isn't available on your iPhone right now"]
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: break
        case .notDetermined:
            let granted = await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            }
            if !granted { return [WatchWire.error: "Open Poki on your iPhone once and allow Speech Recognition"] }
        default:
            return [WatchWire.error: "Allow Speech Recognition for Poki in iPhone Settings"]
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "watch-utterance.m4a")
        do { try audio.write(to: url) } catch { return [WatchWire.error: "Couldn't keep the recording"] }
        defer { try? FileManager.default.removeItem(at: url) }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        return await withCheckedContinuation { c in
            var done = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !done else { return }
                if let result, result.isFinal {
                    done = true
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    c.resume(returning: text.isEmpty ? [WatchWire.error: "Didn't catch that"] : [WatchWire.text: text])
                } else if error != nil {
                    done = true
                    c.resume(returning: [WatchWire.error: "Didn't catch that"])
                }
            }
        }
    }

    /// The chat for the wrist: the newest 40 rows, each with only what the watch draws.
    private func chatRows() -> [String: Any] {
        guard let chat else { return [WatchWire.messages: [], WatchWire.version: chatVersion] }
        var rows: [[String: Any]] = []
        for entry in chat.entries.suffix(40) {
            let sender: String
            let text: String
            switch entry.kind {
            case .you(let words, _): sender = "you"; text = words
            case .poki(let words): sender = "poki"; text = words
            default: continue
            }
            let cut = text.count > 600
            rows.append([
                WatchWire.Row.id: entry.id.uuidString,
                WatchWire.Row.ts: entry.at.timeIntervalSince1970 * 1000,
                WatchWire.Row.sender: sender,
                WatchWire.Row.text: cut ? String(text.prefix(600)) : text,
                WatchWire.Row.cut: cut,
            ])
        }
        return [WatchWire.messages: rows, WatchWire.version: chatVersion]
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        if let error { Self.log.error("activate: \(error.localizedDescription)") }
        Task { @MainActor in self.push() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let kind = message[WatchWire.kind] as? String else { replyHandler([:]); return }
        switch WatchWire.Kind(rawValue: kind) {
        case .ping:
            replyHandler([WatchWire.ok: true])
        case .ask:
            guard let text = (message[WatchWire.text] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                replyHandler([WatchWire.error: "Nothing to send"]); return
            }
            Task { @MainActor in
                guard let before = self.accept(text) else {
                    replyHandler([WatchWire.error: "Poki is busy on your iPhone — try again when it answers"])
                    return
                }
                replyHandler([WatchWire.ok: true])
                await self.answer(text, before: before)
            }
        case .chat:
            Task { @MainActor in replyHandler(self.chatRows()) }
        default:
            replyHandler([:])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        Task {
            let answer = await self.hear(messageData)
            let data = (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()
            replyHandler(data)
        }
    }
}
#endif

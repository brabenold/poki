//
//  PhoneLink.swift
//  PokiWatch
//
//  The watch's half of the wire to the iPhone (WatchConnectivity).
//

import Foundation
import Observation
import WatchConnectivity

/// One link to the phone. Everything the watch knows about the phone's state lives here, so the
/// pages can never disagree about what's happening.
@Observable
final class PhoneLink: NSObject, WCSessionDelegate {
    private(set) var isActivated = false
    private(set) var isReachable = false
    /// The chat, as last fetched from the phone.
    private(set) var rows: [ChatRow] = []
    /// Poki's latest answer: what was asked, what it said, and when — `at` tells a new reply from
    /// the one already shown.
    private(set) var reply: (asked: String, answer: String, at: Double)?
    /// Whatever the last round trip failed with, held long enough to read.
    private(set) var lastError: String?
    /// The chat's version on the phone: when it moves, the chat is refetched.
    private var chatVersion = 0

    enum Status: Equatable {
        case idle, sending, sent, failed(String)
    }
    private(set) var status: Status = .idle

    struct ChatRow: Identifiable, Equatable {
        let id: String
        let sender: String   // "you" or "poki"
        let text: String
        let at: Double
    }

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Out

    /// A clip of audio to the phone for its words.
    func hear(_ clip: URL) async -> String? {
        guard let data = try? Data(contentsOf: clip) else { lastError = "Couldn't read the recording"; return nil }
        guard WCSession.default.isReachable else { lastError = "Can't reach your iPhone"; return nil }
        return await withCheckedContinuation { continuation in
            WCSession.default.sendMessageData(data, replyHandler: { data in
                guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.lastError = "The phone's answer made no sense"
                    continuation.resume(returning: nil)
                    return
                }
                if let text = answer[WatchWire.text] as? String {
                    continuation.resume(returning: text)
                } else {
                    self.lastError = answer[WatchWire.error] as? String ?? "Didn't catch that"
                    continuation.resume(returning: nil)
                }
            }, errorHandler: { error in
                self.lastError = error.localizedDescription
                continuation.resume(returning: nil)
            })
        }
    }

    /// Words for the chat. The ack comes at once; the answer arrives as `reply`. False means the
    /// phone refused the send — busy on another task — and nothing was said to Poki, so the caller
    /// keeps the words rather than dropping them.
    @discardableResult
    func ask(_ text: String) async -> Bool {
        status = .sending
        guard WCSession.default.isReachable else {
            status = .failed("Can't reach your iPhone")
            return false
        }
        let message = [WatchWire.kind: WatchWire.Kind.ask.rawValue, WatchWire.text: text]
        return await withCheckedContinuation { continuation in
            WCSession.default.sendMessage(message, replyHandler: { [weak self] ack in
                Task { @MainActor in
                    if let refused = ack[WatchWire.error] as? String {
                        self?.status = .failed(refused)
                        continuation.resume(returning: false)
                        return
                    }
                    self?.status = .sent
                    continuation.resume(returning: true)
                    try? await Task.sleep(for: .seconds(2))
                    if self?.status == .sent { self?.status = .idle }
                }
            }, errorHandler: { [weak self] error in
                Task { @MainActor in
                    self?.status = .failed(error.localizedDescription)
                    continuation.resume(returning: false)
                }
            })
        }
    }

    /// The chat from the phone, refetched when its version moves.
    func refreshChat() async {
        guard WCSession.default.isReachable else { return }
        let message = [WatchWire.kind: WatchWire.Kind.chat.rawValue]
        WCSession.default.sendMessage(message, replyHandler: { [weak self] answer in
            Task { @MainActor in
                guard let list = answer[WatchWire.messages] as? [[String: Any]] else { return }
                self?.rows = list.compactMap { row in
                    guard let id = row[WatchWire.Row.id] as? String,
                          let sender = row[WatchWire.Row.sender] as? String,
                          let text = row[WatchWire.Row.text] as? String else { return nil }
                    return ChatRow(id: id, sender: sender, text: text,
                                   at: row[WatchWire.Row.ts] as? Double ?? 0)
                }
            }
        }, errorHandler: nil)
    }

    // MARK: In

    private func take(reply payload: [String: Any]) {
        guard let asked = payload[WatchWire.asked] as? String,
              let answer = payload[WatchWire.answer] as? String,
              let at = payload[WatchWire.at] as? Double else { return }
        if reply?.at != at {
            reply = (asked, answer, at)
            Task { @MainActor in await refreshChat() }
        }
    }

    private func take(context: [String: Any]) {
        if let version = context[WatchWire.chatVersion] as? Int, version != chatVersion {
            chatVersion = version
            Task { @MainActor in await refreshChat() }
        }
        if let payload = context[WatchWire.reply] as? [String: Any] {
            take(reply: payload)
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        Task { @MainActor in
            isActivated = activationState == .activated
            isReachable = session.isReachable
            if activationState == .activated {
                take(context: session.receivedApplicationContext)
                await refreshChat()
            }
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            isReachable = session.isReachable
            if session.isReachable { await refreshChat() }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            if (message[WatchWire.kind] as? String) == WatchWire.Kind.reply.rawValue {
                take(reply: message)
            }
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in take(context: applicationContext) }
    }
}

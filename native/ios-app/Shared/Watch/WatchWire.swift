import Foundation

/// The contract between Poki on the iPhone and Poki on the Apple Watch, compiled into both targets
/// so a key can't drift: the watch sends what the phone reads, by name. Modelled on Harbor's watch
/// (2026-10): the wrist records, the phone transcribes (Speech) and asks Poki's chat, and the answer
/// comes back here. Every exchange lands in the chat on the phone too.
enum WatchWire {
    /// What a message is. Every dictionary that crosses carries `kind`.
    enum Kind: String {
        /// Watch → phone, as bytes (`sendMessageData`): a clip of audio; back come the words,
        /// as JSON `{text}` or `{error}`.
        case hear
        /// Watch → phone: words for Poki's chat. Answered at once with `{ok}`; the reply follows
        /// as `reply`.
        case ask
        /// Phone → watch: Poki's answer — `asked`, `answer`, `at`. As a message when the watch is
        /// up, and in the application context always (the latest one, which is the one that matters).
        case reply
        /// Watch → phone: a round trip, for the Settings page. Answered with `{ok}`.
        case ping
        /// Watch → phone: the chat, answered with `messages` and `version`.
        case chat
    }

    // Keys.
    static let kind = "kind"
    static let text = "text"
    static let error = "error"
    static let ok = "ok"
    static let asked = "asked"
    static let answer = "answer"
    /// Milliseconds since 1970. The watch tells a new reply from the one it already showed by this.
    static let at = "at"

    // Application context (phone → watch, latest only): the last reply, and the chat's version.
    static let reply = "reply"
    static let messages = "messages"
    static let version = "version"
    /// Bumped by the phone on every change to the chat; the watch refetches when it moves.
    static let chatVersion = "chatVersion"

    enum Row {
        static let id = "id", ts = "ts", sender = "sender", text = "text"
        /// Its words were cut at 600 characters.
        static let cut = "cut"
    }
}

//
//  PokiWatchApp.swift
//  PokiWatch
//
//  Poki, on the wrist. The watch is a remote for the phone: it records, the phone hears and asks,
//  and the answer comes back here. Modelled on Harbor's watch (2026-10).
//

import SwiftUI

@main
struct PokiWatchApp: App {
    /// One link to the phone, owned here, handed down through the environment.
    @State private var link: PhoneLink
    /// The hold-to-talk flow, shared so every page behaves the same.
    @State private var talk: TalkSession
    /// The always-on listener, off until its switch is flipped.
    @State private var alwaysOn: AlwaysListen

    init() {
        let link = PhoneLink()
        _link = State(initialValue: link)
        let mic = MicCoordinator()
        let talk = TalkSession(link: link, mic: mic)
        _talk = State(initialValue: talk)
        _alwaysOn = State(initialValue: AlwaysListen(link: link, talk: talk, mic: mic))
    }

    /// The page it opens on: 0 talk, 1 chat, 2 settings. `-pokiWatchPage N` in the launch
    /// arguments picks one, for pictures of a page the pager can't be swiped to in a test.
    @State private var page = Int(UserDefaults.standard.string(forKey: "pokiWatchPage") ?? "") ?? 0

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                TabView(selection: $page) {
                    TalkPage().tag(0)
                    ChatPage().tag(1)
                    SettingsPage().tag(2)
                }
                .tabViewStyle(.verticalPage)
                // Paging is a vertical drag, and so is the start of a press: locked while a finger
                // is down or the mic is open, and while the review panel is up.
                .scrollDisabled(talk.isPressing || talk.isRecording || talk.pending != nil)
            }
            .environment(link)
            .environment(talk)
            .environment(alwaysOn)
            .task {
                // `-pokiAlwaysOn 1` starts the ear at launch, for testing the loop hands-free.
                if UserDefaults.standard.string(forKey: "pokiAlwaysOn") == "1" { alwaysOn.start() }
            }
        }
    }
}

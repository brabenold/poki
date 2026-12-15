//
//  TalkPage.swift
//  PokiWatch
//
//  The first page: the bear, alive, and the talk. Hold the bear to talk; flip Always On and it
//  listens constantly. Poki's own blue behind it, as the phone's faces have.
//

import SwiftUI

struct TalkPage: View {
    @Environment(PhoneLink.self) private var link
    @Environment(TalkSession.self) private var talk
    @Environment(AlwaysListen.self) private var alwaysOn

    private var mood: WatchMood {
        if talk.isRecording || alwaysOn.isOn { return .listening }
        if talk.isThinking { return .thinking }
        if link.reply != nil && link.status == .sent { return .speaking }
        if !link.isReachable { return .cantReach }
        return .ready
    }

    /// Poki's blue, read off the bear's faces: the ground they sit on in the phone app.
    private let ground = Color(red: 0.35, green: 0.56, blue: 0.98)

    var body: some View {
        GeometryReader { screen in
            let side = min(screen.size.width, screen.size.height) * 0.62
            ZStack {
                ground.ignoresSafeArea()
                VStack(spacing: 6) {
                    Spacer(minLength: 0)

                    // The bear is the button: hold it and talk. While the review panel is up it steps
                    // back — the panel owns the screen.
                    if talk.pending == nil {
                        BearFace(mood: mood, side: side)
                            .scaleEffect(talk.isRecording ? 1 + talk.level * 0.12 : 1)
                            .animation(.easeOut(duration: 0.12), value: talk.level)
                            // Hold to talk, let go to send — Harbor's proven wrist pattern: the
                            // long-press completing starts the tape, the finger leaving ends it.
                            .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 40) {
                                talk.begin()
                            } onPressingChanged: { pressing in
                                talk.isPressing = pressing
                                if !pressing { talk.end() }
                            }
                            .sensoryFeedback(.impact(weight: .medium), trigger: talk.isRecording) { _, new in new }
                            .sensoryFeedback(.impact(weight: .light), trigger: talk.isRecording) { old, new in old && !new }
                            .accessibilityLabel("Hold to talk to Poki")
                    }

                    // The review panel: what was heard, and the arrow that sends it. Nothing goes
                    // until the arrow — dictation on a wrist mishears things.
                    if let pending = talk.pending {
                        VStack(spacing: 8) {
                            Text(pending)
                                .font(.callout)
                                .multilineTextAlignment(.center)
                                .lineLimit(5)
                                .padding(.horizontal, 4)
                            HStack(spacing: 18) {
                                Button { talk.editPending() } label: {
                                    Image(systemName: "xmark")
                                        .font(.title3.weight(.semibold))
                                        .frame(width: 40, height: 40)
                                }
                                .buttonStyle(.bordered)
                                .tint(.red.opacity(0.85))
                                Button { talk.sendPending() } label: {
                                    Image(systemName: "arrow.up")
                                        .font(.title3.weight(.semibold))
                                        .frame(width: 40, height: 40)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.white)
                                .foregroundStyle(ground)
                            }
                        }
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                    }

                    Text(alwaysOn.isOn && !talk.isRecording && talk.pending == nil ? alwaysOn.line : talk.statusText)
                        .font(.footnote)
                        .foregroundStyle(talk.statusColour)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)

                    // Poki's latest words, one glance: under the status, while there is one.
                    if let reply = link.reply, talk.pending == nil {
                        Text(reply.answer)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.85))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 8)
                    }
                }
            }
        }
        // The clock at the left, as a trailing toolbar item puts it.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Image(systemName: alwaysOn.isOn ? "ear.fill" : "ear")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(alwaysOn.isOn ? 0.95 : 0.4))
            }
        }
    }
}

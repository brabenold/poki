//
//  BearFace.swift
//  PokiWatch
//
//  The bear's face, alive on the wrist: it blinks every few seconds, now and then twice.
//  A trim port of the phone app's BlinkingFace — same cutouts, same eye table, same squeeze.
//

import SwiftUI
import WatchKit

/// The bear's face: the states the watch shows.
enum WatchMood: String {
    case ready, thinking, listening, speaking, hello
    case needsYou = "needs-you"
    case yourTurn = "your-turn"
    case done, tripped, paused
    case cantReach = "cant-reach"
    case checking
    case onYourPhone = "on-your-phone"

    var image: UIImage? { UIImage(named: "PokiBearCutSmall-\(rawValue)") }
    var lids: UIImage? { UIImage(named: "PokiBearLids-\(rawValue)") }

    /// Where the eyes are on each face with open eyes, as fractions of the cutout's side — the table
    /// the phone's scripts/make-bear-blink.py printed, copied across with the cutouts.
    var eyes: [CGRect]? {
        switch self {
        case .hello: [CGRect(x: 0.1562, y: 0.3555, width: 0.2734, height: 0.2852), CGRect(x: 0.4648, y: 0.3281, width: 0.2617, height: 0.2852)]
        case .ready: [CGRect(x: 0.1875, y: 0.3398, width: 0.2852, height: 0.3008), CGRect(x: 0.5195, y: 0.3438, width: 0.2812, height: 0.3047)]
        case .thinking: [CGRect(x: 0.2031, y: 0.2734, width: 0.2734, height: 0.2852), CGRect(x: 0.5195, y: 0.3672, width: 0.2656, height: 0.2773)]
        case .onYourPhone: [CGRect(x: 0.2031, y: 0.3398, width: 0.2695, height: 0.2852), CGRect(x: 0.5195, y: 0.3672, width: 0.2578, height: 0.2891)]
        case .checking: [CGRect(x: 0.1953, y: 0.3438, width: 0.3086, height: 0.3242), CGRect(x: 0.5273, y: 0.4180, width: 0.2539, height: 0.2852)]
        case .needsYou: [CGRect(x: 0.1641, y: 0.3750, width: 0.2578, height: 0.2734), CGRect(x: 0.4609, y: 0.3828, width: 0.2461, height: 0.2695)]
        case .tripped: [CGRect(x: 0.2227, y: 0.4023, width: 0.2695, height: 0.2695), CGRect(x: 0.5078, y: 0.4336, width: 0.2422, height: 0.2539)]
        case .cantReach: [CGRect(x: 0.2383, y: 0.4453, width: 0.2695, height: 0.2461), CGRect(x: 0.5078, y: 0.3945, width: 0.2500, height: 0.2539)]
        case .listening: [CGRect(x: 0.1562, y: 0.3086, width: 0.2539, height: 0.2539), CGRect(x: 0.4258, y: 0.3828, width: 0.2500, height: 0.2656)]
        case .speaking: [CGRect(x: 0.1758, y: 0.3281, width: 0.2812, height: 0.2930), CGRect(x: 0.4883, y: 0.3398, width: 0.2578, height: 0.2852)]
        default: nil
        }
    }
}

/// The bear's face for the watch's state, alive. It fills the square it is given.
struct BearFace: View {
    var mood: WatchMood
    /// The square's side.
    var side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 with the eyes open, 1 shut.
    @State private var shut = 0.0
    @State private var hop = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let eyes = mood.eyes, !reduceMotion, let lids = mood.lids, let face = mood.image {
                Image(uiImage: lids).resizable().interpolation(.high)
                ForEach(eyes.indices, id: \.self) { i in
                    let eye = eyes[i]
                    Image(uiImage: face).resizable().interpolation(.high)
                        .frame(width: side, height: side)
                        .mask(alignment: .topLeading) {
                            Ellipse().frame(width: eye.width * side, height: eye.height * side)
                                .offset(x: eye.minX * side, y: eye.minY * side)
                        }
                        .modifier(EyeShut(shut: shut, anchor: UnitPoint(x: eye.midX, y: eye.minY + eye.height * 0.62)))
                }
            } else if let face = mood.image {
                Image(uiImage: face).resizable().interpolation(.high)
            }
        }
        .frame(width: side, height: side)
        .animation(nil, value: mood)
        .keyframeAnimator(initialValue: 1.0, trigger: hop) { content, scale in
            content.scaleEffect(scale, anchor: .bottom)
        } keyframes: { _ in
            CubicKeyframe(0.9, duration: 0.09)
            SpringKeyframe(1.0, duration: 0.4, spring: .bouncy(duration: 0.4, extraBounce: 0.2))
        }
        .onChange(of: mood) { if !reduceMotion { hop += 1 } }
        .task(id: reduceMotion) { await blink() }
        .accessibilityHidden(true)
    }

    /// Blinks until the view goes: every 2.5 to 5.5 seconds, one time in four twice in a row.
    private func blink() async {
        guard !reduceMotion else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Double.random(in: 2.5...5.5)))
            for _ in 0..<(Int.random(in: 0..<4) == 0 ? 2 : 1) {
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: 0.07)) { shut = 1 }
                try? await Task.sleep(for: .milliseconds(90))
                withAnimation(.easeOut(duration: 0.13)) { shut = 0 }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}

/// One eye closing: squeezed toward its anchor, and over the last few frames darkened to the brown
/// of the sleeping face's line, so the shut eye is a brown line, not a white sliver.
private struct EyeShut: ViewModifier, Animatable {
    var shut: Double
    var anchor: UnitPoint
    var animatableData: Double {
        get { shut }
        set { shut = newValue }
    }

    func body(content: Content) -> some View {
        let dark = max(0, (shut - 0.85) / 0.15)
        content
            .colorMultiply(Color(red: 1 - 0.745 * dark, green: 1 - 0.867 * dark, blue: 1 - 0.902 * dark))
            .scaleEffect(x: 1, y: 1 - 0.92 * shut, anchor: anchor)
    }
}

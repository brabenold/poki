//
//  SettingsPage.swift
//  PokiWatch
//
//  The last page: Always On, and whether the phone is there.
//

import SwiftUI

struct SettingsPage: View {
    @Environment(PhoneLink.self) private var link
    @Environment(AlwaysListen.self) private var alwaysOn

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // The headline switch: listen constantly, the way Poki's phone app can.
                Toggle(isOn: Binding(
                    get: { alwaysOn.isOn },
                    set: { on in on ? alwaysOn.start() : alwaysOn.stop() }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Always On")
                            .font(.headline)
                        Text(alwaysOn.isOn ? alwaysOn.line : "Listen constantly, even hands free")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(Color(red: 0.35, green: 0.56, blue: 0.98))
                .accessibilityIdentifier("alwaysOn.toggle")

                if alwaysOn.isOn {
                    Text("The mic stays open while Poki is open on your watch — even with your wrist down. Say a few words and they go straight to Poki on your iPhone — no holding, no button. Leaving the app stops it.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Divider()

                HStack(spacing: 6) {
                    Circle()
                        .fill(link.isReachable ? .green : .red)
                        .frame(width: 7, height: 7)
                    Text(link.isReachable ? "Connected to your iPhone" : "Can't reach your iPhone")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
        }
    }
}

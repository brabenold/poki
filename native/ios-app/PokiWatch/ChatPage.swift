//
//  ChatPage.swift
//  PokiWatch
//
//  The middle page: the conversation, mirrored from the phone.
//

import SwiftUI

struct ChatPage: View {
    @Environment(PhoneLink.self) private var link

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if link.rows.isEmpty {
                    Text(link.isReachable ? "Nothing yet — hold the bear on the first page and ask." : "Can't reach your iPhone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 24)
                }
                ForEach(link.rows) { row in
                    ChatRowView(row: row)
                }
            }
            .padding(.horizontal, 6)
        }
        .task { await link.refreshChat() }
    }
}

private struct ChatRowView: View {
    let row: PhoneLink.ChatRow

    var body: some View {
        if row.sender == "you" {
            HStack {
                Spacer(minLength: 24)
                Text(row.text)
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(red: 0.35, green: 0.56, blue: 0.98).opacity(0.85), in: .rect(cornerRadius: 14))
                    .foregroundStyle(.white)
            }
        } else {
            HStack(alignment: .top, spacing: 6) {
                BearFace(mood: .ready, side: 22)
                    .padding(.top, 2)
                Text(row.text)
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.white.opacity(0.12), in: .rect(cornerRadius: 14))
                Spacer(minLength: 24)
            }
        }
    }
}

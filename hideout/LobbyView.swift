//
//  LobbyView.swift
//  hideout
//

import SwiftUI

struct LobbyView: View {

    @EnvironmentObject private var ws: WebSocketManager

    var room: GameRoom { ws.room! }

    var body: some View {
        ZStack {
            background

            VStack(spacing: 0) {
                // Header
                VStack(spacing: 6) {
                    Text("ROOM CODE")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                        .tracking(3)

                    Text(room.roomCode)
                        .font(.system(size: 52, weight: .black, design: .monospaced))
                        .foregroundStyle(.white)
                }
                .padding(.top, 60)

                Spacer().frame(height: 8)

                Text("Share this code with your friends")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))

                Spacer().frame(height: 36)

                // Role badge
                RoleBadge(role: ws.myRole)

                Spacer().frame(height: 32)

                // Player list
                VStack(alignment: .leading, spacing: 0) {
                    Text("PLAYERS  \(room.players.count)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                        .tracking(2)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)

                    ForEach(room.players) { player in
                        PlayerRow(player: player, isMe: player.id == ws.myPlayerId)
                        if player.id != room.players.last?.id {
                            Divider().background(Color.white.opacity(0.08))
                        }
                    }
                }
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 24)

                Spacer()

                // Rules summary
                rulesCard
                    .padding(.horizontal, 24)

                Spacer().frame(height: 24)

                // Start / waiting
                if ws.isHost {
                    ActionButton(
                        title: room.players.count < 2 ? "Waiting for players…" : "Start Game",
                        icon: "play.fill",
                        color: room.players.count < 2 ? .gray : .indigo
                    ) {
                        guard room.players.count >= 2 else { return }
                        ws.startGame()
                    }
                    .padding(.horizontal, 24)
                    .disabled(room.players.count < 2)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(.white.opacity(0.6))
                        Text("Waiting for host to start…")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }

                Spacer().frame(height: 40)
            }
        }
    }

    // MARK: - Subviews

    private var background: some View {
        LinearGradient(
            colors: [Color(red: 0.05, green: 0.05, blue: 0.18), .black],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    private var rulesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("How to play", systemImage: "info.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.7))

            VStack(alignment: .leading, spacing: 4) {
                RuleRow(emoji: "🙈", text: "Hider: find a real spot in \(room.hideDuration)s")
                RuleRow(emoji: "🔍", text: "Seekers: follow hot/cold clues")
                RuleRow(emoji: "🎯", text: "Get within 10 m to win")
                RuleRow(emoji: "⏱", text: "Hider wins if not found in \(room.seekDuration / 60) min")
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Supporting views

struct RoleBadge: View {
    let role: PlayerRole?

    var body: some View {
        HStack(spacing: 8) {
            Text(role == .hider ? "🙈" : "🔍")
                .font(.title2)
            Text("You are the \(role?.rawValue.capitalized ?? "…")")
                .font(.headline)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background((role == .hider ? Color.purple : Color.teal).opacity(0.25))
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke((role == .hider ? Color.purple : Color.teal).opacity(0.5), lineWidth: 1)
        )
    }
}

struct PlayerRow: View {
    let player: Player
    let isMe: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(player.role == .hider ? "🙈" : "🔍")
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(player.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    if isMe {
                        Text("you")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.indigo.opacity(0.4))
                            .clipShape(Capsule())
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                Text(player.role?.rawValue.capitalized ?? "Joining…")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
            }

            Spacer()

            if player.isHost {
                Image(systemName: "crown.fill")
                    .foregroundStyle(.yellow.opacity(0.7))
                    .font(.caption)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

struct RuleRow: View {
    let emoji: String
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Text(emoji).font(.caption)
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}

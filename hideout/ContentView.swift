//
//  ContentView.swift
//  hideout
//

import SwiftUI

struct ContentView: View {

    @StateObject private var ws       = WebSocketManager()
    @StateObject private var location = LocationManager()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Route based on game state
            Group {
                if let room = ws.room {
                    switch room.status {
                    case .lobby:
                        LobbyView()
                    case .hiding, .seeking, .gameOver:
                        GameView()
                    }
                } else {
                    MenuView()
                }
            }
            .environmentObject(ws)
            .environmentObject(location)
        }
        .onAppear {
            location.requestPermission()
        }
    }
}

// MARK: - Menu

struct MenuView: View {

    @EnvironmentObject private var ws: WebSocketManager

    @State private var playerName  = ""
    @State private var roomCode    = ""
    @State private var joining     = false
    @State private var connecting  = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            // Logo + title
            VStack(spacing: 12) {
                Image(systemName: "location.fill.viewfinder")
                    .font(.system(size: 72))
                    .foregroundStyle(.white)
                    .symbolEffect(.pulse)

                Text("HIDEOUT")
                    .font(.system(size: 48, weight: .black, design: .rounded))
                    .foregroundStyle(.white)

                Text("Real-world hide & seek")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
            }

            Spacer()

            // Form
            VStack(spacing: 16) {
                HideoutTextField(placeholder: "Your name", text: $playerName)

                if joining {
                    HideoutTextField(
                        placeholder: "Room code (e.g. XKCD)",
                        text: $roomCode
                    )
                    .textInputAutocapitalization(.characters)
                }
            }
            .padding(.horizontal, 32)

            Spacer().frame(height: 32)

            // Buttons
            VStack(spacing: 14) {
                if !joining {
                    ActionButton(title: "Create Game", icon: "plus.circle.fill", color: .indigo) {
                        guard !playerName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        ws.connect()
                        ws.createGame(playerName: playerName.trimmingCharacters(in: .whitespaces))
                    }
                }

                ActionButton(
                    title: joining ? "Join" : "Join Game",
                    icon: "arrow.right.circle.fill",
                    color: .teal
                ) {
                    let name = playerName.trimmingCharacters(in: .whitespaces)
                    let code = roomCode.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    if joining {
                        guard !code.isEmpty else { return }
                        ws.connect()
                        ws.joinGame(roomCode: code, playerName: name)
                    } else {
                        withAnimation { joining = true }
                    }
                }

                if joining {
                    Button("Cancel") {
                        withAnimation { joining = false; roomCode = "" }
                    }
                    .foregroundStyle(.white.opacity(0.5))
                    .font(.subheadline)
                }
            }
            .padding(.horizontal, 32)

            Spacer()

            // Error
            if let err = ws.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 8)
            }
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.07, green: 0.07, blue: 0.15), .black],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }
}

// MARK: - Shared UI Components

struct HideoutTextField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        TextField(placeholder, text: $text)
            .padding()
            .background(Color.white.opacity(0.08))
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.white.opacity(0.15), lineWidth: 1)
            )
    }
}

struct ActionButton: View {
    let title: String
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                Text(title).fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(color)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

#Preview {
    ContentView()
}

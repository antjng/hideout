//
//  GameView.swift
//  hideout
//

import SwiftUI
import MapKit

struct GameView: View {

    @EnvironmentObject private var ws:       WebSocketManager
    @EnvironmentObject private var location: LocationManager

    // Broadcast location to server periodically
    private let locationTimer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch ws.room?.status {
            case .hiding:
                if ws.myRole == .hider {
                    HiderHidingView()
                } else {
                    SeekerWaitingView()
                }
            case .seeking:
                if ws.myRole == .seeker {
                    SeekerHuntingView()
                } else {
                    HiderWaitingView()
                }
            case .gameOver:
                GameOverView()
            default:
                EmptyView()
            }
        }
        .onReceive(locationTimer) { _ in
            guard ws.room?.status == .hiding || ws.room?.status == .seeking,
                  let coord = location.location?.coordinate else { return }
            ws.sendLocation(lat: coord.latitude, lng: coord.longitude)
        }
        .onAppear { location.startUpdating() }
        .onDisappear { location.stopUpdating() }
    }
}

// MARK: - Hider: Hiding Phase

struct HiderHidingView: View {

    @EnvironmentObject private var ws: WebSocketManager
    @State private var elapsed = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var hideDuration: Int { ws.room?.hideDuration ?? 60 }
    private var remaining: Int  { max(0, hideDuration - elapsed) }
    private var progress: Double { Double(elapsed) / Double(hideDuration) }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            // Pulsing icon
            ZStack {
                Circle()
                    .fill(Color.purple.opacity(0.15))
                    .frame(width: 130, height: 130)
                    .scaleEffect(1 + 0.08 * sin(Double(elapsed) * .pi))
                    .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: elapsed)
                Text("🙈")
                    .font(.system(size: 64))
            }

            Spacer().frame(height: 28)

            Text("HIDE NOW!")
                .font(.system(size: 36, weight: .black, design: .rounded))
                .foregroundStyle(.white)

            Text("Seekers will start hunting in…")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.55))
                .padding(.top, 6)

            Spacer().frame(height: 36)

            // Countdown ring
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: 1 - progress)
                    .stroke(Color.purple, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: elapsed)
                Text(formatTime(remaining))
                    .font(.system(size: 44, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
            }
            .frame(width: 160, height: 160)

            Spacer().frame(height: 32)

            tipCard(
                icon: "mappin.and.ellipse",
                text: "Move somewhere unexpected. Once seeking starts, seekers get hot/cold feedback."
            )
            .padding(.horizontal, 32)

            Spacer()
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.12, green: 0.04, blue: 0.20), .black],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .onReceive(timer) { _ in
            if elapsed < hideDuration { elapsed += 1 }
        }
    }
}

// MARK: - Seeker: Waiting for Hide Phase

struct SeekerWaitingView: View {

    @EnvironmentObject private var ws: WebSocketManager
    @State private var elapsed = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var hideDuration: Int { ws.room?.hideDuration ?? 60 }
    private var remaining: Int  { max(0, hideDuration - elapsed) }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Text("🔍")
                .font(.system(size: 72))

            Text("Hider is hiding…")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text("Hunting starts in \(formatTime(remaining))")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.55))
                .monospacedDigit()

            ProgressView(value: Double(elapsed), total: Double(hideDuration))
                .tint(.teal)
                .padding(.horizontal, 60)

            tipCard(
                icon: "eyes",
                text: "Stay put — you'll get hot/cold distance clues once the hunt begins."
            )
            .padding(.horizontal, 32)

            Spacer()
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.02, green: 0.12, blue: 0.18), .black],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .onReceive(timer) { _ in
            if elapsed < hideDuration { elapsed += 1 }
        }
    }
}

// MARK: - Seeker: Hunting Phase

struct SeekerHuntingView: View {

    @EnvironmentObject private var ws:       WebSocketManager
    @EnvironmentObject private var location: LocationManager

    @State private var cameraPosition: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var elapsed = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var seekDuration: Int  { ws.room?.seekDuration ?? 300 }
    private var remaining: Int     { max(0, seekDuration - elapsed) }
    private var otherSeekers: [Player] {
        ws.room?.players.filter { $0.role == .seeker && $0.id != ws.myPlayerId } ?? []
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // ── Map ──────────────────────────────────────────────────────
            Map(position: $cameraPosition) {
                // My location (system dot)
                UserAnnotation()

                // Other seekers
                ForEach(otherSeekers) { seeker in
                    if let coord = seeker.coordinate {
                        Annotation(seeker.name, coordinate: coord) {
                            SeekerPin(name: seeker.name)
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
            .ignoresSafeArea()

            // ── Proximity panel ───────────────────────────────────────────
            VStack(spacing: 0) {
                ProximityPanel(
                    proximity: ws.proximity,
                    remaining: remaining,
                    seekDuration: seekDuration
                )
            }
        }
        .onReceive(timer) { _ in
            if elapsed < seekDuration { elapsed += 1 }
        }
    }
}

// MARK: - Hider: Waiting (Seeking Phase)

struct HiderWaitingView: View {

    @EnvironmentObject private var ws: WebSocketManager
    @State private var elapsed = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var seekDuration: Int { ws.room?.seekDuration ?? 300 }
    private var remaining: Int   { max(0, seekDuration - elapsed) }
    private var seekerCount: Int {
        ws.room?.players.filter { $0.role == .seeker }.count ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            Text("😴")
                .font(.system(size: 72))

            Spacer().frame(height: 20)

            Text("STAY HIDDEN")
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundStyle(.white)

            Text("\(seekerCount) seeker\(seekerCount == 1 ? "" : "s") on the hunt")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.55))
                .padding(.top, 6)

            Spacer().frame(height: 40)

            // Time remaining ring
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.10), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: Double(remaining) / Double(seekDuration))
                    .stroke(
                        Color.teal,
                        style: StrokeStyle(lineWidth: 8, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: elapsed)
                VStack(spacing: 2) {
                    Text(formatTime(remaining))
                        .font(.system(size: 36, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                    Text("remaining")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .frame(width: 160, height: 160)

            Spacer().frame(height: 32)

            tipCard(icon: "eye.slash", text: "Don't move — your location is locked in.")
                .padding(.horizontal, 32)

            Spacer()
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.02, green: 0.12, blue: 0.12), .black],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .onReceive(timer) { _ in
            if elapsed < seekDuration { elapsed += 1 }
        }
    }
}

// MARK: - Game Over

struct GameOverView: View {

    @EnvironmentObject private var ws: WebSocketManager

    @State private var cameraPosition: MapCameraPosition = .automatic

    private var seekersWon: Bool { ws.gameOverWinner == "seekers" }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Map revealing hider's location
            Map(position: $cameraPosition) {
                if let hiderLoc = ws.hiderRevealLocation {
                    Annotation("Hideout", coordinate: hiderLoc.coordinate) {
                        HiderRevealPin()
                    }
                }
                ForEach(ws.room?.players ?? []) { player in
                    if let coord = player.coordinate, player.role == .seeker {
                        Annotation(player.name, coordinate: coord) {
                            SeekerPin(name: player.name)
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .ignoresSafeArea()

            // Result card
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Text(seekersWon ? "🎉" : "🙈")
                        .font(.system(size: 56))
                    Text(seekersWon ? "SEEKERS WIN!" : "HIDER WINS!")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text(seekersWon
                         ? "The hider was found!"
                         : "They stayed hidden until time ran out!")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 12) {
                    ActionButton(title: "Play Again", icon: "arrow.clockwise", color: .indigo) {
                        ws.disconnect()
                    }
                    ActionButton(title: "Leave", icon: "xmark.circle", color: .gray.opacity(0.5)) {
                        ws.disconnect()
                    }
                }
            }
            .padding(24)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .onAppear {
            if let hiderLoc = ws.hiderRevealLocation {
                cameraPosition = .region(MKCoordinateRegion(
                    center: hiderLoc.coordinate,
                    latitudinalMeters: 300,
                    longitudinalMeters: 300
                ))
            }
        }
    }
}

// MARK: - Proximity Panel

struct ProximityPanel: View {
    let proximity: (distance: Double, tier: ProximityTier)?
    let remaining: Int
    let seekDuration: Int

    @State private var pulse = false

    private var tier: ProximityTier { proximity?.tier ?? .searching }
    private var distance: Double    { proximity?.distance ?? 0 }

    var body: some View {
        VStack(spacing: 14) {
            // Tier indicator
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(tierColor.opacity(0.25))
                        .frame(width: 52, height: 52)
                        .scaleEffect(pulse ? 1.18 : 1.0)
                        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
                    Text(tier.emoji)
                        .font(.system(size: 26))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(tier.label)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    if let prox = proximity {
                        Text(String(format: "%.0f m away", prox.distance))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                            .monospacedDigit()
                    } else {
                        Text("Locating…")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }

                Spacer()

                // Timer
                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatTime(remaining))
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    Text("left")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.4))
                }
            }

            // Progress bar (time)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(tierColor)
                        .frame(width: geo.size.width * (Double(remaining) / Double(seekDuration)))
                        .animation(.linear(duration: 1), value: remaining)
                }
            }
            .frame(height: 4)
        }
        .padding(20)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 12)
        .padding(.bottom, 20)
        .onAppear { pulse = true }
    }

    private var tierColor: Color {
        switch tier {
        case .searching:     .blue
        case .gettingWarmer: .yellow
        case .warm:          .orange
        case .hot:           .red
        case .burning:       .red
        case .found:         .green
        }
    }
}

// MARK: - Map annotation views

struct SeekerPin: View {
    let name: String
    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().fill(Color.teal).frame(width: 32, height: 32)
                Image(systemName: "figure.walk")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            Text(name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.teal.opacity(0.85))
                .clipShape(Capsule())
        }
    }
}

struct HiderRevealPin: View {
    @State private var pop = false
    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .fill(Color.purple.opacity(0.25))
                    .frame(width: 52, height: 52)
                    .scaleEffect(pop ? 1.2 : 1.0)
                    .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: pop)
                Circle()
                    .fill(Color.purple)
                    .frame(width: 36, height: 36)
                Text("🙈")
                    .font(.system(size: 20))
            }
            Text("Hideout")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.purple.opacity(0.8))
                .clipShape(Capsule())
        }
        .onAppear { pop = true }
    }
}

// MARK: - Helpers

private func formatTime(_ seconds: Int) -> String {
    let m = seconds / 60
    let s = seconds % 60
    return String(format: "%d:%02d", m, s)
}

@ViewBuilder
private func tipCard(icon: String, text: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
        Image(systemName: icon)
            .foregroundStyle(.white.opacity(0.5))
        Text(text)
            .font(.caption)
            .foregroundStyle(.white.opacity(0.5))
            .fixedSize(horizontal: false, vertical: true)
    }
    .padding(14)
    .background(Color.white.opacity(0.06))
    .clipShape(RoundedRectangle(cornerRadius: 12))
}

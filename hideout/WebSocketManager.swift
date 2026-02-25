//
//  WebSocketManager.swift
//  hideout
//

import Foundation

final class WebSocketManager: ObservableObject {

    // MARK: - Published state

    @Published var room: GameRoom?
    @Published var myPlayerId: String?
    @Published var proximity: (distance: Double, tier: ProximityTier)?
    @Published var gameOverWinner: String?
    @Published var hiderRevealLocation: HiderLocation?
    @Published var errorMessage: String?
    @Published var isConnected = false

    // MARK: - Derived helpers

    var myRole: PlayerRole? {
        guard let id = myPlayerId else { return nil }
        return room?.players.first(where: { $0.id == id })?.role
    }

    var isHost: Bool {
        guard let id = myPlayerId else { return false }
        return room?.players.first(where: { $0.id == id })?.isHost ?? false
    }

    // MARK: - Private

    private var task: URLSessionWebSocketTask?
    private let session = URLSession(configuration: .default)

    // Change to your deployed server address for production.
    private let serverURL = URL(string: "ws://localhost:8765")!

    // MARK: - Connection

    func connect() {
        task = session.webSocketTask(with: serverURL)
        task?.resume()
        isConnected = true
        startReceiving()
    }

    func disconnect() {
        task?.cancel(with: .normalClosure, reason: nil)
        task        = nil
        isConnected = false
        reset()
    }

    private func reset() {
        room                = nil
        myPlayerId          = nil
        proximity           = nil
        gameOverWinner      = nil
        hiderRevealLocation = nil
        errorMessage        = nil
    }

    // MARK: - Outbound

    func createGame(playerName: String) {
        let pid    = UUID().uuidString
        myPlayerId = pid
        send([
            "type":        "join",
            "player_name": playerName,
            "player_id":   pid,
            "create":      true,
        ])
    }

    func joinGame(roomCode: String, playerName: String) {
        let pid    = UUID().uuidString
        myPlayerId = pid
        send([
            "type":        "join",
            "player_name": playerName,
            "player_id":   pid,
            "room_code":   roomCode.uppercased(),
        ])
    }

    func sendLocation(lat: Double, lng: Double) {
        send(["type": "location_update", "lat": lat, "lng": lng])
    }

    func startGame() {
        send(["type": "start_game"])
    }

    // MARK: - Receive loop

    private func startReceiving() {
        Task {
            while isConnected, let task = self.task {
                do {
                    let message = try await task.receive()
                    if case .string(let text) = message {
                        parse(text)
                    }
                } catch {
                    isConnected = false
                    errorMessage = "Connection lost."
                    break
                }
            }
        }
    }

    // MARK: - Parse

    private func parse(_ text: String) {
        guard let data = text.data(using: .utf8),
              let msg  = try? JSONDecoder().decode(WSIncoming.self, from: data)
        else { return }

        switch msg.type {

        case "game_state":
            if let room = msg.room { self.room = room }
            // Server echoes your_id on the first state message after joining
            if let yid = msg.yourId, myPlayerId == nil {
                myPlayerId = yid
            }

        case "proximity_update":
            if let dist = msg.distance, let tierStr = msg.tier {
                proximity = (dist, ProximityTier(rawString: tierStr))
            }

        case "game_over":
            gameOverWinner      = msg.winner
            hiderRevealLocation = msg.hiderLocation
            if let room = msg.room { self.room = room }

        case "error":
            errorMessage = msg.message

        default:
            break
        }
    }

    // MARK: - Send

    private func send(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8),
              let task = self.task else { return }
        Task { try? await task.send(.string(text)) }
    }
}

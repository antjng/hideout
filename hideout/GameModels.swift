//
//  GameModels.swift
//  hideout
//

import Foundation
import CoreLocation

// MARK: - Enums

enum PlayerRole: String, Codable {
    case hider, seeker
}

enum GameStatus: String, Codable {
    case lobby
    case hiding
    case seeking
    case gameOver = "game_over"
}

enum ProximityTier: String {
    case searching
    case gettingWarmer = "getting_warmer"
    case warm
    case hot
    case burning
    case found

    init(rawString: String) {
        self = ProximityTier(rawValue: rawString) ?? .searching
    }

    // Distance bands tuned for a university campus (~1500 m diagonal)
    // found < 15 m | burning < 50 m | hot < 150 m | warm < 350 m | getting_warmer < 700 m
    var label: String {
        switch self {
        case .searching:     "Searching…"
        case .gettingWarmer: "Getting Warmer"
        case .warm:          "Warm"
        case .hot:           "Hot!"
        case .burning:       "Burning!!"
        case .found:         "FOUND!"
        }
    }

    var emoji: String {
        switch self {
        case .searching:     "🔵"
        case .gettingWarmer: "🟡"
        case .warm:          "🟠"
        case .hot:           "🔴"
        case .burning:       "💥"
        case .found:         "🎯"
        }
    }
}

// MARK: - Player

struct Player: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    var role: PlayerRole?
    var lat: Double?
    var lng: Double?
    var isHost: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, role, lat, lng
        case isHost = "is_host"
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lng else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }
}

// MARK: - GameRoom

struct GameRoom: Codable {
    var roomCode: String
    var players: [Player]
    var status: GameStatus
    var winner: String?
    var hideDuration: Int
    var seekDuration: Int

    enum CodingKeys: String, CodingKey {
        case roomCode = "room_code"
        case players, status, winner
        case hideDuration = "hide_duration"
        case seekDuration = "seek_duration"
    }
}

// MARK: - WebSocket messages (inbound)

struct WSIncoming: Codable {
    let type: String
    var yourId: String?
    var room: GameRoom?
    var distance: Double?
    var tier: String?
    var winner: String?
    var hiderLocation: HiderLocation?
    var message: String?

    enum CodingKeys: String, CodingKey {
        case type, room, distance, tier, winner, message
        case yourId       = "your_id"
        case hiderLocation = "hider_location"
    }
}

struct HiderLocation: Codable {
    let lat: Double
    let lng: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }
}

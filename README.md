# Hideout

Real-world multiplayer hide & seek for iOS. One player hides somewhere in the physical world; seekers hunt them down using live GPS tracking and hot/cold proximity feedback — no map pin, just distance.

## Features

- **Room-based matchmaking** — host generates a 4-letter code; anyone on the same server can join
- **Live geolocation** — Core Location streams GPS coordinates to the server every 3 seconds
- **Role assignment** — first player is the Hider, everyone else is a Seeker
- **Two-phase game loop** — hide phase (3 min to reach your spot) → seek phase (15 min to hunt)
- **Proximity detection** — server runs Haversine distance every 6s; seekers receive hot/cold tier feedback without ever seeing the hider's coordinates
- **MapKit seeker view** — seekers see each other's live positions on a map while chasing proximity clues
- **Win conditions** — seekers win by closing within 15m; hider wins if time expires
- **Game over reveal** — hider's exact location is revealed on the map at the end of the round

## Architecture

```
┌──────────────────────────────────────────────────────┐
│                    iOS Clients                       │
│                                                      │
│  ┌────────────┐   ┌────────────┐   ┌────────────┐    │
│  │   Hider    │   │  Seeker 1  │   │  Seeker 2  │    │
│  │  SwiftUI   │   │  SwiftUI   │   │  SwiftUI   │    │
│  └─────┬──────┘   └─────┬──────┘   └─────┬──────┘    │
└────────┼────────────────┼────────────────┼───────────┘
         │  WebSocket     │  WebSocket     │  WebSocket
         └────────────────┬────────────────┘
                          │
              ┌───────────▼───────────┐
              │    Python Server      │
              │  asyncio + websockets │
              │                       │
              │  • Room management    │
              │  • Hide/seek phases   │
              │  • Haversine proximity│
              │  • Coordinate privacy │
              │    (hider pos hidden) │
              └───────────────────────┘
```

### WebSocket message protocol

| Direction | Type | Description |
|---|---|---|
| C → S | `join` | Create or join a room with player name + client UUID |
| C → S | `location_update` | Stream GPS coords during active game |
| C → S | `start_game` | Host triggers game start |
| S → C | `game_state` | Full room snapshot (hider coords stripped for seekers while live) |
| S → C | `proximity_update` | Per-seeker distance + tier (`searching` → `burning`) |
| S → C | `game_over` | Winner + revealed hider location |
| S → C | `error` | Validation or state errors |

### Proximity tiers

Scaled for a university campus (~1500 m diagonal):

| Tier | Distance | Indicator |
|---|---|---|
| Searching | > 700 m | 🔵 |
| Getting Warmer | 350 – 700 m | 🟡 |
| Warm | 150 – 350 m | 🟠 |
| Hot | 50 – 150 m | 🔴 |
| Burning | 15 – 50 m | 💥 |
| Found | < 15 m | 🎯 → seekers win |

## Tech stack

| Layer | Technology |
|---|---|
| iOS client | Swift, SwiftUI, MapKit, Core Location |
| Real-time transport | `URLSessionWebSocketTask` (no third-party dependencies) |
| Backend | Python 3.12, `asyncio`, `websockets` |
| Containerization | Docker |

## Setup

### Backend

**Local:**
```bash
cd backend
pip install -r requirements.txt
python server.py
# Listening on ws://0.0.0.0:8765
```

**Docker:**
```bash
cd backend
docker build -t hideout-server .
docker run -p 8765:8765 hideout-server
```

### iOS

1. Open `hideout.xcodeproj` in Xcode 16+
2. In [WebSocketManager.swift](hideout/WebSocketManager.swift), set `serverURL` to your server's address:
   ```swift
   private let serverURL = URL(string: "ws://YOUR_SERVER_IP:8765")!
   ```
3. Build and run on a physical device (Core Location requires real hardware)
4. Have a second device join with the room code shown in the lobby

### Running tests

```bash
cd backend
pip install -r requirements-dev.txt
pytest test_server.py -v
```

## Project structure

```
hideout/
├── backend/
│   ├── server.py              # WebSocket server — rooms, phases, proximity
│   ├── test_server.py         # Unit + integration tests
│   ├── requirements.txt
│   ├── requirements-dev.txt
│   └── Dockerfile
├── hideout/                   # iOS source
│   ├── hideoutApp.swift
│   ├── GameModels.swift       # Codable data models + proximity tiers
│   ├── LocationManager.swift  # CLLocationManager wrapper
│   ├── WebSocketManager.swift # URLSessionWebSocketTask client
│   ├── ContentView.swift      # Root navigator + menu screen
│   ├── LobbyView.swift        # Pre-game lobby
│   └── GameView.swift         # All in-game screens (hider + seeker + game over)
└── hideout.xcodeproj/
```

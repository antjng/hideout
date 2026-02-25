#!/usr/bin/env python3
"""
Hideout WebSocket backend
Real-time game room management, proximity detection, and state sync.
"""

import asyncio
import json
import math
import random
import string
import time
import websockets
from websockets import ServerConnection as WebSocketServerProtocol

# ── Constants ────────────────────────────────────────────────────────────────

# Tuned for a university campus (~1.5 km diagonal — e.g. McMaster)
FOUND_RADIUS_M     = 15    # seeker wins if within 15 m of hider
PROXIMITY_INTERVAL = 6     # seconds between proximity broadcasts
HIDE_DURATION      = 180   # 3 min for hider to reach their spot
SEEK_DURATION      = 900   # 15 min for seekers to hunt campus-wide

# ── In-memory store ──────────────────────────────────────────────────────────

rooms: dict[str, dict]          = {}
ws_to_room: dict[object, str]   = {}
ws_to_player: dict[object, str] = {}


# ── Room helpers ─────────────────────────────────────────────────────────────

def _new_room(code: str, host_id: str, host_name: str) -> dict:
    return {
        "room_code":        code,
        "status":           "lobby",      # lobby | hiding | seeking | game_over
        "players":          {
            host_id: _new_player(host_id, host_name, role="hider", is_host=True)
        },
        "winner":           None,
        "hide_duration":    HIDE_DURATION,
        "seek_duration":    SEEK_DURATION,
        "phase_end":        None,
        "proximity_task":   None,
        "hide_task":        None,
    }


def _new_player(pid: str, name: str, role: str, is_host: bool) -> dict:
    return {
        "id":      pid,
        "name":    name,
        "role":    role,
        "lat":     None,
        "lng":     None,
        "is_host": is_host,
        "ws":      None,
    }


def _gen_code() -> str:
    while True:
        code = "".join(random.choices(string.ascii_uppercase, k=4))
        if code not in rooms:
            return code


def _serialize_room(room: dict, viewer_role: str | None = None) -> dict:
    """JSON-safe room snapshot. Strips WS refs; hides hider coords from seekers."""
    players = []
    for p in room["players"].values():
        entry = {k: v for k, v in p.items() if k != "ws"}
        # Seekers must not see the hider's coordinates while game is live
        if viewer_role == "seeker" and entry.get("role") == "hider":
            if room["status"] in ("hiding", "seeking"):
                entry["lat"] = None
                entry["lng"] = None
        players.append(entry)
    return {
        "room_code":     room["room_code"],
        "status":        room["status"],
        "players":       players,
        "winner":        room["winner"],
        "hide_duration": room["hide_duration"],
        "seek_duration": room["seek_duration"],
    }


# ── Networking helpers ───────────────────────────────────────────────────────

async def _send(ws: WebSocketServerProtocol, msg: dict) -> None:
    try:
        await ws.send(json.dumps(msg))
    except Exception:
        pass


async def _broadcast(room: dict, msg: dict) -> None:
    coros = [ws.send(json.dumps(msg)) for p in room["players"].values()
             if (ws := p.get("ws")) is not None]
    if coros:
        await asyncio.gather(*coros, return_exceptions=True)


async def _broadcast_state(room: dict) -> None:
    """Send tailored game_state to each player (seekers get hider coords stripped)."""
    for p in room["players"].values():
        ws = p.get("ws")
        if ws is None:
            continue
        payload = {
            "type": "game_state",
            "room": _serialize_room(room, viewer_role=p["role"]),
        }
        await _send(ws, payload)


# ── Distance & proximity ─────────────────────────────────────────────────────

def _haversine(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Great-circle distance in metres."""
    R = 6_371_000
    φ1, φ2 = math.radians(lat1), math.radians(lat2)
    dφ = math.radians(lat2 - lat1)
    dλ = math.radians(lng2 - lng1)
    a = math.sin(dφ / 2) ** 2 + math.cos(φ1) * math.cos(φ2) * math.sin(dλ / 2) ** 2
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _tier(distance: float) -> str:
    """Proximity tiers scaled for a university campus (~1500 m diagonal)."""
    if distance < FOUND_RADIUS_M: return "found"           # < 15 m
    if distance < 50:             return "burning"          # 15 – 50 m
    if distance < 150:            return "hot"              # 50 – 150 m
    if distance < 350:            return "warm"             # 150 – 350 m
    if distance < 700:            return "getting_warmer"   # 350 – 700 m
    return "searching"                                      # > 700 m


# ── Game phase tasks ─────────────────────────────────────────────────────────

async def _proximity_loop(room: dict) -> None:
    """Broadcast per-seeker proximity updates every PROXIMITY_INTERVAL seconds."""
    try:
        while room["status"] == "seeking":
            hider = next(
                (p for p in room["players"].values() if p["role"] == "hider"), None
            )
            if not hider or hider["lat"] is None:
                await asyncio.sleep(PROXIMITY_INTERVAL)
                continue

            for p in room["players"].values():
                if p["role"] != "seeker" or p["ws"] is None:
                    continue
                if p["lat"] is None:
                    continue
                dist = _haversine(p["lat"], p["lng"], hider["lat"], hider["lng"])
                tier = _tier(dist)
                await _send(p["ws"], {
                    "type":     "proximity_update",
                    "distance": round(dist, 1),
                    "tier":     tier,
                })
                if dist < FOUND_RADIUS_M:
                    await _end_game(room, winner="seekers")
                    return

            # Check time limit
            if room["phase_end"] and time.time() > room["phase_end"]:
                await _end_game(room, winner="hider")
                return

            await asyncio.sleep(PROXIMITY_INTERVAL)
    except asyncio.CancelledError:
        pass


async def _hide_phase(room: dict) -> None:
    """Wait hide_duration, then flip to seeking phase."""
    try:
        await asyncio.sleep(room["hide_duration"])
        if room["status"] != "hiding":
            return
        room["status"]    = "seeking"
        room["phase_end"] = time.time() + room["seek_duration"]
        await _broadcast_state(room)
        room["proximity_task"] = asyncio.create_task(_proximity_loop(room))
    except asyncio.CancelledError:
        pass


async def _end_game(room: dict, winner: str) -> None:
    if room["status"] == "game_over":
        return
    room["status"] = "game_over"
    room["winner"] = winner

    # Cancel background tasks
    for key in ("proximity_task", "hide_task"):
        t = room.get(key)
        if t:
            t.cancel()

    hider = next((p for p in room["players"].values() if p["role"] == "hider"), None)
    hider_loc = (
        {"lat": hider["lat"], "lng": hider["lng"]}
        if hider and hider["lat"] is not None else None
    )
    await _broadcast(room, {
        "type":           "game_over",
        "winner":         winner,
        "hider_location": hider_loc,
        "room":           _serialize_room(room),
    })


# ── Message handlers ─────────────────────────────────────────────────────────

async def _handle_join(ws: WebSocketServerProtocol, data: dict) -> str | None:
    name      = (data.get("player_name") or "Player")[:20]
    player_id = (data.get("player_id")   or str(id(ws)))
    code      = (data.get("room_code")   or "").upper().strip()
    create    = data.get("create", False)

    if create or not code:
        # Host creates a new room; they are always the hider
        code  = _gen_code()
        room  = _new_room(code, player_id, name)
        room["players"][player_id]["ws"] = ws
        rooms[code]            = room
        ws_to_room[ws]         = code
        ws_to_player[ws]       = player_id
        await _send(ws, {
            "type":      "game_state",
            "your_id":   player_id,
            "room":      _serialize_room(room, viewer_role="hider"),
        })
        return code

    # Join existing room
    if code not in rooms:
        await _send(ws, {"type": "error", "message": "Room not found."})
        return None
    room = rooms[code]
    if room["status"] != "lobby":
        await _send(ws, {"type": "error", "message": "Game already in progress."})
        return None

    player = _new_player(player_id, name, role="seeker", is_host=False)
    player["ws"]                  = ws
    room["players"][player_id]    = player
    ws_to_room[ws]                = code
    ws_to_player[ws]              = player_id

    # Broadcast updated lobby to all players
    for p in room["players"].values():
        pws = p.get("ws")
        if pws is None:
            continue
        await _send(pws, {
            "type":    "game_state",
            "your_id": p["id"],
            "room":    _serialize_room(room, viewer_role=p["role"]),
        })
    return code


async def _handle_location_update(player_id: str, data: dict, room: dict) -> None:
    player = room["players"].get(player_id)
    if not player:
        return
    player["lat"] = data.get("lat")
    player["lng"] = data.get("lng")

    # During seeking: broadcast seeker positions (hider coords stripped for seekers)
    if room["status"] in ("hiding", "seeking"):
        await _broadcast_state(room)


async def _handle_start_game(ws: WebSocketServerProtocol, player_id: str, room: dict) -> None:
    host = room["players"].get(player_id)
    if not host or not host["is_host"]:
        await _send(ws, {"type": "error", "message": "Only the host can start."})
        return
    if len(room["players"]) < 2:
        await _send(ws, {"type": "error", "message": "Need at least 2 players."})
        return
    if room["status"] != "lobby":
        return

    room["status"]   = "hiding"
    room["phase_end"] = time.time() + room["hide_duration"]
    await _broadcast_state(room)
    room["hide_task"] = asyncio.create_task(_hide_phase(room))


async def _handle_disconnect(ws: WebSocketServerProtocol) -> None:
    code      = ws_to_room.pop(ws, None)
    player_id = ws_to_player.pop(ws, None)
    if not code or not player_id or code not in rooms:
        return

    room   = rooms[code]
    player = room["players"].get(player_id)
    if player:
        player["ws"] = None

    # Host leaves lobby → close room
    if player and player["is_host"] and room["status"] == "lobby":
        await _broadcast(room, {"type": "error", "message": "Host left. Room closed."})
        del rooms[code]
        return

    # End active game if all non-host players disconnect
    active = [p for p in room["players"].values() if p.get("ws") is not None]
    if not active and room["status"] not in ("lobby", "game_over"):
        await _end_game(room, winner="hider")
        return

    await _broadcast_state(room)


# ── Main handler ─────────────────────────────────────────────────────────────

async def handler(ws: WebSocketServerProtocol) -> None:
    current_room_code: str | None = None
    try:
        async for raw in ws:
            try:
                data = json.loads(raw)
            except json.JSONDecodeError:
                continue

            msg_type = data.get("type")

            if msg_type == "join":
                current_room_code = await _handle_join(ws, data)

            elif msg_type == "location_update" and current_room_code:
                room = rooms.get(current_room_code)
                pid  = ws_to_player.get(ws)
                if room and pid:
                    await _handle_location_update(pid, data, room)

            elif msg_type == "start_game" and current_room_code:
                room = rooms.get(current_room_code)
                pid  = ws_to_player.get(ws)
                if room and pid:
                    await _handle_start_game(ws, pid, room)

            elif msg_type == "ping":
                await _send(ws, {"type": "pong"})

    except websockets.exceptions.ConnectionClosed:
        pass
    finally:
        await _handle_disconnect(ws)


# ── Entry point ───────────────────────────────────────────────────────────────

async def main() -> None:
    print("Hideout server  ws://0.0.0.0:8765")
    async with websockets.serve(handler, "0.0.0.0", 8765):
        await asyncio.Future()   # run forever


if __name__ == "__main__":
    asyncio.run(main())

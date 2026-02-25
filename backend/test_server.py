"""
Tests for Hideout WebSocket server.
Run with:  pytest test_server.py -v
"""

import asyncio
import json
import pytest
import pytest_asyncio
import websockets

from server import (
    _haversine,
    _tier,
    _gen_code,
    _new_room,
    _new_player,
    _serialize_room,
    _end_game,
    rooms,
    ws_to_room,
    ws_to_player,
    FOUND_RADIUS_M,
    HIDE_DURATION,
    SEEK_DURATION,
)


# ── _haversine ────────────────────────────────────────────────────────────────

class TestHaversine:
    def test_same_point_is_zero(self):
        assert _haversine(43.0, -79.0, 43.0, -79.0) == pytest.approx(0.0, abs=0.01)

    def test_known_distance_toronto_hamilton(self):
        # Toronto CN Tower → Hamilton City Hall: ~58 km
        dist = _haversine(43.6426, -79.3871, 43.2557, -79.8711)
        assert 55_000 < dist < 62_000

    def test_known_distance_short(self):
        # ~111 m per 0.001° of latitude at equator
        dist = _haversine(0.0, 0.0, 0.001, 0.0)
        assert 100 < dist < 120

    def test_symmetry(self):
        d1 = _haversine(43.0, -79.0, 44.0, -80.0)
        d2 = _haversine(44.0, -80.0, 43.0, -79.0)
        assert d1 == pytest.approx(d2, rel=1e-9)

    def test_returns_metres_not_km(self):
        # 1 degree lat ≈ 111 km; result should be > 1000
        dist = _haversine(0.0, 0.0, 1.0, 0.0)
        assert dist > 100_000


# ── _tier ─────────────────────────────────────────────────────────────────────

class TestTier:
    """Tier bands scaled for a university campus (~1500 m diagonal)."""

    def test_found(self):
        assert _tier(0)    == "found"
        assert _tier(5)    == "found"
        assert _tier(14.9) == "found"

    def test_boundary_found_to_burning(self):
        # FOUND_RADIUS_M = 15; exactly at boundary → burning
        assert _tier(FOUND_RADIUS_M)     == "burning"
        assert _tier(FOUND_RADIUS_M - 1) == "found"

    def test_burning(self):
        assert _tier(15)   == "burning"
        assert _tier(30)   == "burning"
        assert _tier(49.9) == "burning"

    def test_hot(self):
        assert _tier(50)   == "hot"
        assert _tier(100)  == "hot"
        assert _tier(149.9) == "hot"

    def test_warm(self):
        assert _tier(150)  == "warm"
        assert _tier(250)  == "warm"
        assert _tier(349.9) == "warm"

    def test_getting_warmer(self):
        assert _tier(350)  == "getting_warmer"
        assert _tier(500)  == "getting_warmer"
        assert _tier(699.9) == "getting_warmer"

    def test_searching(self):
        assert _tier(700)   == "searching"
        assert _tier(1_200) == "searching"
        assert _tier(1_500) == "searching"

    def test_all_tiers_covered(self):
        expected = {"found", "burning", "hot", "warm", "getting_warmer", "searching"}
        sample_distances = [5, 20, 80, 200, 500, 1000]
        actual = {_tier(d) for d in sample_distances}
        assert actual == expected


# ── _gen_code ─────────────────────────────────────────────────────────────────

class TestGenCode:
    def test_length(self):
        assert len(_gen_code()) == 4

    def test_uppercase_letters_only(self):
        for _ in range(50):
            code = _gen_code()
            assert code.isupper()
            assert code.isalpha()

    def test_uniqueness(self):
        # Very low probability of collision in 50 draws
        codes = {_gen_code() for _ in range(50)}
        assert len(codes) > 1


# ── _new_room / _new_player ───────────────────────────────────────────────────

class TestNewRoom:
    def test_initial_status_is_lobby(self):
        room = _new_room("ABCD", "pid1", "Alice")
        assert room["status"] == "lobby"

    def test_host_is_hider(self):
        room = _new_room("ABCD", "pid1", "Alice")
        host = room["players"]["pid1"]
        assert host["role"] == "hider"
        assert host["is_host"] is True

    def test_durations(self):
        room = _new_room("ABCD", "pid1", "Alice")
        assert room["hide_duration"] == HIDE_DURATION
        assert room["seek_duration"] == SEEK_DURATION

    def test_no_location_initially(self):
        room = _new_room("ABCD", "pid1", "Alice")
        host = room["players"]["pid1"]
        assert host["lat"] is None
        assert host["lng"] is None


class TestNewPlayer:
    def test_seeker_role(self):
        p = _new_player("p2", "Bob", role="seeker", is_host=False)
        assert p["role"] == "seeker"
        assert p["is_host"] is False

    def test_no_ws_initially(self):
        p = _new_player("p2", "Bob", role="seeker", is_host=False)
        assert p["ws"] is None


# ── _serialize_room ───────────────────────────────────────────────────────────

class TestSerializeRoom:
    def _make_room_with_locations(self):
        room = _new_room("TEST", "h1", "Hider")
        room["players"]["h1"]["lat"] = 43.0
        room["players"]["h1"]["lng"] = -79.0
        room["players"]["s1"] = _new_player("s1", "Seeker", role="seeker", is_host=False)
        room["players"]["s1"]["lat"] = 43.1
        room["players"]["s1"]["lng"] = -79.1
        return room

    def test_no_ws_field_in_output(self):
        room = self._make_room_with_locations()
        serialized = _serialize_room(room)
        for player in serialized["players"]:
            assert "ws" not in player

    def test_hider_coords_stripped_for_seeker_during_seeking(self):
        room = self._make_room_with_locations()
        room["status"] = "seeking"
        serialized = _serialize_room(room, viewer_role="seeker")
        hider = next(p for p in serialized["players"] if p["role"] == "hider")
        assert hider["lat"] is None
        assert hider["lng"] is None

    def test_hider_coords_stripped_for_seeker_during_hiding(self):
        room = self._make_room_with_locations()
        room["status"] = "hiding"
        serialized = _serialize_room(room, viewer_role="seeker")
        hider = next(p for p in serialized["players"] if p["role"] == "hider")
        assert hider["lat"] is None

    def test_hider_sees_own_coords(self):
        room = self._make_room_with_locations()
        room["status"] = "seeking"
        serialized = _serialize_room(room, viewer_role="hider")
        hider = next(p for p in serialized["players"] if p["role"] == "hider")
        assert hider["lat"] == 43.0
        assert hider["lng"] == -79.0

    def test_seeker_coords_always_visible(self):
        room = self._make_room_with_locations()
        room["status"] = "seeking"
        serialized = _serialize_room(room, viewer_role="seeker")
        seeker = next(p for p in serialized["players"] if p["role"] == "seeker")
        assert seeker["lat"] == 43.1
        assert seeker["lng"] == -79.1

    def test_hider_coords_visible_after_game_over(self):
        room = self._make_room_with_locations()
        room["status"] = "game_over"
        serialized = _serialize_room(room, viewer_role="seeker")
        hider = next(p for p in serialized["players"] if p["role"] == "hider")
        # game_over is not in the strip condition → coords should be visible
        assert hider["lat"] == 43.0

    def test_room_code_preserved(self):
        room = self._make_room_with_locations()
        serialized = _serialize_room(room)
        assert serialized["room_code"] == "TEST"


# ── Integration: full game flow via live server ────────────────────────────────

@pytest.mark.asyncio
async def test_create_room_and_join():
    """Host creates room, second client joins; both receive lobby state."""
    from server import handler
    import websockets.server

    async def run():
        async with websockets.serve(handler, "localhost", 0) as server:
            port = server.sockets[0].getsockname()[1]
            url  = f"ws://localhost:{port}"

            async with websockets.connect(url) as host_ws:
                await host_ws.send(json.dumps({
                    "type":        "join",
                    "player_name": "Alice",
                    "player_id":   "alice-uuid",
                    "create":      True,
                }))
                msg  = json.loads(await host_ws.recv())
                assert msg["type"] == "game_state"
                assert msg["room"]["status"] == "lobby"
                code = msg["room"]["room_code"]
                assert len(code) == 4

                async with websockets.connect(url) as seeker_ws:
                    await seeker_ws.send(json.dumps({
                        "type":        "join",
                        "player_name": "Bob",
                        "player_id":   "bob-uuid",
                        "room_code":   code,
                    }))

                    # Both clients receive updated lobby
                    host_update   = json.loads(await host_ws.recv())
                    seeker_update = json.loads(await seeker_ws.recv())

                    assert host_update["type"]   == "game_state"
                    assert seeker_update["type"] == "game_state"
                    assert len(host_update["room"]["players"]) == 2
                    assert len(seeker_update["room"]["players"]) == 2

    await run()


@pytest.mark.asyncio
async def test_join_nonexistent_room_returns_error():
    from server import handler

    async def run():
        async with websockets.serve(handler, "localhost", 0) as server:
            port = server.sockets[0].getsockname()[1]
            async with websockets.connect(f"ws://localhost:{port}") as ws:
                await ws.send(json.dumps({
                    "type":        "join",
                    "player_name": "Eve",
                    "player_id":   "eve-uuid",
                    "room_code":   "ZZZZ",
                }))
                msg = json.loads(await ws.recv())
                assert msg["type"]    == "error"
                assert "not found" in msg["message"].lower()

    await run()


@pytest.mark.asyncio
async def test_only_host_can_start():
    from server import handler

    async def run():
        async with websockets.serve(handler, "localhost", 0) as server:
            port = server.sockets[0].getsockname()[1]
            url  = f"ws://localhost:{port}"

            async with websockets.connect(url) as host_ws:
                await host_ws.send(json.dumps({
                    "type": "join", "player_name": "Host",
                    "player_id": "host-uuid", "create": True,
                }))
                lobby = json.loads(await host_ws.recv())
                code  = lobby["room"]["room_code"]

                async with websockets.connect(url) as seeker_ws:
                    await seeker_ws.send(json.dumps({
                        "type": "join", "player_name": "Seeker",
                        "player_id": "seeker-uuid", "room_code": code,
                    }))
                    await host_ws.recv()   # discard lobby update
                    await seeker_ws.recv() # discard lobby update

                    # Seeker attempts to start — should get an error
                    await seeker_ws.send(json.dumps({"type": "start_game"}))
                    err = json.loads(await seeker_ws.recv())
                    assert err["type"] == "error"

    await run()

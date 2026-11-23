from concurrent.futures import ThreadPoolExecutor
import time

from fastapi.testclient import TestClient
import pytest

from app.main import create_app


@pytest.fixture
def client(tmp_path):
    with TestClient(create_app(tmp_path / "test.sqlite3", demo_mode=True, live_updates=False)) as c:
        yield c


def test_health(client):
    assert client.get("/health").json() == {"status": "ok", "demo_mode": True, "live_updates": False}


def test_contract_and_order(client):
    response = client.get("/api/v1/leaderboard")
    assert response.status_code == 200
    body = response.json()
    assert body["schema_version"] == 1
    assert body["generated_at"]
    assert len(body["entries"]) == 12
    assert [x["rank"] for x in body["entries"]] == list(range(1, 13))
    scores = [x["score"] for x in body["entries"]]
    assert scores == sorted(scores, reverse=True)


def test_existing_database_is_upgraded_to_twelve_seed_players(tmp_path):
    import sqlite3

    db_path = tmp_path / "old-ten-player.sqlite3"
    with sqlite3.connect(db_path) as db:
        db.execute("CREATE TABLE players (player_id TEXT PRIMARY KEY, name TEXT NOT NULL, score INTEGER NOT NULL CHECK(score >= 0), kills INTEGER NOT NULL DEFAULT 0, deaths INTEGER NOT NULL DEFAULT 0)")
        db.executemany("INSERT INTO players (player_id, name, score) VALUES (?, ?, ?)", [
            (f"p{i:02d}", f"Player {i:02d}", 2000 - i * 50) for i in range(1, 11)
        ])
    with TestClient(create_app(db_path, live_updates=False)) as upgraded:
        result = upgraded.get("/api/v1/leaderboard?limit=12").json()
    ids = {entry["player_id"] for entry in result["entries"]}
    assert len(result["entries"]) == 12
    assert {"p11", "p12"}.issubset(ids)


def test_limit(client):
    assert len(client.get("/api/v1/leaderboard?limit=3").json()["entries"]) == 3


@pytest.mark.parametrize("query", ["limit=0", "limit=101", "delay_ms=-1", "delay_ms=10001"])
def test_invalid_parameters(client, query):
    assert client.get("/api/v1/leaderboard?" + query).status_code == 422


def test_simulated_failure(client):
    assert client.get("/api/v1/leaderboard?simulate_error=true").status_code == 503


def test_advance(client):
    before = client.get("/api/v1/leaderboard").json()["entries"]
    assert client.post("/api/v1/demo/advance").status_code == 200
    after = client.get("/api/v1/leaderboard").json()["entries"]
    assert {e["player_id"]: e["score"] for e in before} != {e["player_id"]: e["score"] for e in after}


def test_persistence(tmp_path):
    db = tmp_path / "persist.sqlite3"
    with TestClient(create_app(db, live_updates=False)) as first:
        first.post("/api/v1/demo/advance")
        expected = first.get("/api/v1/leaderboard").json()["entries"]
    with TestClient(create_app(db, live_updates=False)) as second:
        assert second.get("/api/v1/leaderboard").json()["entries"] == expected


def test_demo_disabled(tmp_path):
    with TestClient(create_app(tmp_path / "no-demo.sqlite3", demo_mode=False)) as c:
        assert c.post("/api/v1/demo/advance").status_code == 404
        assert c.get("/api/v1/leaderboard?simulate_error=true").status_code == 200


def test_delay_does_not_block_health(client):
    with ThreadPoolExecutor() as pool:
        slow = pool.submit(client.get, "/api/v1/leaderboard?delay_ms=700")
        time.sleep(0.1)
        start = time.monotonic()
        assert client.get("/health").status_code == 200
        assert time.monotonic() - start < 0.5
        assert slow.result().status_code == 200


def test_live_changes_without_post(tmp_path):
    with TestClient(create_app(tmp_path / "live.sqlite3", live_updates=True, tick_seconds=0.04)) as c:
        before = c.get("/api/v1/leaderboard").json()
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            time.sleep(0.05)
            after = c.get("/api/v1/leaderboard").json()
            if after["revision"] > before["revision"]:
                break
        assert after["revision"] > before["revision"]
        old = {e["player_id"]: e["score"] for e in before["entries"]}
        assert all(e["score"] > old[e["player_id"]] for e in after["entries"])


def test_get_does_not_mutate_when_simulator_off(client):
    a = client.get("/api/v1/leaderboard").json()
    b = client.get("/api/v1/leaderboard").json()
    assert a["revision"] == b["revision"]
    assert a["entries"] == b["entries"]


def test_revision_committed_with_scores(client):
    a = client.get("/api/v1/leaderboard").json()
    result = client.post("/api/v1/demo/advance").json()
    b = client.get("/api/v1/leaderboard").json()
    assert b["revision"] == result["revision"] == a["revision"] + 1


def test_production_disables_live_simulation(tmp_path):
    with TestClient(create_app(tmp_path / "prod.sqlite3", demo_mode=False, live_updates=True)) as c:
        assert c.get("/health").json()["live_updates"] is False
        assert c.get("/api/v1/leaderboard").json()["live_updates"] is False


def test_match_kill_updates_world_leaderboard(client):
    before = client.get("/api/v1/leaderboard?limit=12").json()
    result = client.post("/api/v1/match/kill", json={
        "killer_player_id": "p01", "victim_player_id": "p02", "points": 100
    })
    assert result.status_code == 200
    after = client.get("/api/v1/leaderboard?limit=12").json()
    players = {entry["player_id"]: entry for entry in after["entries"]}
    assert players["p01"]["kills"] == 1
    assert players["p01"]["score"] == 1950
    assert players["p02"]["deaths"] == 1
    assert after["revision"] == before["revision"] + 1


def test_match_kill_rejects_unknown_player(client):
    response = client.post("/api/v1/match/kill", json={
        "killer_player_id": "missing", "victim_player_id": "p02", "points": 100
    })
    assert response.status_code == 404

"""Student template for resilience and API checks.

The example below is complete. Skipped tests are part of the lab; replace
``pytest.skip`` with real assertions. Do not use ``assert True``.
"""
from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.main import create_app


@pytest.fixture
def client(tmp_path):
    database = tmp_path / "student-resilience.sqlite3"
    with TestClient(create_app(database, demo_mode=True, live_updates=False)) as api:
        yield api


def test_health_reports_process_status(client):
    """Example: a real assertion against /health, using an isolated SQLite file."""
    response = client.get("/health")
    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ok"
    assert isinstance(body["demo_mode"], bool)
    assert isinstance(body["live_updates"], bool)


@pytest.mark.skip(reason="TODO assignment 2: HTTP 503 keeps the previous leaderboard consistent")
def test_simulated_503_does_not_change_revision(client):
    """Scenario B. After a successful read, simulate_error must not advance revision or scores."""
    raise NotImplementedError


@pytest.mark.skip(reason="TODO assignment 7: kill transaction updates killer, victim and revision together")
def test_kill_updates_are_visible_together(client):
    """Scenario G. Assert kills, deaths, score and revision from one response."""
    raise NotImplementedError


@pytest.mark.skip(reason="TODO assignment 7: unknown player, self-kill and illegal points leave the database unchanged")
def test_rejected_kill_does_not_mutate_rows(client):
    """Scenario G. Cover 404 and 422 paths and compare the snapshot before and after."""
    raise NotImplementedError


@pytest.mark.skip(reason="TODO assignment 7: concurrent kill posts keep a consistent aggregate")
def test_parallel_kills_preserve_aggregate_consistency(client):
    """Scenario G. Use a controlled parallel load. Do not share the developer SQLite file."""
    raise NotImplementedError


@pytest.mark.skip(reason="TODO assignment 7 research: repeated kill post is counted again")
def test_repeated_kill_post_has_no_idempotency_key(client):
    """Document the current API behaviour. Do not treat a second insert as a transport retry success."""
    raise NotImplementedError

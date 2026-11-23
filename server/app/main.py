"""Live demonstration API. GET reads snapshots; a background task changes scores."""
from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager, contextmanager, suppress
from collections.abc import Iterator
from datetime import datetime, timezone
import logging
import os
from pathlib import Path
import sqlite3

from fastapi import FastAPI, HTTPException, Query
from pydantic import BaseModel

DEFAULT_DB = Path(__file__).resolve().parents[1] / "data" / "leaderboard.sqlite3"
SEED = [("p01", "Aurora", 1850), ("p02", "Vector", 1720),
        ("p03", "Pixel", 1640), ("p04", "Nova", 1580),
        ("p05", "Orbit", 1490), ("p06", "Echo", 1430),
        ("p07", "Quartz", 1360), ("p08", "Comet", 1280),
        ("p09", "Flux", 1190), ("p10", "Atlas", 1100),
        ("p11", "Raven", 1040), ("p12", "Blaze", 980)]


class Entry(BaseModel):
    rank: int
    player_id: str
    name: str
    score: int
    kills: int = 0
    deaths: int = 0


class KillEvent(BaseModel):
    killer_player_id: str
    victim_player_id: str
    points: int = 100


class Leaderboard(BaseModel):
    schema_version: int = 1
    generated_at: str
    revision: int
    live_updates: bool
    entries: list[Entry]


def create_app(db_path: str | Path | None = None, demo_mode: bool | None = None,
               live_updates: bool | None = None, tick_seconds: float = 1.0) -> FastAPI:
    path = Path(db_path or os.getenv("LEADERBOARD_DB", str(DEFAULT_DB)))
    enabled = (os.getenv("DEMO_MODE", "1") == "1") if demo_mode is None else demo_mode
    live = enabled and ((os.getenv("LIVE_UPDATES", "0") == "1") if live_updates is None else live_updates)
    if tick_seconds < 0.02:
        raise ValueError("tick_seconds must be >= 0.02")

    @contextmanager
    def connect() -> Iterator[sqlite3.Connection]:
        connection = sqlite3.connect(path, timeout=5)
        connection.row_factory = sqlite3.Row
        try:
            yield connection
            connection.commit()
        except BaseException:
            connection.rollback()
            raise
        finally:
            connection.close()

    def advance_scores() -> int:
        # One transaction: revision and all rows are committed together.
        with connect() as db:
            db.execute("BEGIN IMMEDIATE")
            db.execute("UPDATE metadata SET revision = revision + 1 WHERE id = 1")
            revision = db.execute("SELECT revision FROM metadata WHERE id = 1").fetchone()[0]
            leader_of_tick = (revision // 3) % len(SEED)
            for index, (player_id, _, _) in enumerate(SEED):
                gain = 12 + index * 3 + ((revision + index * 7) % 5) * 7
                if index == leader_of_tick:
                    gain += 180
                db.execute("UPDATE players SET score = score + ? WHERE player_id = ?", (gain, player_id))
        return revision

    async def simulator():
        while True:
            await asyncio.sleep(tick_seconds)
            try:
                # SQLite writes do not occupy the asyncio event loop.
                await asyncio.to_thread(advance_scores)
            except sqlite3.Error:
                logging.exception("Live simulator: SQLite write failed; retry next tick")

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        path.parent.mkdir(parents=True, exist_ok=True)
        with connect() as db:
            db.execute("CREATE TABLE IF NOT EXISTS players ("
                       "player_id TEXT PRIMARY KEY, name TEXT NOT NULL, "
                       "score INTEGER NOT NULL CHECK(score >= 0), "
                       "kills INTEGER NOT NULL DEFAULT 0, deaths INTEGER NOT NULL DEFAULT 0)")
            # Upgrade databases created by earlier Variant 24 builds.
            columns = {row[1] for row in db.execute("PRAGMA table_info(players)").fetchall()}
            if "kills" not in columns:
                db.execute("ALTER TABLE players ADD COLUMN kills INTEGER NOT NULL DEFAULT 0")
            if "deaths" not in columns:
                db.execute("ALTER TABLE players ADD COLUMN deaths INTEGER NOT NULL DEFAULT 0")
            db.execute("CREATE TABLE IF NOT EXISTS metadata (id INTEGER PRIMARY KEY, revision INTEGER NOT NULL)")
            db.execute("INSERT OR IGNORE INTO metadata VALUES (1, 0)")
            db.executemany("INSERT OR IGNORE INTO players (player_id, name, score) VALUES (?, ?, ?)", SEED)
        task = asyncio.create_task(simulator()) if live else None
        try:
            yield
        finally:
            if task:
                task.cancel()
                with suppress(asyncio.CancelledError):
                    await task

    application = FastAPI(title="ARENA ZERO — Variant 24 API", version="2.1.0", lifespan=lifespan)

    @application.get("/health")
    def health():
        with connect() as db:
            db.execute("SELECT 1")
        return {"status": "ok", "demo_mode": enabled, "live_updates": live}

    @application.get("/api/v1/leaderboard", response_model=Leaderboard)
    async def leaderboard(limit: int = Query(12, ge=1, le=100),
                          delay_ms: int = Query(0, ge=0, le=10000),
                          simulate_error: bool = False):
        if enabled and delay_ms:
            await asyncio.sleep(delay_ms / 1000)
        if enabled and simulate_error:
            raise HTTPException(status_code=503, detail="Demonstration: service unavailable")
        def snapshot():
            with connect() as db:
                db.execute("BEGIN")
                revision = db.execute("SELECT revision FROM metadata WHERE id = 1").fetchone()[0]
                rows = db.execute("SELECT player_id, name, score, kills, deaths FROM players "
                                  "ORDER BY score DESC, kills DESC, player_id ASC LIMIT ?", (limit,)).fetchall()
            return revision, rows
        revision, rows = await asyncio.to_thread(snapshot)
        return Leaderboard(
            generated_at=datetime.now(timezone.utc).isoformat(), revision=revision, live_updates=live,
            entries=[Entry(rank=i + 1, **dict(row)) for i, row in enumerate(rows)],
        )

    @application.post("/api/v1/match/kill")
    def record_kill(event: KillEvent):
        if event.killer_player_id == event.victim_player_id:
            raise HTTPException(status_code=422, detail="Killer and victim must differ")
        if event.points < 0 or event.points > 10000:
            raise HTTPException(status_code=422, detail="Invalid points")
        with connect() as db:
            db.execute("BEGIN IMMEDIATE")
            killer = db.execute("SELECT player_id FROM players WHERE player_id = ?", (event.killer_player_id,)).fetchone()
            victim = db.execute("SELECT player_id FROM players WHERE player_id = ?", (event.victim_player_id,)).fetchone()
            if killer is None or victim is None:
                raise HTTPException(status_code=404, detail="Unknown player ID")
            db.execute("UPDATE players SET kills = kills + 1, score = score + ? WHERE player_id = ?",
                       (event.points, event.killer_player_id))
            db.execute("UPDATE players SET deaths = deaths + 1 WHERE player_id = ?", (event.victim_player_id,))
            db.execute("UPDATE metadata SET revision = revision + 1 WHERE id = 1")
            revision = db.execute("SELECT revision FROM metadata WHERE id = 1").fetchone()[0]
        return {"status": "recorded", "revision": revision, "killer_player_id": event.killer_player_id,
                "victim_player_id": event.victim_player_id, "points": event.points}

    @application.post("/api/v1/demo/advance")
    def advance():
        if not enabled:
            raise HTTPException(status_code=404, detail="Demo mode is disabled")
        return {"status": "updated", "revision": advance_scores()}

    return application


app = create_app()

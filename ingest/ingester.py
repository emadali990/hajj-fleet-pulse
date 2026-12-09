import asyncio
import json
import logging
import re
import time
import os
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

import psycopg
import requests
import websockets

from psycopg.types.json import Jsonb

DB_URL = os.getenv(
    "DATABASE_URL",
    "postgresql://student:student@localhost:5432/transit"
)

SIM_URL = os.getenv("SIM_URL", "http://localhost:8080").rstrip("/")


def _default_ws_url(sim_url: str) -> str:
    parts = urlsplit(sim_url)
    scheme_map = {"https": "wss", "http": "ws", "wss": "wss", "ws": "ws"}
    scheme = scheme_map.get(parts.scheme.lower(), "ws")
    path = f"{parts.path.rstrip('/')}/ws/positions"
    return urlunsplit((scheme, parts.netloc, path, parts.query, ""))


WS_URL = os.getenv("WS_URL", _default_ws_url(SIM_URL))

STATUS_URL = os.getenv("STATUS_URL", f"{SIM_URL}/status")

TOKEN = os.getenv("SIM_TOKEN")

AUTH_HEADERS = (
    {"Authorization": f"Bearer {TOKEN}"}
    if TOKEN else {}
)

BATCH_SIZE = 500
TEST_SECONDS = float(os.getenv("TEST_SECONDS", "inf"))
STATUS_INTERVAL = 60
FINISH_IDLE_SECONDS = float(os.getenv("FINISH_IDLE_SECONDS", "180"))

_TOKEN_QUERY_RE = re.compile(r"(token=)[^&\s\"']+")


def _with_token(url: str, token: str | None) -> str:
    if not token:
        return url
    parts = urlsplit(url)
    query = [
        (k, v)
        for k, v in parse_qsl(parts.query, keep_blank_values=True)
        if k != "token"
    ]
    query.append(("token", token))
    return urlunsplit((parts.scheme, parts.netloc, parts.path, urlencode(query), parts.fragment))


def _redact(value: object) -> str:
    text = _TOKEN_QUERY_RE.sub(r"\1***", str(value))
    if TOKEN:
        text = text.replace(TOKEN, "***")
    return text


class _RedactTokenFilter(logging.Filter):
    def filter(self, record: logging.LogRecord) -> bool:
        record.msg = _redact(record.getMessage())
        record.args = None
        return True


def _ensure_conn(conn):
    if conn is None or conn.closed:
        return psycopg.connect(DB_URL)
    return conn


def _reset_conn(conn, force_close: bool = False):
    if conn is None:
        return None
    try:
        conn.rollback()
    except psycopg.Error:
        pass
    if force_close or conn.closed:
        try:
            conn.close()
        except psycopg.Error:
            pass
        return None
    return conn


def save_status(conn):
    response = requests.get(
        _with_token(STATUS_URL, TOKEN),
        headers=AUTH_HEADERS,
        timeout=10
    )
    response.raise_for_status()
    status = response.json()

    with conn.cursor() as cur:
        if status.get("windowStart") is not None:
            cur.execute("""
                INSERT INTO raw.sim_status (
                    runs, window_start, window_end,
                    run_end, speed_factor, active_buses,
                    run_buses, running, finished, payload
                )
                VALUES (%s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s)
            """, (
                status["runs"],
                status["windowStart"],
                status.get("windowEnd"),
                status.get("runEnd"),
                status["speedFactor"],
                status["activeBuses"],
                status.get("runBuses"),
                status["running"],
                status["finished"],
                Jsonb(status)
            ))
        else:
            logging.info(
                "Simulator has not started a run yet (windowStart is null); waiting..."
            )

        cur.execute("""
            SELECT DISTINCT window_start, runs
            FROM raw.sim_status
            ORDER BY window_start DESC, runs DESC
        """)

        history = cur.fetchall()

    conn.commit()
    return history, status


def save_batch(conn, batch):

    if not batch:
        return

    timestamps = [
        row[1] for row in batch if row[1] is not None
    ]

    with conn.cursor() as cur:

        cur.executemany("""
            INSERT INTO raw.position (
                b_id, st, dt, lt, ln,
                sp, ang, run_no, payload
            )
            VALUES (%s, %s, %s, %s, %s,
                    %s, %s, %s, %s)
        """, batch)

        cur.execute("""
            INSERT INTO raw.load_audit (
                row_count, first_st, last_st
            )
            VALUES (%s, %s, %s)
        """, (
            len(batch),
            min(timestamps) if timestamps else None,
            max(timestamps) if timestamps else None
        ))

    conn.commit()

    print("Saved batch:", len(batch))


async def main():

    from websockets.exceptions import ConnectionClosed, InvalidStatus

    os.makedirs("logs", exist_ok=True)

    token_filter = _RedactTokenFilter()
    stream_handler = logging.StreamHandler()
    stream_handler.addFilter(token_filter)
    file_handler = logging.FileHandler(
        "logs/ingester.log", encoding="utf-8"
    )
    file_handler.addFilter(token_filter)

    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        handlers=[stream_handler, file_handler]
    )

    batch = []
    total = 0
    delay = 1
    start = time.monotonic()
    done = False
    conn = None

    try:
        while not done and time.monotonic() - start < TEST_SECONDS:

            try:
                conn = _ensure_conn(conn)
                history, status = save_status(conn)
                last_status = time.monotonic()

                async with websockets.connect(
                    _with_token(WS_URL, TOKEN),
                    additional_headers=AUTH_HEADERS
                ) as ws:

                    logging.info("Connected to WebSocket")

                    last_save = time.monotonic()
                    last_activity = time.monotonic()

                    while time.monotonic() - start < TEST_SECONDS:

                        now = time.monotonic()

                        if now - last_status >= STATUS_INTERVAL:
                            history, status = save_status(conn)
                            last_status = time.monotonic()
                            print("Simulator status saved.")

                        if not status["finished"]:
                            last_activity = time.monotonic()

                        try:
                            message = await asyncio.wait_for(
                                ws.recv(), timeout=1
                            )

                            delay = 1
                            frame = json.loads(message)

                            positions = frame.get("positions", {})

                            if positions:
                                last_activity = time.monotonic()

                            for key, rec in positions.items():

                                dt = rec.get("dt")

                                run_no = next(
                                    (
                                        run
                                        for window, run in history
                                        if dt is not None
                                        and window <= dt
                                    ),
                                    None
                                )

                                batch.append((
                                    rec.get("bId"),
                                    rec.get("st"),
                                    dt,
                                    rec.get("lt"),
                                    rec.get("ln"),
                                    rec.get("sp"),
                                    rec.get("ang"),
                                    run_no,
                                    Jsonb(rec)
                                ))

                                total += 1

                        except asyncio.TimeoutError:
                            pass

                        if (
                            len(batch) >= BATCH_SIZE
                            or time.monotonic() - last_save >= 1
                        ):
                            save_batch(conn, batch)
                            batch.clear()
                            last_save = time.monotonic()

                        if (
                            status["finished"]
                            and not status["running"]
                            and time.monotonic() - last_activity >= FINISH_IDLE_SECONDS
                        ):
                            logging.info(
                                "Simulation finished successfully."
                            )
                            done = True
                            break

            except (
                ConnectionClosed,
                InvalidStatus,
                OSError,
                TimeoutError,
                requests.exceptions.RequestException,
                psycopg.Error
            ) as error:

                if isinstance(error, psycopg.Error):
                    conn = _reset_conn(
                        conn,
                        force_close=(
                            isinstance(error, psycopg.OperationalError)
                            or (conn is not None and conn.closed)
                        )
                    )
                elif batch:
                    try:
                        conn = _ensure_conn(conn)
                        save_batch(conn, batch)
                        batch.clear()
                    except psycopg.Error as db_err:
                        logging.warning(
                            "Failed to flush batch before reconnect: %s",
                            _redact(db_err)
                        )
                        conn = _reset_conn(conn, force_close=True)

                if isinstance(error, (
                    requests.exceptions.HTTPError,
                    InvalidStatus
                )):
                    if error.response is not None:
                        if error.response.status_code in (401, 403):
                            logging.error(
                                "Access denied. Check SIM_TOKEN."
                            )
                            raise SystemExit(1)

                logging.warning(
                    "Connection lost: %s", _redact(error)
                )

                logging.info(
                    "Reconnecting in %s seconds", delay
                )

                remaining = TEST_SECONDS - (
                    time.monotonic() - start
                )

                if remaining <= 0:
                    break

                await asyncio.sleep(min(delay, remaining))

                delay = min(delay * 2, 30)

    finally:
        if batch:
            try:
                conn = _ensure_conn(conn)
                save_batch(conn, batch)
                batch.clear()
            except psycopg.Error as db_err:
                logging.warning(
                    "Failed to flush final batch: %s",
                    _redact(db_err)
                )
        if conn is not None and not conn.closed:
            conn.close()

    print("Total records saved:", total)


if __name__ == "__main__":
    asyncio.run(main())
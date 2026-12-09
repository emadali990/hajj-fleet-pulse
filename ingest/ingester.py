import asyncio
import json
import time
import os

import psycopg
import requests
import websockets

from psycopg.types.json import Jsonb

DB_URL = os.getenv(
    "DATABASE_URL",
    "postgresql://student:student@localhost:5432/transit"
)

WS_URL = os.getenv(
    "WS_URL", "ws://localhost:8080/ws/positions"
)

STATUS_URL = os.getenv(
    "STATUS_URL", "http://localhost:8080/status"
)

TOKEN = os.getenv("SIM_TOKEN")

AUTH_HEADERS = (
    {"Authorization": f"Bearer {TOKEN}"}
    if TOKEN else {}
)

BATCH_SIZE = 500
TEST_SECONDS = float(os.getenv("TEST_SECONDS", "inf"))
STATUS_INTERVAL = 60


def save_status(conn):
    response = requests.get(STATUS_URL, headers=AUTH_HEADERS, timeout=10)
    response.raise_for_status()
    status = response.json()

    with conn.cursor() as cur:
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

    import logging
    from websockets.exceptions import ConnectionClosed, InvalidStatus

    os.makedirs("logs", exist_ok=True)

    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        handlers=[
            logging.StreamHandler(),
            logging.FileHandler(
                "logs/ingester.log", encoding="utf-8"
            )
        ]
    )

    batch = []
    total = 0
    delay = 1
    start = time.monotonic()
    done = False

    with psycopg.connect(DB_URL) as conn:

        try:
            while not done and time.monotonic() - start < TEST_SECONDS:

                try:
                    history, status = save_status(conn)
                    last_status = time.monotonic()

                    async with websockets.connect(
                        WS_URL,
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
                                and time.monotonic() - last_activity >= 10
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
                    requests.exceptions.RequestException
                ) as error:

                    save_batch(conn, batch)
                    batch.clear()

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
                        "Connection lost: %s", error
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
            save_batch(conn, batch)

    print("Total records saved:", total)


if __name__ == "__main__":
    asyncio.run(main())
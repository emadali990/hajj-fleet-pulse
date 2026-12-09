import csv
import os
import psycopg
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent

DB_URL = os.getenv(
    "DATABASE_URL",
    "postgresql://student:student@localhost:5432/transit"
)

with psycopg.connect(DB_URL) as conn:
    with conn.cursor() as cur:

        with open(BASE_DIR / "data/buses.csv",
                  encoding="utf-8-sig") as file:

            buses = csv.DictReader(file)

            for bus in buses:

                # Insert company
                cur.execute("""
                    INSERT INTO ref.company (company_name)
                    VALUES (%s)
                    ON CONFLICT (company_name)
                    DO UPDATE SET company_name = EXCLUDED.company_name
                    RETURNING company_id
                """, (bus["service_company"],))

                company_id = cur.fetchone()[0]

                # Insert carrier
                cur.execute("""
                    INSERT INTO ref.carrier
                    (carrier_code, carrier_name_en)
                    VALUES (%s, %s)
                    ON CONFLICT (carrier_code)
                    DO UPDATE SET carrier_name_en =
                    EXCLUDED.carrier_name_en
                    RETURNING carrier_id
                """, (
                    bus["carrier_code"],
                    bus["carrier_name_en"]
                ))

                carrier_id = cur.fetchone()[0]

                # Normalize bus category
                category = bus["category"].strip()

                if category == "COATCH":
                    category = "COACH"
                elif category == "COSTER":
                    category = "COASTER"

                # Insert bus
                cur.execute("""
                    INSERT INTO ref.bus
                    (b_id, company_id, carrier_id,
                     plate, category, seats)
                    VALUES (%s, %s, %s, %s, %s, %s)
                    ON CONFLICT (b_id) DO NOTHING
                """, (
                    int(bus["bus_id"]),
                    company_id,
                    carrier_id,
                    bus["plate"],
                    category,
                    int(bus["seats"])
                ))

        cur.execute("SELECT COUNT(*) FROM ref.company")
        print("Companies:", cur.fetchone()[0])

        cur.execute("SELECT COUNT(*) FROM ref.carrier")
        print("Carriers:", cur.fetchone()[0])

        cur.execute("SELECT COUNT(*) FROM ref.bus")
        print("Buses:", cur.fetchone()[0])

print("Reference buses loaded successfully.")

# Load transport plans

with psycopg.connect(DB_URL) as conn:
    with conn.cursor() as cur:

        with open(BASE_DIR / "data/plans.csv",
                  encoding="utf-8-sig") as file:

            plans = csv.DictReader(file)

            for plan in plans:

                # Insert company
                cur.execute("""
                    INSERT INTO ref.company (company_name)
                    VALUES (%s)
                    ON CONFLICT (company_name)
                    DO UPDATE SET company_name = EXCLUDED.company_name
                    RETURNING company_id
                """, (plan["owner_company_name"],))

                company_id = cur.fetchone()[0]

                # Insert office
                cur.execute("""
                    INSERT INTO ref.office
                    (company_id, office_number)
                    VALUES (%s, %s)
                    ON CONFLICT (company_id, office_number)
                    DO UPDATE SET office_number =
                    EXCLUDED.office_number
                    RETURNING office_id
                """, (
                    company_id,
                    plan["owner_office_number"]
                ))

                office_id = cur.fetchone()[0]

                # Insert plan type
                cur.execute("""
                    INSERT INTO ref.plan_type (plan_type_name)
                    VALUES (%s)
                    ON CONFLICT (plan_type_name)
                    DO UPDATE SET plan_type_name =
                    EXCLUDED.plan_type_name
                    RETURNING plan_type_id
                """, (plan["plan_type_name"],))

                plan_type_id = cur.fetchone()[0]

                # Insert transport type
                cur.execute("""
                    INSERT INTO ref.transport_type
                    (transport_type_name)
                    VALUES (%s)
                    ON CONFLICT (transport_type_name)
                    DO UPDATE SET transport_type_name =
                    EXCLUDED.transport_type_name
                    RETURNING transport_type_id
                """, (plan["transport_type_name"],))

                transport_type_id = cur.fetchone()[0]

                # Read geographical paths
                path = plan["path_geom"].strip() or None
                internal = plan["internal_path"].strip() or None

                # Insert transport plan
                cur.execute("""
                    INSERT INTO ref.plan (
                        plan_id,
                        company_id,
                        office_id,
                        plan_type_id,
                        transport_type_id,
                        period,
                        number_of_buses,
                        allocated_hajj,
                        timing_start_at,
                        timing_start_at_hijri,
                        timing_end_at,
                        timing_end_at_hijri,
                        path_geom_4326,
                        path_geom_utm,
                        internal_path_4326,
                        internal_path_utm,
                        updated_at
                    )
                    VALUES (
                        %s, %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s, %s,
                        ST_GeomFromText(%s, 4326),
                        ST_Transform(
                            ST_GeomFromText(%s, 4326), 32637
                        ),
                        ST_GeomFromText(%s, 4326),
                        ST_Transform(
                            ST_GeomFromText(%s, 4326), 32637
                        ),
                        %s
                    )
                    ON CONFLICT (plan_id) DO NOTHING
                """, (
                    plan["plan_id"],
                    company_id,
                    office_id,
                    plan_type_id,
                    transport_type_id,
                    plan["period"],
                    int(plan["number_of_buses"]),
                    int(plan["allocated_haj"]),
                    plan["timing_start_at"],
                    int(plan["timing_start_at_hijri"]),
                    plan["timing_end_at"],
                    int(plan["timing_end_at_hijri"]),
                    path,
                    path,
                    internal,
                    internal,
                    plan["updated_at"]
                ))

        cur.execute("SELECT COUNT(*) FROM ref.office")
        print("Offices:", cur.fetchone()[0])

        cur.execute("SELECT COUNT(*) FROM ref.plan_type")
        print("Plan types:", cur.fetchone()[0])

        cur.execute("SELECT COUNT(*) FROM ref.transport_type")
        print("Transport types:", cur.fetchone()[0])

        cur.execute("SELECT COUNT(*) FROM ref.plan")
        print("Plans:", cur.fetchone()[0])

print("Reference plans loaded successfully.")

# Load geographical zones

with psycopg.connect(DB_URL) as conn:
    with conn.cursor() as cur:

        with open(BASE_DIR / "data/plans.csv",
                  encoding="utf-8-sig") as file:

            plans = csv.DictReader(file)

            for plan in plans:

                zones = [
                    (
                        "get_parking", "parking",
                        plan["get_parking_name"],
                        plan["get_parking_geom"], None
                    ),
                    (
                        "set_parking", "parking",
                        plan["set_parking_name"],
                        plan["set_parking_geom"], None
                    ),
                    (
                        "pickup", "pickup",
                        plan["start_point_name"],
                        plan["start_point_geom"],
                        plan["start_point_geom"]
                    ),
                    (
                        "entrance", "entrance",
                        plan["entrance_name"],
                        plan["entrance_polygon"],
                        plan["entrance_point_geom"]
                    ),
                    (
                        "dropoff", "dropoff",
                        plan["end_point_name"],
                        plan["end_geom"], None
                    )
                ]

                for role, kind, name, geom, point in zones:

                    geom = (geom or "").strip() or None
                    point = (point or "").strip() or None
                    geom = geom or point

                    if role == "entrance" and not geom:
                        continue

                    if not geom or not name.strip():
                        raise ValueError(
                            f"Missing zone: {plan['plan_id']} {role}"
                        )

                    cur.execute("""
                        WITH source AS (
                            SELECT
                                ST_GeomFromText(%s, 4326) AS g,
                                ST_GeomFromText(%s, 4326) AS p
                        ),
                        points AS (
                            SELECT g,
                                COALESCE(p, ST_Centroid(g)) AS k
                            FROM source
                        ),
                        zones AS (
                            SELECT
                                CASE
                                    WHEN ST_Covers(g, k) THEN g
                                    ELSE ST_Union(
                                        g,
                                        ST_Transform(
                                            ST_Buffer(
                                                ST_Transform(k, 32637),
                                                50
                                            ), 4326
                                        )
                                    )
                                END AS g,
                                k
                            FROM points
                        )
                        INSERT INTO ref.zone (
                            zone_name, zone_kind,
                            geom_4326, geom_utm,
                            key_point_4326, key_point_utm
                        )
                        SELECT %s, %s, g,
                            ST_Transform(g, 32637),
                            k, ST_Transform(k, 32637)
                        FROM zones
                        ON CONFLICT (
                            zone_kind, zone_name,
                            (md5(ST_AsEWKB(geom_4326)))
                        )
                        DO UPDATE SET
                            zone_name = EXCLUDED.zone_name
                        RETURNING zone_id
                    """, (geom, point, name, kind))

                    zone_id = cur.fetchone()[0]

                    cur.execute("""
                        INSERT INTO ref.plan_zone
                        (plan_id, zone_id, role)
                        VALUES (%s, %s, %s)
                        ON CONFLICT (plan_id, role)
                        DO UPDATE SET
                            zone_id = EXCLUDED.zone_id
                    """, (
                        plan["plan_id"],
                        zone_id,
                        role
                    ))

        cur.execute("SELECT COUNT(*) FROM ref.zone")
        print("Zones:", cur.fetchone()[0])

        cur.execute("SELECT COUNT(*) FROM ref.plan_zone")
        print("Plan zones:", cur.fetchone()[0])

print("Reference zones loaded successfully.")

# Load bus-to-plan assignments

import re
import requests

SIM_URL = os.getenv(
    "SIM_URL", "http://localhost:8080"
).rstrip("/")

TOKEN = os.getenv("SIM_TOKEN")

AUTH_HEADERS = (
    {"Authorization": f"Bearer {TOKEN}"}
    if TOKEN else {}
)

_TOKEN_QUERY_RE = re.compile(r"(token=)[^&\s\"']+")


def _redact(value: object) -> str:
    text = _TOKEN_QUERY_RE.sub(r"\1***", str(value))
    if TOKEN:
        text = text.replace(TOKEN, "***")
    return text


offset = 0
limit = 5000

with psycopg.connect(DB_URL) as conn:
    with conn.cursor() as cur:

        while True:
            params = {
                "limit": limit,
                "offset": offset
            }
            if TOKEN:
                params["token"] = TOKEN

            try:
                response = requests.get(
                    SIM_URL + "/buses",
                    params=params,
                    headers=AUTH_HEADERS,
                    timeout=30
                )
                response.raise_for_status()
            except requests.exceptions.RequestException as err:
                raise RuntimeError(
                    f"Failed to fetch /buses: {_redact(err)}"
                ) from None

            response.encoding = "utf-8"
            data = response.json()

            buses = data["items"]

            if not buses:
                if offset < data["total"]:
                    raise RuntimeError("Incomplete bus list")
                break

            for bus in buses:

                cur.execute("""
                    INSERT INTO ref.bus_plan (
                        b_id,
                        plan_id,
                        bus_key,
                        trips,
                        synthetic,
                        service_fallback
                    )
                    SELECT
                        b.b_id,
                        p.plan_id,
                        %s,
                        %s,
                        %s,
                        b.company_id <> p.company_id
                    FROM ref.bus b
                    CROSS JOIN ref.plan p
                    WHERE b.b_id = %s
                    AND p.plan_id = %s
                    ON CONFLICT (b_id)
                    DO UPDATE SET
                        plan_id = EXCLUDED.plan_id,
                        bus_key = EXCLUDED.bus_key,
                        trips = EXCLUDED.trips,
                        synthetic = EXCLUDED.synthetic,
                        service_fallback =
                            EXCLUDED.service_fallback
                """, (
                    bus["busId"],
                    bus["trips"],
                    bus["synthetic"],
                    bus["bId"],
                    bus["planId"]
                ))

                if cur.rowcount != 1:
                    raise ValueError(
                        f"Missing bus or plan: {bus['bId']}"
                    )

            offset += len(buses)

            if offset >= data["total"]:
                break

        cur.execute("SELECT COUNT(*) FROM ref.bus_plan")
        print("Bus plans:", cur.fetchone()[0])

        cur.execute("""
            SELECT COUNT(*)
            FROM ref.bus_plan
            WHERE service_fallback = true
        """)

        print("Fallback buses:", cur.fetchone()[0])

print("Bus assignments loaded successfully.")
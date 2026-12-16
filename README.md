# Hajj Fleet Pulse

This folder contains everything you need for the project. The full specification is in [ASSIGNMENT.md](ASSIGNMENT.md).

## Contents

| Path | What it is |
|---|---|
| `ASSIGNMENT.md` | The project specification |
| `docker-compose.yml` | Starts the simulator (`sim`) and the database (`db`) |
| `simulator/` | Source code of the bus simulator. You may read it, but do not change it for graded work |
| `data/` | Reference data: `plans.csv` (with plan versions for the optional SCD Type 2 extension), `buses.csv` and `directions-cache.json` (road routes the simulator uses for legs without an approved route) |
| `sql/00-init.sql` | Runs once when the database is created: MobilityDB extension and empty schemas |
| `sql/ddl/` | Modular 3NF DDL scripts (`01-raw.sql` through `04-mob.sql`) |
| `sql/transform/` | SQL transformations from `raw` to `silver`/`dq` and `mob` |
| `sql/analytics/` | Milestone 4 analytical queries and index benchmarks |
| `ingest/` | Python GPS stream ingester, reference loader, and `requirements.txt` |
| `docs/` | ER diagram, local/graded ingestion reports, audit exports, and final report |
| `tools/peek.py` | A small script that checks the stream is working |
| `tests/` | Local data quality tests |

## Requirements

- Docker Desktop (or Docker Engine with the Compose plugin), with at least 4 GB of memory for Docker.
- Python 3.11 or newer for your ingester.
- A SQL client such as `psql`, DBeaver or pgAdmin.

On Apple Silicon Macs the database image runs under emulation. It works, but heavy queries are slower. Filter the simulator to one company while you develop (see below).

## Quick start

```bash
docker compose up -d --build
curl localhost:8080/status
```

Check the stream (needs `pip install websockets`):

```bash
python tools/peek.py --seconds 10
```

Connect to the database:

```bash
psql postgresql://student:student@localhost:5432/transit
```

The `data/` folder is mounted read-only in the database container at `/data`, so you can load the CSVs with `COPY ... FROM '/data/plans.csv'`.

Stop everything with `docker compose down`. Add `-v` to also delete the database volume and start from an empty database next time.

## Database Schema & DDL Execution Order

`sql/00-init.sql` runs automatically on first container boot to enable `mobilitydb` (with PostGIS) and create empty schemas (`raw`, `ref`, `silver`, `dq`, `mob`, `dw`). Execute the modular DDL scripts in numeric order:

```bash
psql postgresql://student:student@localhost:5432/transit -f sql/ddl/01-raw.sql
psql postgresql://student:student@localhost:5432/transit -f sql/ddl/02-ref.sql
psql postgresql://student:student@localhost:5432/transit -f sql/ddl/03-silver-dq.sql
psql postgresql://student:student@localhost:5432/transit -f sql/ddl/04-mob.sql
```

### Schema Contracts & ER Diagram

See [docs/er-diagram.png](docs/er-diagram.png) for the full 3NF Entity-Relationship diagram.

| Script | Schema(s) | Tables / Views Created | Downstream Consumer |
|---|---|---|---|
| `sql/ddl/01-raw.sql` | `raw` | `raw.position`, `raw.sim_status`, `raw.load_audit` | `ingest/` (Milestone 1) |
| `sql/ddl/02-ref.sql` | `ref` | `company`, `office`, `carrier`, `plan_type`, `transport_type`, `bus`, `plan`, `zone`, `bus_plan`, `plan_zone` | `ingest/` & `sql/transform/` |
| `sql/ddl/03-silver-dq.sql` | `silver`, `dq` | `silver.position` (`UNIQUE (b_id, run_no, sim_ts)`), `dq.rejected_position`, `dq.summary` (view) | `sql/transform/` (Milestone 2) |
| `sql/ddl/04-mob.sql` | `mob` | `mob.bus_run` (`tgeompoint` + GiST), `mob.zone_event` | `sql/transform/` & `sql/analytics/` (Milestones 3–4) |

**ETL Normalization Notes for Teammates:**
- `buses.csv` contains vehicle category typos (`COATCH` → `COACH`, `COSTER` → `COASTER`); normalize them before inserting into `ref.bus`.
- Office `'132'` exists under both `شركة ب` and `شركة ج`; `ref.office` scopes uniqueness by `(company_id, office_number)`.
- `ref.bus.company_id` stores the physical owner from `buses.csv`, while `ref.bus_plan.service_fallback` flags the 61 surplus `شركة أ` buses serving `شركة ج` plans.
- Plan `075aa03f-34d9-43d7-bb70-27aa7cd222fc` has no entrance gate and simply omits an `'entrance'` row in `ref.plan_zone`.

## Running Data Ingestion (Milestone 1)

Install the Python dependencies (Python 3.11+):

```bash
pip install -r ingest/requirements.txt
```

1. **Load reference data** (`buses.csv`, `plans.csv`, deduplicated zones, and `/buses` assignments):

```bash
python ingest/load_reference.py
```

2. **Start the live GPS stream ingester** (micro-batched into `raw.position`, `raw.sim_status`, and `raw.load_audit`):

```bash
python ingest/ingester.py
```

**Environment variables** (all optional for local Docker defaults):
- `DATABASE_URL` — PostgreSQL connection URI (default: `postgresql://student:student@localhost:5432/transit`)
- `SIM_URL` — Simulator base HTTP/HTTPS URL (default: `http://localhost:8080`; `ingester.py` derives `WS_URL` and `STATUS_URL` automatically unless explicitly overridden)
- `SIM_TOKEN` — Access token for the instructor's shared simulator (sent via both `Authorization: Bearer <token>` and `?token=<token>`)
- `FINISH_IDLE_SECONDS` — Seconds to keep listening for late-arriving records after `finished: true` (default: `300`, matching `late_max_sec = 300` in `simulator/config.example.json`)

## Data Quality and Silver Layer (Milestone 2)

After loading the reference data and collecting GPS records, run:

```bash
psql postgresql://student:student@localhost:5432/transit -v ON_ERROR_STOP=1 -f sql/transform/01-dq-silver.sql
```

Clean records are stored in `silver.position`, and rejected records with their rejection reasons are stored in `dq.rejected_position`.

The hourly data quality summary is available in `dq.summary`.

To run the automated 9-rule fixture test in an isolated temporary database (with automatic cleanup):

```powershell
powershell -ExecutionPolicy Bypass -File tests/run-local-test.ps1
```

The local test passed all nine data quality rules using 18 test records.

Local simulator results:
- Raw records: 65,911
- Clean records: 63,887
- Rejected records: 2,024

See [Data Quality Report](docs/data_quality_report.md) for details.

To generate a fresh database summary report without overwriting `docs/data_quality_report.md`:

```bash
psql postgresql://student:student@localhost:5432/transit -f sql/transform/dq-report.sql > .local/dq_summary_output.md
```

The approved full-feed target uses the local simulator configured with `SIM_CONFIG_FILE=/config/course.json` (and optionally a shared simulator via `SIM_URL` and `SIM_TOKEN` if provided).

## Trajectories & Zone Events (Milestone 3)

After `silver.position` is populated, build MobilityDB trajectories (`mob.bus_run`) and extract zone visit events (`mob.zone_event`) in order:

```bash
psql postgresql://student:student@localhost:5432/transit -v ON_ERROR_STOP=1 -f sql/transform/02-trajectories.sql
psql postgresql://student:student@localhost:5432/transit -v ON_ERROR_STOP=1 -f sql/transform/03-zone-events.sql
```

- **Trajectories (`02-trajectories.sql`):** Projects points to UTM Zone 37N (`EPSG:32637`) and splits gaps longer than **10 minutes** in simulated time (`tgeompointSeqSetGaps`). At `speedFactor = 10`, Poisson reporting (`mean_sec = 5`) averages 50 s simulated per gap, so a 10-minute threshold (60 s wall-clock) keeps false splits near `e^-12 ≈ 6×10^-6` while cleanly splitting 20-minute simulated dropout faults (`dropout_sec = 120`).
- **Zone geofencing (`03-zone-events.sql`):** Joins each bus only to its assigned plan's zones (`ref.bus_plan` → `ref.plan_zone` → `ref.zone`), pre-buffers zones by 30 m once (`MATERIALIZED`), pre-filters with `eDwithin(r.traj, z.geom_utm, 30)`, extracts visits via `spans(whenTrue(tIntersects(...)))`, and disambiguates shared `get_parking` / `set_parking` zones relative to the last drop-off.

## Simulator settings

The defaults suit the project: 10× simulated speed and one report per bus every 5 seconds on average. You can change settings in a `.env` file next to `docker-compose.yml`, then run `docker compose up -d` again:

```
SIM_SPEED_FACTOR=10
REPORT_MEAN_SEC=5
REPORT_SEED=2901
```

You can also change most settings at runtime with `PUT /config`, or restart a run on a subset of plans with `POST /simulator/start` (see section 3.4 and the hints in the specification). Runtime changes are lost when the container restarts.

### Practising with data-quality faults

Your local simulator sends clean data by default. To run the approved full-feed target with the course fault profile (which injects duplicates, late and out-of-order records, GPS jumps, nulls, and the other fault types), start it with `SIM_CONFIG_FILE=/config/course.json`:

```bash
SIM_CONFIG_FILE=/config/course.json docker compose up -d sim
```

If an instructor-hosted shared simulator is also used, pass its `SIM_URL` and `SIM_TOKEN` (sent as `?token=<token>` and `Authorization: Bearer <token>`). The shared instance is read-only: `PUT /config` and `/simulator/*` return `403` there.

## Troubleshooting

| Problem | Fix |
|---|---|
| Port 5432 or 8080 already in use | Stop the local PostgreSQL or other service using it, or change the left-hand port in `docker-compose.yml` |
| `/status` shows `activeBuses: 0` | The run has not started yet, or it has finished (`"finished": true`). The feed runs once; start it again with `curl -X POST localhost:8080/simulator/start -H 'content-type: application/json' -d '{}'`. Check `docker compose logs sim` |
| The database has no `mobilitydb` extension | The init script runs only on an empty volume. Run `docker compose down -v` and start again |
| Arabic text looks garbled | Use UTF-8 everywhere: `SET client_encoding = 'UTF8';` and `encoding="utf-8"` in Python |

## Tools & AI Assistance

- **Core Stack:** Docker / Docker Compose, PostgreSQL 17 with PostGIS 3.5 and MobilityDB 1.3, and Python 3.11+ (`psycopg`, `websockets`, `requests`).
- **AI Assistance:** Google Gemini and Google Antigravity were used for schema review, code refactoring, and documentation verification. All architectural decisions, SQL schemas, and Python implementations were authored, tested, and verified by the team.
- **Data Quality (Milestone 2):** ChatGPT was used to assist with SQL development, debugging, testing, and documentation. All local tests were executed and the results were verified by the student.

## Analytics and Query Performance (Milestone 4)

After completing the transformations, run the following scripts in order:

1. sql/analytics/01-bus-speed.sql
2. sql/analytics/02-index-performance.sql

Run commands:

    psql postgresql://student:student@localhost:5432/transit -v ON_ERROR_STOP=1 -f sql/analytics/01-bus-speed.sql
    psql postgresql://student:student@localhost:5432/transit -v ON_ERROR_STOP=1 -f sql/analytics/02-index-performance.sql

The analytics layer provides bus speeds, distances, plan rankings, zone dwell times, and entrance gate speed comparisons.

### Index Performance Results

| Index | Without Index (ms) | With Index (ms) |
|---|---:|---:|
| Temporal B-tree | 4.946 | 0.029 |
| Spatial GiST | 187.667 | 3.225 |
| Speed B-tree | 18.258 | 18.644 |

Results represent the median of five measured runs after one warm-up run.

The speed index did not improve performance because 95.71% of records matched the query condition.

Indexes were temporarily removed inside transactions and restored using ROLLBACK. Run the benchmark after ingestion has finished to avoid blocking concurrent database operations.

### AI Assistance (Milestone 4)

ChatGPT assisted with SQL development, debugging, performance benchmarking, result interpretation, and documentation. All analytical scripts were executed locally and their results were verified through PostgreSQL.


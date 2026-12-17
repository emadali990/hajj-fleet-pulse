# Hajj Fleet Pulse

This folder contains everything you need for the project. The full specification is in [ASSIGNMENT.md](ASSIGNMENT.md). The final team report is in [docs/report.pdf](docs/report.pdf).

## Team Members

- **Course:** CEN2901 Data Engineering — Umm Al-Qura University (Term 481)
- **Instructor:** Dr. Thamir Qadah
- **Repository:** https://github.com/emadali990/hajj-fleet-pulse

| # | Name | Student ID |
|---:|---|---:|
| 1 | Emad Ali Aqeeli | `445005368` |
| 2 | Turki Faisal Bahaitham | `445002639` |
| 3 | Jehad Mohammed ALmohazemh | `44512180` |
| 4 | Mohammed Majed Alharbi | `445005532` |
| 5 | Salman Sulaiman Alharbi | `445004613` |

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

> **Note on Run Counts:** The counts in [docs/ingestion_local_report.md](docs/ingestion_local_report.md) (`57,382` raw records) and [docs/data_quality_report.md](docs/data_quality_report.md) / Milestone 2 below (`65,911` raw records) are from earlier local development test runs; the canonical final 2-hour full-feed run reported in [docs/report.pdf](docs/report.pdf) and Milestones 3–4 is `153,530` raw records (`148,965` clean, `4,565` rejected).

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

## Analytics and Query Performance (Milestone 4)

After completing the Milestone 3 transformations, run the analytics and index benchmark scripts in order:

```bash
psql postgresql://student:student@localhost:5432/transit -v ON_ERROR_STOP=1 -f sql/analytics/01-bus-speed.sql
psql postgresql://student:student@localhost:5432/transit -v ON_ERROR_STOP=1 -f sql/analytics/02-index-performance.sql
```

### Question 1: Bus Speed & Slowest Plans (`01-bus-speed.sql`)

Creates `dw.bus_speed`, `dw.plan_speed`, `dw.slowest_plans`, `dw.plan_zone_dwell`, `dw.slowest_plan_analysis`, `dw.dwell_comparison`, and `dw.gate_speed_comparison` on the full 2-hour dataset (`2,039` trajectories in `mob.bus_run`, `12,532` events in `mob.zone_event`, `57` plans):

- **Fleet summary:** All `2,039` buses are active (`0` single-point trajectories), averaging `30.47 km/h` (range `14.77–63.50 km/h`) over `30.78 km` on average.
- **Five slowest plans:** `16.23–22.39 km/h` (`3fd4851c-…` `16.23`, `8a8d01e9-…` `17.04`, `b353a07d-…` `17.40`, `f43c4008-…` `20.27`, `ca9818c7-…` `22.39`).
- **Bottleneck explanation:** Across all 5 zone roles, the slowest 5 plans accumulate **`6.38 min/bus`** at `entrance` gates vs **`3.93 min/bus`** for all other plans (+62%), and average **`6.35 km/h`** within 200 m of their assigned entrance gate vs **`8.10 km/h`** for other plans.

### Question 2: Index Performance (`02-index-performance.sql`)

Measured on the full 2-hour `silver.position` table (`148,965` rows, `run_no = 1`). Each query was timed across **5 warm runs after 1 warm-up run** (reporting the median). Unindexed baselines temporarily drop `uq_silver_position_bus_run_ts` inside a `BEGIN; ... ROLLBACK;` block, each tested index is isolated, and temporary `idx_analytics_*` indexes are dropped afterward so canonical DDL indexes remain unchanged:

| Query | Index Tested | Without Index (Plan / Median / Buffers) | With Index (Plan / Median / Buffers) | Build Time | Index Size (`pg_relation_size`) |
|---|---|---:|---:|---:|---:|
| **Q1:** Bus reports in time order (`b_id=100005, run_no=1`, 76 rows) | `uq_silver_position_bus_run_ts` (`BTREE (b_id, run_no, sim_ts)`) | `Seq Scan` + `Sort` / `8.180 ms` / `hit=2,443` | `Index Scan` / `0.075 ms` / `hit=42` | `69.909 ms` | `7,432 kB` (`7,610,368` B) |
| **Q2:** Within 200 m of `مدخل كوبري الجامعة الأول` (912 buses) | `idx_analytics_position_geom_utm_gist` (`GIST (ST_Transform(geom, 32637))`) | `Parallel Seq Scan` + `Gather Merge` / `327.943 ms` / `hit=2,813` | `Index Scan` / `5.398 ms` / `hit=3,430` | `393.543 ms` | `6,088 kB` (`6,234,112` B) |
| **Q3:** Reports per bus with `sp > 5` (2,039 buses) | `idx_analytics_position_speed_btree` (`BTREE (sp)`) | `Seq Scan` + `HashAggregate` / `34.772 ms` / `hit=2,443` | `Seq Scan` + `HashAggregate` (ignored) / `35.753 ms` / `hit=2,443` | `87.216 ms` | `3,296 kB` (`3,375,104` B) |

- **Why the Speed B-tree (`sp`) does not help:** `95.72%` of rows (`142,589` of `148,965`) satisfy `sp > 5`. Because selectivity is so low, traversing the B-tree and issuing random heap fetches across nearly every table page would cost significantly more I/O than a single sequential scan (`2,443` shared buffer hits), so the PostgreSQL query planner deliberately ignores `idx_analytics_position_speed_btree` and chooses `Seq Scan` + `HashAggregate`.
- **Write overhead on ingestion:** Every extra index adds per-row maintenance cost to micro-batched `COPY`/`INSERT` ingestion: updating B-tree or GiST leaf structures, handling page splits, generating extra Write-Ahead Log (WAL) records, and—for expression indexes like `GIST (ST_Transform(geom, 32637))`—computing the coordinate transformation on every inserted row. Maintaining unhelpful indexes such as `BTREE (sp)` (`3,296 kB`) consumes memory and slows ingestion throughput while yielding zero read speedup.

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
- **Data Quality (Milestone 2) & Analytics (Milestone 4):** ChatGPT assisted with initial SQL drafting, debugging, and benchmarking; Google Antigravity assisted with audit verification and live benchmarking. All analytical scripts were executed and verified against the full 2-hour PostgreSQL dataset.


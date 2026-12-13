-- Build one trajectory per bus per simulation run in UTM Zone 37N (EPSG:32637).
-- Split trajectories when GPS gaps exceed 10 minutes in simulated time.
-- Justification: sim_ts runs at 10x wall-clock (speedFactor = 10), so Poisson
-- reporting (REPORT_MEAN_SEC = 5) has a 50 s simulated mean inter-report gap.
-- A 10-minute simulated threshold (60 s wall-clock, 12x nominal mean) yields
-- P(false split) = e^-12 ≈ 6e-6 on normal jitter while still catching every
-- simulator dropout fault (dropout_sec = 120 wall-clock = 20 min simulated).

BEGIN;

TRUNCATE TABLE mob.zone_event, mob.bus_run RESTART IDENTITY;

INSERT INTO mob.bus_run (b_id, run_no, traj)
SELECT
    b_id,
    run_no,
    tgeompointSeqSetGaps(
        array_agg(
            tgeompoint(
                ST_Transform(geom, 32637),
                sim_ts
            )
            ORDER BY sim_ts
        ),
        INTERVAL '10 minutes'
    ) AS traj
FROM silver.position
GROUP BY b_id, run_no;

COMMIT;

-- Extract zone visits for each bus and simulation run.
-- Pre-buffer ref.zone once (30 m tolerance) and pre-filter with eDwithin.
-- Disambiguate shared parking zones into get_parking / set_parking without duplicates.

BEGIN;

TRUNCATE TABLE mob.zone_event RESTART IDENTITY;

WITH plan_zones AS (
    SELECT
        plan_id,
        zone_id,
        MIN(role) AS plan_role,
        BOOL_OR(role = 'get_parking')
        AND BOOL_OR(role = 'set_parking')
        AS shared_parking
    FROM ref.plan_zone
    GROUP BY plan_id, zone_id
),

buffered_zones AS MATERIALIZED (
    SELECT
        zone_id,
        geom_utm,
        ST_Buffer(geom_utm, 30) AS geom_buf
    FROM ref.zone
),

-- Find the time periods inside each assigned plan zone (30 m boundary tolerance)
visits AS (
    SELECT
        r.b_id,
        r.run_no,
        p.zone_id,
        p.plan_role,
        p.shared_parking,
        length(r.traj) AS traj_len_m,
        startTimestamp(r.traj) AS track_start,
        endTimestamp(r.traj) AS track_end,
        lower(v.visit) AS enter_ts,
        upper(v.visit) AS exit_ts
    FROM mob.bus_run r
    JOIN ref.bus_plan bp
        ON r.b_id = bp.b_id
    JOIN plan_zones p
        ON bp.plan_id = p.plan_id
    JOIN buffered_zones z
        ON p.zone_id = z.zone_id
    CROSS JOIN LATERAL unnest(
        spans(
            whenTrue(
                tIntersects(
                    r.traj,
                    z.geom_buf
                )
            )
        )
    ) AS v(visit)
    WHERE eDwithin(r.traj, z.geom_utm, 30)
),

-- Find the last drop-off and whether the bus visited any non-parking trip zone
timed AS (
    SELECT
        visits.*,
        MAX(
            CASE
                WHEN plan_role = 'dropoff'
                THEN exit_ts
            END
        ) OVER (
            PARTITION BY b_id, run_no
        ) AS last_dropoff_exit,
        BOOL_OR(
            plan_role IN ('pickup', 'entrance', 'dropoff')
        ) OVER (
            PARTITION BY b_id, run_no
        ) AS visited_trip_zone
    FROM visits
),

-- Infer parking roles (guarding stationary no-show splits) and calculate dwell time
events AS (
    SELECT
        b_id,
        run_no,
        zone_id,
        CASE
            WHEN NOT shared_parking
                THEN plan_role
            WHEN enter_ts >= last_dropoff_exit
                THEN 'set_parking'
            WHEN last_dropoff_exit IS NULL
                AND exit_ts = track_end
                AND enter_ts > track_start
                AND (visited_trip_zone OR traj_len_m > 100)
                THEN 'set_parking'
            ELSE 'get_parking'
        END AS role,
        enter_ts,
        exit_ts,
        EXTRACT(
            EPOCH FROM (exit_ts - enter_ts)
        ) AS dwell_sec
    FROM timed
)

INSERT INTO mob.zone_event (
    b_id,
    run_no,
    zone_id,
    role,
    enter_ts,
    exit_ts,
    dwell_sec
)
SELECT
    e.b_id,
    e.run_no,
    e.zone_id,
    e.role,
    e.enter_ts,
    e.exit_ts,
    e.dwell_sec
FROM events e;

COMMIT;

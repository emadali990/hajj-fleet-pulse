-- Extract zone visits for each bus and simulation run
-- Calculate entry time, exit time and dwell time
-- Avoid duplicate visits for shared parking zones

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

-- Find the time periods inside each zone
-- Apply a 30-meter tolerance around zone boundaries

visits AS (
    SELECT
        r.b_id,
        r.run_no,
        p.zone_id,
        p.plan_role,
        p.shared_parking,
        startTimestamp(r.traj) AS track_start,
        endTimestamp(r.traj) AS track_end,
        lower(v.visit) AS enter_ts,
        upper(v.visit) AS exit_ts

    FROM mob.bus_run r

    JOIN ref.bus_plan bp
        ON r.b_id = bp.b_id

    JOIN plan_zones p
        ON bp.plan_id = p.plan_id

    JOIN ref.zone z
        ON p.zone_id = z.zone_id

    CROSS JOIN LATERAL unnest(
        spans(
            whenTrue(
                tIntersects(
                    r.traj,
                    ST_Buffer(z.geom_utm, 30)
                )
            )
        )
    ) AS v(visit)
),

-- Find the last drop-off for each bus and run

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
        ) AS last_dropoff_exit

    FROM visits
),

-- Infer parking roles and calculate dwell time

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

-- Store zone events without inserting duplicate visits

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

FROM events e

WHERE NOT EXISTS (
    SELECT 1
    FROM mob.zone_event old_event
    WHERE old_event.b_id = e.b_id
      AND old_event.run_no = e.run_no
      AND old_event.zone_id = e.zone_id
      AND old_event.enter_ts = e.enter_ts
      AND old_event.exit_ts = e.exit_ts
);
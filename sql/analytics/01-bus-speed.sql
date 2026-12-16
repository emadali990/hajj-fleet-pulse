-- Hajj Fleet Pulse
-- Task 5: Spatial Analytics
-- Bus Speed and Distance Analysis

CREATE OR REPLACE VIEW dw.bus_speed AS
SELECT
    b_id,
    run_no,
    ROUND((twAvg(speed(traj)) * 3.6)::numeric, 1) AS avg_kmh,
    ROUND((length(traj) / 1000)::numeric, 1) AS km
FROM mob.bus_run;

-- Average Speed and Distance per Transport Plan

CREATE OR REPLACE VIEW dw.plan_speed AS
SELECT
    bp.plan_id,
    bs.run_no,
    COUNT(*) AS bus_count,
    ROUND(AVG(bs.avg_kmh), 2) AS avg_kmh,
    ROUND(AVG(bs.km), 2) AS avg_km,
    ROUND(SUM(bs.km), 2) AS total_km
FROM dw.bus_speed bs
JOIN ref.bus_plan bp ON bs.b_id = bp.b_id
GROUP BY bp.plan_id, bs.run_no;

-- Top 5 Slowest Transport Plans per Simulation Run

CREATE OR REPLACE VIEW dw.slowest_plans AS
SELECT *
FROM (
    SELECT
        ps.*,
        ROW_NUMBER() OVER (
            PARTITION BY run_no
            ORDER BY avg_kmh ASC NULLS LAST, plan_id
        ) AS speed_rank
    FROM dw.plan_speed ps
    WHERE avg_kmh IS NOT NULL
) ranked
WHERE speed_rank <= 5;

-- Zone Dwell Time Analysis per Transport Plan

CREATE OR REPLACE VIEW dw.plan_zone_dwell AS
SELECT
    bp.plan_id,
    ze.run_no,
    ze.role,
    COUNT(*) AS visit_count,
    COUNT(DISTINCT ze.b_id) AS bus_count,
    ROUND(AVG(ze.dwell_sec)::numeric / 60, 2) AS avg_dwell_min,
    ROUND(MAX(ze.dwell_sec)::numeric / 60, 2) AS max_dwell_min
FROM mob.zone_event ze
JOIN ref.bus_plan bp ON ze.b_id = bp.b_id
GROUP BY bp.plan_id, ze.run_no, ze.role;

-- Gate Dwell Analysis for the Top 5 Slowest Plans

CREATE OR REPLACE VIEW dw.slowest_plan_analysis AS
SELECT
    sp.plan_id,
    sp.run_no,
    sp.speed_rank,
    sp.avg_kmh,
    zd.visit_count,
    zd.avg_dwell_min,
    zd.max_dwell_min
FROM dw.slowest_plans sp
LEFT JOIN dw.plan_zone_dwell zd
    ON sp.plan_id = zd.plan_id
    AND sp.run_no = zd.run_no
    AND zd.role = 'entrance';

    -- Dwell Time Comparison: Slowest Plans vs Other Plans

CREATE OR REPLACE VIEW dw.dwell_comparison AS
SELECT
    zd.run_no,
    CASE
        WHEN sp.plan_id IS NOT NULL THEN 'Slowest 5'
        ELSE 'Other Plans'
    END AS plan_group,
    zd.role,
    ROUND(
        SUM(zd.avg_dwell_min * zd.visit_count)
        / NULLIF(SUM(zd.visit_count), 0), 2
    ) AS avg_dwell_min
FROM dw.plan_zone_dwell zd
LEFT JOIN dw.slowest_plans sp
    ON zd.plan_id = sp.plan_id
    AND zd.run_no = sp.run_no
GROUP BY zd.run_no, plan_group, zd.role;
-- Bus Speed Near Entrance Gates (200 meters)

CREATE OR REPLACE VIEW dw.gate_speed_comparison AS
SELECT
    p.run_no,
    CASE
        WHEN sp.plan_id IS NOT NULL THEN 'Slowest 5'
        ELSE 'Other Plans'
    END AS plan_group,
    COUNT(*) AS reports,
    ROUND(AVG(p.sp)::numeric, 2) AS avg_speed_kmh
FROM silver.position p
JOIN ref.bus_plan bp
    ON p.b_id = bp.b_id
LEFT JOIN dw.slowest_plans sp
    ON bp.plan_id = sp.plan_id
    AND p.run_no = sp.run_no
WHERE EXISTS (
    SELECT 1
    FROM ref.zone z
    WHERE z.zone_kind = 'entrance'
    AND ST_DWithin(
        ST_Transform(p.geom, 32637),
        z.key_point_utm,
        200
    )
)
GROUP BY p.run_no, plan_group;


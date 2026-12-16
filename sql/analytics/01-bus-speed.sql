-- Hajj Fleet Pulse
-- Milestone 4 (Question 1): Bus Speed, Slowest Plans, and Zone Dwell Analysis

SET client_encoding = 'UTF8';

DROP VIEW IF EXISTS
    dw.gate_speed_comparison,
    dw.dwell_comparison,
    dw.slowest_plan_analysis,
    dw.plan_zone_dwell,
    dw.slowest_plans,
    dw.plan_speed,
    dw.bus_speed;

-- 1. Bus-level average speed and distance on mob.bus_run
-- Guard 1-point trajectories where speed(traj) is NULL so plan aggregates stay clean.
CREATE OR REPLACE VIEW dw.bus_speed AS
SELECT
    b_id,
    run_no,
    CASE
        WHEN numInstants(traj) > 1
            THEN ROUND((twAvg(speed(traj)) * 3.6)::numeric, 2)
    END AS avg_kmh,
    ROUND((length(traj) / 1000.0)::numeric, 3) AS km,
    CASE
        WHEN numInstants(traj) > 1
            THEN (twAvg(speed(traj)) * 3.6)
    END AS raw_avg_kmh,
    (length(traj) / 1000.0) AS raw_km
FROM mob.bus_run;

-- 2. Plan-level average speed and distance (computed from unrounded trajectory metrics)
CREATE OR REPLACE VIEW dw.plan_speed AS
SELECT
    p.plan_id,
    bs.run_no,
    c.company_name,
    o.office_number,
    pt.plan_type_name,
    COALESCE(z_ent.zone_name, 'None') AS entrance_name,
    COUNT(*) AS total_buses,
    COUNT(bs.raw_avg_kmh) AS active_buses,
    ROUND(AVG(bs.raw_avg_kmh)::numeric, 2) AS avg_kmh,
    ROUND(AVG(bs.raw_km)::numeric, 2) AS avg_km,
    ROUND(SUM(bs.raw_km)::numeric, 2) AS total_km
FROM dw.bus_speed bs
JOIN ref.bus_plan bp
    ON bs.b_id = bp.b_id
JOIN ref.plan p
    ON bp.plan_id = p.plan_id
JOIN ref.company c
    ON p.company_id = c.company_id
JOIN ref.office o
    ON p.office_id = o.office_id
JOIN ref.plan_type pt
    ON p.plan_type_id = pt.plan_type_id
LEFT JOIN ref.plan_zone pz_ent
    ON pz_ent.plan_id = p.plan_id
    AND pz_ent.role = 'entrance'
LEFT JOIN ref.zone z_ent
    ON z_ent.zone_id = pz_ent.zone_id
GROUP BY
    p.plan_id,
    bs.run_no,
    c.company_name,
    o.office_number,
    pt.plan_type_name,
    COALESCE(z_ent.zone_name, 'None');

-- 3. Top 5 slowest plans per simulation run
CREATE OR REPLACE VIEW dw.slowest_plans AS
SELECT
    plan_id,
    run_no,
    company_name,
    office_number,
    plan_type_name,
    entrance_name,
    total_buses,
    active_buses,
    avg_kmh,
    avg_km,
    total_km,
    speed_rank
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

-- 4. Zone visit counts and per-bus vs per-visit dwell per plan and role
CREATE OR REPLACE VIEW dw.plan_zone_dwell AS
SELECT
    bp.plan_id,
    ze.run_no,
    ze.role,
    COUNT(*) AS visit_count,
    COUNT(DISTINCT ze.b_id) AS bus_count,
    ROUND((SUM(ze.dwell_sec) / 60.0)::numeric, 2) AS total_dwell_min,
    ROUND((SUM(ze.dwell_sec) / 60.0 / NULLIF(COUNT(DISTINCT ze.b_id), 0))::numeric, 2) AS avg_dwell_min_per_bus,
    ROUND((AVG(ze.dwell_sec) / 60.0)::numeric, 2) AS avg_dwell_min_per_visit,
    ROUND((MAX(ze.dwell_sec) / 60.0)::numeric, 2) AS max_dwell_min
FROM mob.zone_event ze
JOIN ref.bus_plan bp
    ON ze.b_id = bp.b_id
GROUP BY bp.plan_id, ze.run_no, ze.role;

-- 5. Full 5-role zone dwell breakdown for the 5 slowest plans
CREATE OR REPLACE VIEW dw.slowest_plan_analysis AS
SELECT
    sp.speed_rank,
    sp.plan_id,
    sp.run_no,
    sp.company_name,
    sp.office_number,
    sp.entrance_name,
    sp.avg_kmh,
    zd.role,
    zd.visit_count,
    zd.bus_count,
    zd.avg_dwell_min_per_bus,
    zd.avg_dwell_min_per_visit,
    zd.max_dwell_min
FROM dw.slowest_plans sp
LEFT JOIN dw.plan_zone_dwell zd
    ON sp.plan_id = zd.plan_id
    AND sp.run_no = zd.run_no;

-- 6. Direct dwell comparison across all 5 roles: Slowest 5 vs Other Plans
CREATE OR REPLACE VIEW dw.dwell_comparison AS
SELECT
    ze.run_no,
    CASE
        WHEN sp.plan_id IS NOT NULL THEN 'Slowest 5'
        ELSE 'Other Plans'
    END AS plan_group,
    ze.role,
    COUNT(*) AS visit_count,
    COUNT(DISTINCT ze.b_id) AS bus_count,
    ROUND((SUM(ze.dwell_sec) / 60.0 / NULLIF(COUNT(DISTINCT ze.b_id), 0))::numeric, 2) AS avg_dwell_min_per_bus,
    ROUND((AVG(ze.dwell_sec) / 60.0)::numeric, 2) AS avg_dwell_min_per_visit,
    ROUND((MAX(ze.dwell_sec) / 60.0)::numeric, 2) AS max_dwell_min
FROM mob.zone_event ze
JOIN ref.bus_plan bp
    ON ze.b_id = bp.b_id
LEFT JOIN dw.slowest_plans sp
    ON bp.plan_id = sp.plan_id
    AND ze.run_no = sp.run_no
GROUP BY ze.run_no, plan_group, ze.role;

-- 7. Bus speeds within 200 m of each bus's assigned plan entrance gate
CREATE OR REPLACE VIEW dw.gate_speed_comparison AS
SELECT
    p.run_no,
    CASE
        WHEN sp.plan_id IS NOT NULL THEN 'Slowest 5'
        ELSE 'Other Plans'
    END AS plan_group,
    COUNT(*) AS reports,
    COUNT(DISTINCT p.b_id) AS bus_count,
    ROUND(AVG(p.sp)::numeric, 2) AS avg_speed_kmh
FROM silver.position p
JOIN ref.bus_plan bp
    ON p.b_id = bp.b_id
JOIN ref.plan_zone pz
    ON pz.plan_id = bp.plan_id
    AND pz.role = 'entrance'
JOIN ref.zone z
    ON z.zone_id = pz.zone_id
LEFT JOIN dw.slowest_plans sp
    ON bp.plan_id = sp.plan_id
    AND p.run_no = sp.run_no
WHERE ST_DWithin(
    ST_Transform(p.geom, 32637),
    z.key_point_utm,
    200
)
GROUP BY p.run_no, plan_group;

\echo '=== 1. Fleet Speed & Distance Summary (dw.bus_speed) ==='
SELECT
    run_no,
    COUNT(*) AS total_buses,
    COUNT(avg_kmh) AS active_buses,
    COUNT(*) FILTER (WHERE avg_kmh IS NULL) AS null_speed_buses,
    MIN(avg_kmh) AS min_kmh,
    ROUND(AVG(raw_avg_kmh)::numeric, 2) AS fleet_avg_kmh,
    MAX(avg_kmh) AS max_kmh,
    MIN(km) AS min_km,
    ROUND(AVG(raw_km)::numeric, 2) AS fleet_avg_km,
    MAX(km) AS max_km
FROM dw.bus_speed
GROUP BY run_no
ORDER BY run_no;

\echo '=== 2. Top 5 Slowest Plans (dw.slowest_plans) ==='
SELECT
    run_no,
    speed_rank,
    plan_id,
    company_name,
    office_number,
    plan_type_name,
    entrance_name,
    active_buses,
    avg_kmh,
    avg_km,
    total_km
FROM dw.slowest_plans
ORDER BY run_no, speed_rank;

\echo '=== 3. Per-Plan 5-Role Zone Dwell Breakdown (dw.slowest_plan_analysis) ==='
SELECT
    run_no,
    speed_rank,
    plan_id,
    role,
    visit_count,
    bus_count,
    avg_dwell_min_per_bus,
    avg_dwell_min_per_visit,
    max_dwell_min
FROM dw.slowest_plan_analysis
ORDER BY run_no, speed_rank, role;

\echo '=== 4. Slowest 5 vs Other Plans Zone Dwell Comparison (dw.dwell_comparison) ==='
SELECT
    run_no,
    role,
    plan_group,
    visit_count,
    bus_count,
    avg_dwell_min_per_bus,
    avg_dwell_min_per_visit,
    max_dwell_min
FROM dw.dwell_comparison
ORDER BY run_no, role, plan_group;

\echo '=== 5. Assigned-Entrance Gate Speed Comparison within 200 m (dw.gate_speed_comparison) ==='
SELECT
    run_no,
    plan_group,
    reports,
    bus_count,
    avg_speed_kmh
FROM dw.gate_speed_comparison
ORDER BY run_no, plan_group;

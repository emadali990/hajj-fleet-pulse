-- Hajj Fleet Pulse
-- Milestone 4 (Question 2): Index Performance Analysis on silver.position

SET client_encoding = 'UTF8';

-- Defensive cleanup so benchmark starts from canonical DDL indexes only
DROP INDEX IF EXISTS
    silver.idx_analytics_position_geom_utm_gist,
    silver.idx_analytics_position_speed_btree;

\echo '=== Pre-Benchmark Canonical Indexes on silver.position ==='
SELECT indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'silver' AND tablename = 'position'
ORDER BY indexname;

\echo '=== Speed Predicate Selectivity (sp > 5) ==='
SELECT
    COUNT(*) AS total_rows,
    COUNT(*) FILTER (WHERE sp > 5) AS rows_sp_gt_5,
    ROUND(100.0 * COUNT(*) FILTER (WHERE sp > 5) / NULLIF(COUNT(*), 0), 2) AS pct_sp_gt_5
FROM silver.position;

\timing on

-- ============================================================================
-- Query 1: Reports of one bus in one run in simulated-time order
-- Uses canonical UNIQUE index uq_silver_position_bus_run_ts(b_id, run_no, sim_ts)
-- ============================================================================

\echo '=== Q1 WITHOUT Index (uq_silver_position_bus_run_ts dropped in rollback tx) ==='
BEGIN;
ALTER TABLE silver.position DROP CONSTRAINT uq_silver_position_bus_run_ts;

EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM silver.position
WHERE b_id = 100005 AND run_no = 1
ORDER BY sim_ts;

ROLLBACK;

\echo '=== Q1 WITH Temporal B-tree Index (b_id, run_no, sim_ts) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM silver.position
WHERE b_id = 100005 AND run_no = 1
ORDER BY sim_ts;

\echo '=== Q1 Temporal B-tree Fresh Build Time (rolled back) & Canonical Index Size ==='
BEGIN;
CREATE INDEX idx_analytics_tmp_temporal
ON silver.position USING BTREE (b_id, run_no, sim_ts);
ROLLBACK;

SELECT
    indexname,
    pg_relation_size(('silver.' || indexname)::regclass) AS size_bytes,
    pg_size_pretty(pg_relation_size(('silver.' || indexname)::regclass)) AS index_size
FROM pg_indexes
WHERE schemaname = 'silver'
  AND indexname = 'uq_silver_position_bus_run_ts';

-- ============================================================================
-- Query 2: Distinct buses within 200 m of an entrance gate (EPSG:32637)
-- Deterministic gate lookup by zone_kind and zone_name
-- ============================================================================

\echo '=== Q2 WITHOUT Spatial GiST Index ==='
BEGIN;
ALTER TABLE silver.position DROP CONSTRAINT uq_silver_position_bus_run_ts;

EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT b_id
FROM silver.position
WHERE ST_DWithin(
    ST_Transform(geom, 32637),
    (SELECT key_point_utm
     FROM ref.zone
     WHERE zone_kind = 'entrance'
       AND zone_name = 'مدخل كوبري الجامعة الأول'
     LIMIT 1),
    200
);

ROLLBACK;

\echo '=== Q2 Spatial GiST Build Time & Size ==='
CREATE INDEX idx_analytics_position_geom_utm_gist
ON silver.position USING GIST (ST_Transform(geom, 32637));

ANALYZE silver.position;

SELECT
    indexname,
    pg_relation_size(('silver.' || indexname)::regclass) AS size_bytes,
    pg_size_pretty(pg_relation_size(('silver.' || indexname)::regclass)) AS index_size
FROM pg_indexes
WHERE schemaname = 'silver'
  AND indexname = 'idx_analytics_position_geom_utm_gist';

\echo '=== Q2 WITH Spatial GiST Index (isolated) ==='
BEGIN;
ALTER TABLE silver.position DROP CONSTRAINT uq_silver_position_bus_run_ts;

EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT b_id
FROM silver.position
WHERE ST_DWithin(
    ST_Transform(geom, 32637),
    (SELECT key_point_utm
     FROM ref.zone
     WHERE zone_kind = 'entrance'
       AND zone_name = 'مدخل كوبري الجامعة الأول'
     LIMIT 1),
    200
);

ROLLBACK;

DROP INDEX silver.idx_analytics_position_geom_utm_gist;

-- ============================================================================
-- Query 3: Reports per bus with speed > 5 km/h
-- ============================================================================

\echo '=== Q3 WITHOUT Speed B-tree Index ==='
BEGIN;
ALTER TABLE silver.position DROP CONSTRAINT uq_silver_position_bus_run_ts;

EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) AS report_count
FROM silver.position
WHERE sp > 5
GROUP BY b_id;

ROLLBACK;

\echo '=== Q3 Speed B-tree Build Time & Size ==='
CREATE INDEX idx_analytics_position_speed_btree
ON silver.position USING BTREE (sp);

ANALYZE silver.position;

SELECT
    indexname,
    pg_relation_size(('silver.' || indexname)::regclass) AS size_bytes,
    pg_size_pretty(pg_relation_size(('silver.' || indexname)::regclass)) AS index_size
FROM pg_indexes
WHERE schemaname = 'silver'
  AND indexname = 'idx_analytics_position_speed_btree';

\echo '=== Q3 WITH Speed B-tree Index (isolated) ==='
BEGIN;
ALTER TABLE silver.position DROP CONSTRAINT uq_silver_position_bus_run_ts;

EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) AS report_count
FROM silver.position
WHERE sp > 5
GROUP BY b_id;

ROLLBACK;

DROP INDEX silver.idx_analytics_position_speed_btree;

\timing off

\echo '=== Post-Benchmark Canonical Indexes on silver.position ==='
SELECT indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'silver' AND tablename = 'position'
ORDER BY indexname;

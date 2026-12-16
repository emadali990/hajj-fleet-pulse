-- Hajj Fleet Pulse
-- Milestone 4: Index Performance Analysis

-- Required indexes
CREATE INDEX IF NOT EXISTS idx_analytics_position_geom_utm_gist
ON silver.position USING GIST (ST_Transform(geom, 32637));

CREATE INDEX IF NOT EXISTS idx_analytics_position_speed_btree
ON silver.position USING BTREE (sp);


-- Test 1: Bus reports in time order without indexes

BEGIN;

ALTER TABLE silver.position DROP CONSTRAINT uq_silver_position_bus_run_ts;
DROP INDEX silver.idx_analytics_position_geom_utm_gist;
DROP INDEX silver.idx_analytics_position_speed_btree;

EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM silver.position
WHERE b_id = 100005 AND run_no = 3
ORDER BY sim_ts;

ROLLBACK;


-- Test 2: Bus reports in time order with indexes

EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM silver.position
WHERE b_id = 100005 AND run_no = 3
ORDER BY sim_ts;


-- Test 3: Buses within 200 meters without indexes

BEGIN;

ALTER TABLE silver.position DROP CONSTRAINT uq_silver_position_bus_run_ts;
DROP INDEX silver.idx_analytics_position_geom_utm_gist;
DROP INDEX silver.idx_analytics_position_speed_btree;

EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT b_id
FROM silver.position
WHERE ST_DWithin(
    ST_Transform(geom, 32637),
    (SELECT key_point_utm
     FROM ref.zone
     WHERE zone_id = 4),
    200
);

ROLLBACK;


-- Test 4: Buses within 200 meters with GiST

EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT b_id
FROM silver.position
WHERE ST_DWithin(
    ST_Transform(geom, 32637),
    (SELECT key_point_utm
     FROM ref.zone
     WHERE zone_id = 4),
    200
);


-- Test 5: Speed above 5 km/h without indexes

BEGIN;

ALTER TABLE silver.position DROP CONSTRAINT uq_silver_position_bus_run_ts;
DROP INDEX silver.idx_analytics_position_geom_utm_gist;
DROP INDEX silver.idx_analytics_position_speed_btree;

EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) AS report_count
FROM silver.position
WHERE sp > 5
GROUP BY b_id;

ROLLBACK;


-- Test 6: Speed above 5 km/h with indexes

EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) AS report_count
FROM silver.position
WHERE sp > 5
GROUP BY b_id;


-- Index storage sizes

SELECT
    indexname,
    pg_relation_size(('silver.' || indexname)::regclass)
        AS size_bytes,
    pg_size_pretty(
        pg_relation_size(('silver.' || indexname)::regclass)
    ) AS index_size
FROM pg_indexes
WHERE schemaname = 'silver'
AND indexname IN (
    'uq_silver_position_bus_run_ts',
    'idx_analytics_position_geom_utm_gist',
    'idx_analytics_position_speed_btree'
);

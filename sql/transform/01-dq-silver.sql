BEGIN;
SET LOCAL TIME ZONE 'UTC';
LOCK TABLE raw.position, raw.sim_status, ref.bus, ref.bus_plan IN SHARE MODE;
LOCK TABLE silver.position, dq.rejected_position IN ACCESS EXCLUSIVE MODE;

-- Check input tables
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM raw.position) THEN
        RAISE EXCEPTION 'No raw positions: run ingestion first';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM raw.sim_status WHERE runs >= 1) THEN
        RAISE EXCEPTION 'No run status: run ingestion first';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ref.bus_plan) THEN
        RAISE EXCEPTION 'No bus assignments: load reference data first';
    END IF;
END $$;

-- Run windows
CREATE TEMP TABLE dq_run ON COMMIT DROP AS
SELECT *, LEAD(window_start) OVER (ORDER BY window_start) AS next_start
FROM (
    SELECT DISTINCT ON (window_start) runs, window_start, speed_factor
    FROM raw.sim_status WHERE runs >= 1
    ORDER BY window_start, polled_at DESC, status_id DESC
) s;

-- Basic checks
CREATE TEMP TABLE dq_base ON COMMIT DROP AS
SELECT p.*, r.runs AS matched_run, r.window_start, r.speed_factor,
       sr.runs AS send_run,
       p.st::numeric - p.dt::numeric AS delay_ms,
       CASE
         WHEN p.b_id IS NULL OR p.st IS NULL OR p.dt IS NULL OR p.lt IS NULL
           OR p.ln IS NULL OR p.sp IS NULL OR p.ang IS NULL THEN 'missing_field'
         WHEN p.st NOT BETWEEN 1 AND 253402300799999
           OR p.dt NOT BETWEEN 1 AND 253402300799999
           OR p.lt NOT BETWEEN -90 AND 90 OR p.ln NOT BETWEEN -180 AND 180
           OR p.sp NOT BETWEEN 0 AND 200 OR p.ang NOT BETWEEN 0 AND 359
           THEN 'out_of_range'
         WHEN p.lt = 0 AND p.ln = 0 THEN 'zero_island'
         WHEN b.b_id IS NULL OR bp.b_id IS NULL THEN 'unknown_bus'
       END AS basic_rule
FROM raw.position p
LEFT JOIN ref.bus b ON b.b_id = p.b_id
LEFT JOIN ref.bus_plan bp ON bp.b_id = p.b_id
LEFT JOIN dq_run r ON p.dt >= r.window_start AND (p.dt < r.next_start OR r.next_start IS NULL)
LEFT JOIN dq_run sr ON p.st >= sr.window_start AND (p.st < sr.next_start OR sr.next_start IS NULL);

-- Clock offsets
CREATE TEMP TABLE dq_clock ON COMMIT DROP AS
SELECT b_id, send_run, COUNT(*) AS samples,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY delay_ms::double precision) AS median_delay
FROM dq_base WHERE basic_rule IS NULL AND send_run IS NOT NULL
GROUP BY b_id, send_run;

-- Rejection rules
CREATE TEMP TABLE dq_class ON COMMIT DROP AS
SELECT p.*,
       CASE
         WHEN basic_rule IS NOT NULL THEN basic_rule
         WHEN delay_ms < -1000 OR (c.samples >= 3 AND abs(c.median_delay - 500) > 30000)
           THEN 'clock_skew'
         WHEN delay_ms > 45000 THEN 'late'
         WHEN matched_run IS NULL THEN 'out_of_range'
       END::text AS rule_code
FROM dq_base p
LEFT JOIN dq_clock c ON c.b_id = p.b_id AND c.send_run = p.send_run;
CREATE UNIQUE INDEX ON dq_class(position_id);

-- Duplicates
WITH ranked AS (
    SELECT position_id, ROW_NUMBER() OVER (
        PARTITION BY b_id, matched_run, dt ORDER BY position_id) AS rn
    FROM dq_class WHERE rule_code IS NULL
)
UPDATE dq_class p SET rule_code = 'duplicate'
FROM ranked r WHERE p.position_id = r.position_id AND r.rn > 1;

-- Arrival order
WITH arrival AS (
    SELECT position_id, MAX(dt) OVER (
        PARTITION BY b_id, matched_run ORDER BY position_id
        ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS previous_max_dt
    FROM dq_class WHERE rule_code IS NULL
)
UPDATE dq_class p SET rule_code = 'out_of_order'
FROM arrival a WHERE p.position_id = a.position_id AND p.dt < a.previous_max_dt;

-- Simulated time and geometry
CREATE TEMP TABLE dq_points ON COMMIT DROP AS
SELECT position_id, b_id, matched_run AS run_no,
       to_timestamp((window_start::double precision +
           (dt::double precision - window_start) * speed_factor) / 1000.0) AS sim_ts,
       ST_SetSRID(ST_MakePoint(ln, lt), 4326) AS geom
FROM dq_class WHERE rule_code IS NULL;
CREATE UNIQUE INDEX ON dq_points(position_id);

-- GPS jumps
CREATE TEMP TABLE dq_edges ON COMMIT DROP AS
SELECT *, LAG(geom) OVER w AS prev_geom, LEAD(geom) OVER w AS next_geom,
          LAG(sim_ts) OVER w AS prev_ts, LEAD(sim_ts) OVER w AS next_ts
FROM dq_points
WINDOW w AS (PARTITION BY b_id, run_no ORDER BY sim_ts, position_id);

WITH distances AS (
    SELECT position_id,
           ST_DistanceSphere(prev_geom, geom) AS incoming_m,
           ST_DistanceSphere(geom, next_geom) AS outgoing_m,
           ST_DistanceSphere(prev_geom, next_geom) AS bridge_m,
           EXTRACT(EPOCH FROM sim_ts - prev_ts) AS incoming_s,
           EXTRACT(EPOCH FROM next_ts - sim_ts) AS outgoing_s,
           EXTRACT(EPOCH FROM next_ts - prev_ts) AS bridge_s
    FROM dq_edges
), spikes AS (
    SELECT position_id FROM distances
    WHERE incoming_m > 100 + 160.0 / 3.6 * incoming_s
      AND outgoing_m > 100 + 160.0 / 3.6 * outgoing_s
      AND bridge_m <= 100 + 160.0 / 3.6 * bridge_s
)
UPDATE dq_class p SET rule_code = 'impossible_jump'
FROM spikes s WHERE p.position_id = s.position_id;

-- Check remaining jumps
WITH remaining AS (
    SELECT q.*, LAG(q.geom) OVER w AS prev_geom, LAG(q.sim_ts) OVER w AS prev_ts
    FROM dq_points q JOIN dq_class c USING (position_id)
    WHERE c.rule_code IS NULL
    WINDOW w AS (PARTITION BY q.b_id, q.run_no ORDER BY q.sim_ts, q.position_id)
), jumps AS (
    SELECT position_id FROM remaining
    WHERE ST_DistanceSphere(prev_geom, geom) /
          NULLIF(EXTRACT(EPOCH FROM sim_ts - prev_ts), 0) * 3.6 > 160
      AND ST_DistanceSphere(prev_geom, geom) >
          100 + 160.0 / 3.6 * EXTRACT(EPOCH FROM sim_ts - prev_ts)
)
UPDATE dq_class p SET rule_code = 'impossible_jump'
FROM jumps j WHERE p.position_id = j.position_id;

-- Store results
DELETE FROM dq.rejected_position;
DELETE FROM silver.position;
INSERT INTO silver.position (position_id,b_id,run_no,sim_ts,st,dt,lt,ln,sp,ang,geom)
SELECT c.position_id,c.b_id,q.run_no,q.sim_ts,c.st,c.dt,c.lt,c.ln,c.sp,c.ang,q.geom
FROM dq_class c JOIN dq_points q USING (position_id)
WHERE c.rule_code IS NULL;

INSERT INTO dq.rejected_position (position_id,b_id,run_no,rule_code,reason,payload)
SELECT position_id,b_id,COALESCE(matched_run,send_run),rule_code,
       CASE rule_code
         WHEN 'missing_field' THEN 'Required GPS field is NULL'
         WHEN 'out_of_range' THEN 'Invalid field range or no matching run window'
         WHEN 'zero_island' THEN 'Latitude and longitude both zero'
         WHEN 'unknown_bus' THEN 'Bus not present in reference fleet assignments'
         WHEN 'clock_skew' THEN 'Future device time or persistent clock offset'
         WHEN 'late' THEN 'Server minus device time exceeds 45 seconds'
         WHEN 'duplicate' THEN 'Repeated bus/run/device timestamp'
         WHEN 'out_of_order' THEN 'Device timestamp older than an earlier received report'
         WHEN 'impossible_jump' THEN 'Implausible distance over simulated time (160 km/h + 100 m allowance)'
       END, payload
FROM dq_class WHERE rule_code IS NOT NULL;

-- Hourly counts
CREATE OR REPLACE VIEW dq.summary AS
SELECT date_trunc('hour', CASE WHEN rp.st BETWEEN 1 AND 253402300799999
                  THEN to_timestamp(rp.st / 1000.0) ELSE d.rejected_at END) AS hour_bucket,
       d.rule_code, COUNT(*) AS rejected_count, COUNT(DISTINCT d.b_id) AS distinct_buses
FROM dq.rejected_position d LEFT JOIN raw.position rp USING (position_id)
GROUP BY 1,2 ORDER BY 1,2;

-- Check row counts and overlap
DO $$ BEGIN
    IF (SELECT COUNT(*) FROM raw.position) <> (SELECT COUNT(*) FROM silver.position)
       + (SELECT COUNT(*) FROM dq.rejected_position)
       OR EXISTS (SELECT 1 FROM silver.position s JOIN dq.rejected_position d USING(position_id)) THEN
        RAISE EXCEPTION 'Data quality reconciliation failed';
    END IF;
END $$;
COMMIT;

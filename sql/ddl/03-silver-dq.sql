-- Cleansed GPS positions with strictly increasing sim_ts per bus run
CREATE TABLE IF NOT EXISTS silver.position (
    position_id bigint PRIMARY KEY REFERENCES raw.position (position_id),
    b_id bigint NOT NULL REFERENCES ref.bus (b_id),
    run_no integer NOT NULL CHECK (run_no >= 1),
    sim_ts timestamptz NOT NULL,
    st bigint NOT NULL CHECK (st > 0),
    dt bigint NOT NULL CHECK (dt > 0),
    lt double precision NOT NULL CHECK (lt BETWEEN -90.0 AND 90.0),
    ln double precision NOT NULL CHECK (ln BETWEEN -180.0 AND 180.0),
    sp real NOT NULL CHECK (sp >= 0.0 AND sp <= 200.0),
    ang smallint NOT NULL CHECK (ang BETWEEN 0 AND 359),
    geom geometry(Point, 4326) NOT NULL,
    CHECK (NOT (lt = 0.0 AND ln = 0.0)),
    CONSTRAINT uq_silver_position_bus_run_ts UNIQUE (b_id, run_no, sim_ts)
);

-- Quarantined records failing data-quality rules
CREATE TABLE IF NOT EXISTS dq.rejected_position (
    position_id bigint PRIMARY KEY REFERENCES raw.position (position_id),
    b_id bigint,
    run_no integer,
    rule_code text NOT NULL CHECK (rule_code IN (
        'duplicate', 'missing_field', 'out_of_range', 'zero_island',
        'late', 'out_of_order', 'impossible_jump', 'unknown_bus', 'clock_skew'
    )),
    reason text NOT NULL,
    payload jsonb,
    rejected_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_dq_rejected_rule_time ON dq.rejected_position (rule_code, rejected_at);

-- Hourly data-quality counts per rule
CREATE OR REPLACE VIEW dq.summary AS
SELECT
    date_trunc(
        'hour',
        CASE
            WHEN rp.st BETWEEN 1 AND 253402300799999
                THEN to_timestamp(rp.st / 1000.0)
            ELSE d.rejected_at
        END
    ) AS hour_bucket,
    d.rule_code,
    COUNT(*) AS rejected_count,
    COUNT(DISTINCT d.b_id) AS distinct_buses
FROM dq.rejected_position d
LEFT JOIN raw.position rp ON rp.position_id = d.position_id
GROUP BY 1, 2
ORDER BY 1, 2;

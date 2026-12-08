-- Raw GPS positions from the WebSocket feed
CREATE TABLE IF NOT EXISTS raw.position (
    position_id bigserial PRIMARY KEY,
    b_id bigint,
    st bigint,
    dt bigint,
    lt double precision,
    ln double precision,
    sp real,
    ang smallint,
    run_no integer,
    payload jsonb NOT NULL,
    ingested_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_raw_position_ingested_at ON raw.position (ingested_at);
CREATE INDEX IF NOT EXISTS idx_raw_position_bid_dt ON raw.position (b_id, dt);

-- Periodic /status snapshots for run_no and sim_ts calculation
CREATE TABLE IF NOT EXISTS raw.sim_status (
    status_id bigserial PRIMARY KEY,
    runs integer NOT NULL CHECK (runs >= 0),
    window_start bigint NOT NULL CHECK (window_start > 0),
    window_end bigint,
    run_end bigint,
    speed_factor double precision NOT NULL CHECK (speed_factor > 0),
    active_buses integer NOT NULL CHECK (active_buses >= 0),
    run_buses integer CHECK (run_buses >= 0),
    running boolean NOT NULL,
    finished boolean NOT NULL,
    payload jsonb,
    polled_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_raw_sim_status_runs_ws ON raw.sim_status (runs, window_start DESC);

-- Micro-batch ingestion audit log
CREATE TABLE IF NOT EXISTS raw.load_audit (
    batch_id bigserial PRIMARY KEY,
    batch_time timestamptz NOT NULL DEFAULT now(),
    row_count integer NOT NULL CHECK (row_count >= 0),
    first_st bigint,
    last_st bigint,
    CHECK (first_st IS NULL OR last_st IS NULL OR last_st >= first_st)
);

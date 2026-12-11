-- MobilityDB trajectories per bus per run (EPSG:32637)
CREATE TABLE IF NOT EXISTS mob.bus_run (
    b_id bigint NOT NULL REFERENCES ref.bus (b_id),
    run_no integer NOT NULL CHECK (run_no >= 1),
    traj tgeompoint NOT NULL,
    PRIMARY KEY (b_id, run_no)
);

CREATE INDEX IF NOT EXISTS idx_mob_bus_run_traj_gist ON mob.bus_run USING gist (traj);

-- Zone visit enter/exit/dwell events
CREATE TABLE IF NOT EXISTS mob.zone_event (
    event_id bigserial PRIMARY KEY,
    b_id bigint NOT NULL,
    run_no integer NOT NULL,
    zone_id integer NOT NULL REFERENCES ref.zone (zone_id),
    role text NOT NULL CHECK (role IN ('get_parking', 'set_parking', 'pickup', 'entrance', 'dropoff')),
    enter_ts timestamptz NOT NULL,
    exit_ts timestamptz NOT NULL,
    dwell_sec double precision NOT NULL CHECK (dwell_sec >= 0.0),
    CHECK (exit_ts >= enter_ts),
    FOREIGN KEY (b_id, run_no) REFERENCES mob.bus_run (b_id, run_no)
);

CREATE INDEX IF NOT EXISTS idx_mob_zone_event_bus_run ON mob.zone_event (b_id, run_no);
CREATE INDEX IF NOT EXISTS idx_mob_zone_event_zone_role ON mob.zone_event (zone_id, role);

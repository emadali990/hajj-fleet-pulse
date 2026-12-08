-- 1. Companies and offices
CREATE TABLE IF NOT EXISTS ref.company (
    company_id serial PRIMARY KEY,
    company_name text NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS ref.office (
    office_id serial PRIMARY KEY,
    company_id integer NOT NULL REFERENCES ref.company (company_id),
    office_number text NOT NULL,
    UNIQUE (company_id, office_number),
    UNIQUE (company_id, office_id)
);

-- 2. Carriers, plan types, and transport types
CREATE TABLE IF NOT EXISTS ref.carrier (
    carrier_id serial PRIMARY KEY,
    carrier_code text NOT NULL UNIQUE,
    carrier_name_en text NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS ref.plan_type (
    plan_type_id serial PRIMARY KEY,
    plan_type_name text NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS ref.transport_type (
    transport_type_id serial PRIMARY KEY,
    transport_type_name text NOT NULL UNIQUE,
    planned_trips smallint NOT NULL DEFAULT 1 CHECK (planned_trips >= 1)
);

-- 3. Buses (categories normalized from COATCH/COSTER typos)
CREATE TABLE IF NOT EXISTS ref.bus (
    b_id bigint PRIMARY KEY CHECK (b_id > 0),
    company_id integer NOT NULL REFERENCES ref.company (company_id),
    carrier_id integer NOT NULL REFERENCES ref.carrier (carrier_id),
    plate text NOT NULL UNIQUE,
    category text NOT NULL CHECK (category IN ('COACH', 'CITY BUS', 'COASTER', 'Open-top', 'People of Determination')),
    seats smallint NOT NULL CHECK (seats BETWEEN 1 AND 120)
);

CREATE INDEX IF NOT EXISTS idx_ref_bus_company ON ref.bus (company_id);
CREATE INDEX IF NOT EXISTS idx_ref_bus_carrier ON ref.bus (carrier_id);

-- 4. Transport plans
CREATE TABLE IF NOT EXISTS ref.plan (
    plan_id uuid PRIMARY KEY,
    company_id integer NOT NULL REFERENCES ref.company (company_id),
    office_id integer NOT NULL,
    plan_type_id integer NOT NULL REFERENCES ref.plan_type (plan_type_id),
    transport_type_id integer NOT NULL REFERENCES ref.transport_type (transport_type_id),
    period text NOT NULL,
    number_of_buses integer NOT NULL CHECK (number_of_buses > 0),
    allocated_hajj integer NOT NULL CHECK (allocated_hajj >= 0),
    timing_start_at time NOT NULL,
    timing_start_at_hijri smallint NOT NULL CHECK (timing_start_at_hijri BETWEEN 1 AND 30),
    timing_end_at time NOT NULL,
    timing_end_at_hijri smallint NOT NULL CHECK (timing_end_at_hijri BETWEEN 1 AND 30),
    path_geom_4326 geometry(LineString, 4326),
    path_geom_utm geometry(LineString, 32637),
    internal_path_4326 geometry(LineString, 4326),
    internal_path_utm geometry(LineString, 32637),
    updated_at timestamp NOT NULL,
    FOREIGN KEY (company_id, office_id) REFERENCES ref.office (company_id, office_id),
    CHECK (path_geom_4326 IS NOT NULL OR internal_path_4326 IS NOT NULL),
    CHECK ((path_geom_4326 IS NULL) = (path_geom_utm IS NULL)),
    CHECK ((internal_path_4326 IS NULL) = (internal_path_utm IS NULL))
);

CREATE INDEX IF NOT EXISTS idx_ref_plan_path_utm_gist ON ref.plan USING gist (path_geom_utm);
CREATE INDEX IF NOT EXISTS idx_ref_plan_internal_utm_gist ON ref.plan USING gist (internal_path_utm);

-- 5. Deduplicated shared zones
CREATE TABLE IF NOT EXISTS ref.zone (
    zone_id serial PRIMARY KEY,
    zone_name text NOT NULL,
    zone_kind text NOT NULL CHECK (zone_kind IN ('parking', 'pickup', 'entrance', 'dropoff')),
    geom_4326 geometry(Geometry, 4326) NOT NULL,
    geom_utm geometry(Geometry, 32637) NOT NULL,
    key_point_4326 geometry(Point, 4326),
    key_point_utm geometry(Point, 32637),
    CHECK ((key_point_4326 IS NULL) = (key_point_utm IS NULL))
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ref_zone_dedup ON ref.zone (zone_kind, zone_name, md5(ST_AsEWKB(geom_4326)));
CREATE INDEX IF NOT EXISTS idx_ref_zone_geom_4326_gist ON ref.zone USING gist (geom_4326);
CREATE INDEX IF NOT EXISTS idx_ref_zone_geom_utm_gist ON ref.zone USING gist (geom_utm);
CREATE INDEX IF NOT EXISTS idx_ref_zone_key_point_utm_gist ON ref.zone USING gist (key_point_utm);

-- 6. Bus-to-plan and plan-to-zone bridge tables
CREATE TABLE IF NOT EXISTS ref.bus_plan (
    b_id bigint PRIMARY KEY REFERENCES ref.bus (b_id),
    plan_id uuid NOT NULL REFERENCES ref.plan (plan_id),
    bus_key text NOT NULL UNIQUE,
    trips smallint NOT NULL DEFAULT 1 CHECK (trips >= 1),
    synthetic boolean NOT NULL DEFAULT false,
    service_fallback boolean NOT NULL DEFAULT false
);

CREATE INDEX IF NOT EXISTS idx_ref_bus_plan_plan_id ON ref.bus_plan (plan_id);

CREATE TABLE IF NOT EXISTS ref.plan_zone (
    plan_id uuid NOT NULL REFERENCES ref.plan (plan_id),
    zone_id integer NOT NULL REFERENCES ref.zone (zone_id),
    role text NOT NULL CHECK (role IN ('get_parking', 'set_parking', 'pickup', 'entrance', 'dropoff')),
    PRIMARY KEY (plan_id, role)
);

CREATE INDEX IF NOT EXISTS idx_ref_plan_zone_zone_id ON ref.plan_zone (zone_id);

\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE SCHEMA raw;
CREATE SCHEMA ref;
CREATE SCHEMA silver;
CREATE SCHEMA dq;
\ir ../sql/ddl/01-raw.sql
\ir ../sql/ddl/02-ref.sql
\ir ../sql/ddl/03-silver-dq.sql
INSERT INTO ref.company(company_id,company_name) VALUES (1,'Test company');
INSERT INTO ref.office(office_id,company_id,office_number) VALUES (1,1,'1');
INSERT INTO ref.carrier(carrier_id,carrier_code,carrier_name_en) VALUES (1,'T','Test carrier');
INSERT INTO ref.plan_type(plan_type_id,plan_type_name) VALUES (1,'Test type');
INSERT INTO ref.transport_type(transport_type_id,transport_type_name) VALUES (1,'Test transport');
INSERT INTO ref.plan(plan_id,company_id,office_id,plan_type_id,transport_type_id,period,number_of_buses,
allocated_hajj,timing_start_at,timing_start_at_hijri,timing_end_at,timing_end_at_hijri,
path_geom_4326,path_geom_utm,updated_at)
VALUES ('00000000-0000-0000-0000-000000000001',1,1,1,1,'Test',6,0,'00:00',1,'01:00',1,
ST_GeomFromText('LINESTRING(39.9 21.4,39.91 21.41)',4326),
ST_Transform(ST_GeomFromText('LINESTRING(39.9 21.4,39.91 21.41)',4326),32637),now());
INSERT INTO ref.bus(b_id,company_id,carrier_id,plate,category,seats)
SELECT n,1,1,'TEST-'||n,'COACH',49 FROM generate_series(1,6) n;
INSERT INTO ref.bus_plan(b_id,plan_id,bus_key)
SELECT b_id,'00000000-0000-0000-0000-000000000001','test:'||b_id FROM ref.bus;
INSERT INTO raw.sim_status(runs,window_start,speed_factor,active_buses,running,finished)
VALUES (1,1700000000000,10,6,false,true),(2,1700001000000,20,6,false,true);
INSERT INTO raw.position(b_id,st,dt,lt,ln,sp,ang,run_no,payload)
SELECT bid,1700000000000+ds,1700000000000+dd,lat,lon,speed,0,99,
       jsonb_build_object('fixture',label,'expected',expected)
FROM (VALUES
('valid_first',1,100500,100000,21.4,39.9,0,'silver'),
('exact_duplicate',1,100500,100000,21.4,39.9,0,'duplicate'),
('missing',1,105500,105000,NULL,39.9,0,'missing_field'),
('range',1,110500,110000,91.0,39.9,0,'out_of_range'),
('zero',1,115500,115000,0.0,0.0,0,'zero_island'),
('valid_second',1,120500,120000,21.4,39.9,0,'silver'),
('out_of_order',1,201000,198000,21.4,39.9,0,'out_of_order'),
('late',1,203000,121000,21.4,39.9,0,'late'),
('spike',1,205500,205000,21.45,39.9,0,'impossible_jump'),
('after_spike',1,210500,210000,21.4,39.9,0,'silver'),
('skew1',2,190500,100000,21.4,39.9,0,'clock_skew'),
('skew2',2,195500,105000,21.4,39.9,0,'clock_skew'),
('skew3',2,200500,110000,21.4,39.9,0,'clock_skew'),
('future',3,100500,190000,21.4,39.9,0,'clock_skew'),
('run2',4,1005500,1005000,21.4,39.9,0,'silver'),
('unknown',999,100500,100000,21.4,39.9,0,'unknown_bus'),
('same_key_first',6,100500,100000,21.4,39.9,0,'silver'),
('same_key_changed',6,100600,100000,21.4001,39.9,0,'duplicate')
) AS v(label,bid,ds,dd,lat,lon,speed,expected);
UPDATE raw.position SET dt=1700000200000,st=1700000200500 WHERE payload->>'fixture'='valid_second';
\ir ../sql/transform/01-dq-silver.sql
CREATE TEMP VIEW fixture_result AS
SELECT p.payload->>'fixture' AS fixture,p.payload->>'expected' AS expected,
       COALESCE(d.rule_code,CASE WHEN s.position_id IS NOT NULL THEN 'silver' END,'missing_output') AS actual
FROM raw.position p LEFT JOIN silver.position s USING(position_id)
LEFT JOIN dq.rejected_position d USING(position_id);
TABLE fixture_result;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM fixture_result WHERE actual IS DISTINCT FROM expected) THEN
        RAISE EXCEPTION 'Fixture classifications differ from expected';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM silver.position s JOIN raw.position r USING(position_id)
        WHERE r.payload->>'fixture'='run2' AND s.run_no=2
          AND s.sim_ts=to_timestamp(1700001100)) THEN
        RAISE EXCEPTION 'Run 2 timestamp calculation failed';
    END IF;
END $$;
\ir ../sql/transform/01-dq-silver.sql
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM fixture_result WHERE actual IS DISTINCT FROM expected)
       OR (SELECT COUNT(*) FROM raw.position) <> 18 THEN
        RAISE EXCEPTION 'Rerun failed';
    END IF;
END $$;
SELECT 'PASS: 18 fixture records, all nine rules, simulated time and rerun' AS test_result;

-- Build one trajectory per bus per simulation run
-- Coordinate system: UTM Zone 37N (EPSG:32637)
-- Split trajectories when GPS gaps exceed 5 minutes

INSERT INTO mob.bus_run (b_id, run_no, traj)

SELECT
    b_id,
    run_no,
    tgeompointSeqSetGaps(
        array_agg(
            tgeompoint(
                ST_Transform(geom, 32637),
                sim_ts
            )
            ORDER BY sim_ts
        ),
        INTERVAL '5 minutes'
    ) AS traj

FROM silver.position

GROUP BY b_id, run_no

ON CONFLICT (b_id, run_no)
DO UPDATE SET traj = EXCLUDED.traj;
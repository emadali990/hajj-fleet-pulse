-- Run after 01-dq-silver.sql. Redirect stdout to a scratch file (e.g., .local/dq_summary_output.md) to avoid overwriting docs/data_quality_report.md.
\set QUIET 1
\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on
\pset pager off
SET TIME ZONE 'UTC';
\qecho # Data Quality Report — Hajj Fleet Pulse
\qecho CEN2901 | Milestone 2 | Data Quality & Silver Cleansing
\qecho
\qecho **Method.** Raw GPS records are classified once using SQL validation, reference joins, window functions and spatial distances. Accepted rows go to silver.position; rejected rows retain their raw payload and reason. Run number and simulated time are reconstructed from raw.sim_status.
\qecho
\qecho **Measured results from the database used for this run**
SELECT format('Raw: %s | Accepted: %s | Rejected: %s | Rejection rate: %s%%',
 r.n,s.n,d.n,COALESCE(round(100.0*d.n/NULLIF(r.n,0),2)::text,'N/A'))
FROM (SELECT count(*) n FROM raw.position) r,
     (SELECT count(*) n FROM silver.position) s,
     (SELECT count(*) n FROM dq.rejected_position) d;
\qecho
\qecho | Rule | Rejected records |
\qecho |---|---:|
WITH rules(rule_code) AS (VALUES ('duplicate'),('missing_field'),('out_of_range'),('zero_island'),
 ('late'),('out_of_order'),('impossible_jump'),('unknown_bus'),('clock_skew'))
SELECT format('| %s | %s |',r.rule_code,COUNT(d.position_id))
FROM rules r LEFT JOIN dq.rejected_position d USING(rule_code)
GROUP BY r.rule_code ORDER BY r.rule_code;
\qecho
SELECT format('Reconciliation: %s. Overlap: %s. Hourly rule buckets (UTC): %s.',
 CASE WHEN (SELECT count(*) FROM raw.position)=(SELECT count(*) FROM silver.position)+(SELECT count(*) FROM dq.rejected_position)
 AND NOT EXISTS (SELECT 1 FROM silver.position s JOIN dq.rejected_position d USING(position_id)) THEN 'PASS' ELSE 'FAIL' END,
 (SELECT count(*) FROM silver.position s JOIN dq.rejected_position d USING(position_id)),
 (SELECT count(*) FROM dq.summary));
\qecho
\qecho **Thresholds and limitations.** Late: >45 s; clock skew: device time >1 s in the future or median delay offset >30 s with at least 3 samples. GPS: 160 km/h with a 100 m distance allowance, using simulated time. Isolated spikes are checked against their neighbors. Sparse observations, overlapping faults and ambiguous edge jumps can limit detection. Dropout means missing reports, not a row to reject. Counts above are observed rejects, not accuracy against ground truth.
\qecho
\qecho **Validation status.** Compare these results against the simulator fault log before claiming detection accuracy. Record the run source (local fault profile or instructor shared simulator) and any false positives/negatives in the final team report.

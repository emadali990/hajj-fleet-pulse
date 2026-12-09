# Hajj Fleet Pulse — Milestone 1: Local Ingestion Report

**Course:** CEN2901 Data Engineering  
**Test date:** 9 December 2026  
**Scope:** Local simulator development tests (not the graded shared-simulator run).

## 1. Ingestion method

The Python ingester receives GPS positions through WebSocket, flattens each frame's positions map, and inserts records into PostgreSQL (`raw.position`) in micro-batches when the buffer reaches 500 records or approximately one second has elapsed. Original records are preserved as JSONB. Simulator status is polled approximately every 60 seconds and saved in `raw.sim_status`. Each committed batch is recorded in `raw.load_audit`.

Automatic reconnection was tested by stopping and restarting the local simulator. The program logged retry delays of 1, 2, 4 and 8 seconds and resumed ingestion after reconnecting. A separate test confirmed that the program exited automatically after detecting the end of the simulation and an idle period.

## 2. Local test results

| Metric | Result |
|---|---:|
| GPS records stored | 57,382 |
| Load-audit rows (batches) | 660 |
| Sum of audited row counts | 57,382 |
| Simulator status snapshots | 41 |
| Reference buses | 2,090 |
| Transport plans | 57 |
| Bus-to-plan assignments | 2,090 |
| Shared geographical zones | 57 |
| Plan-to-zone links | 284 |
| Service fallback buses | 61 |

The stored row count equals the total audited row count, confirming aggregate count consistency. This does not establish that every record emitted by the simulator was received.

## 3. Row-count comparison

The simulator's nominal reporting interval is five seconds per active bus. The estimated number of records per minute is therefore:

`Expected records/min = (activeBuses / 5) × 60 = activeBuses × 12`

Actual records are grouped by database ingestion minute (`ingested_at`). Active bus counts are averaged from the available status snapshots in the same minute (`polled_at`). This is a snapshot-based estimate, not a continuous measurement of the active fleet.

For seven illustrative consecutive minutes (08:43–08:49 UTC), 3,729 records were stored versus an estimated 3,816, a ratio of 97.7%. This ratio is not a delivery or completeness rate. Other minutes show larger differences because the local tests included short observation windows, a deliberate interruption and restart, and changing fleet sizes. The reporting process also has random timing variation.

## 4. Limitations and next steps

- The 57,382 records are cumulative across multiple local tests, not a single uninterrupted full-feed capture.
- Some minutes are partial or contain no data; no expected value is available for 07:34 UTC because there was no status snapshot in that minute. Minutes absent from both tables are not included.
- The local simulator reused run numbers after a container restart. Use a separate clean database for the graded run to avoid mixing local test sessions with final data.
- The shared simulator URL and access token have not been provided at the time of these tests. Remote authentication, fault-profile ingestion and full-feed capture remain unverified.
- Repeat the report after collecting the complete graded feed. Export the load-audit table as supporting evidence.

## Appendix: Complete local per-minute results

All times are UTC on 9 December 2026. N/A means no status sample was available.

| Minute | Active buses | Expected records | Actual records |
|---|---:|---:|---:|
| 07:33 | 44 | 528 | 63 |
| 07:34 | N/A | N/A | 76 |
| 07:49 | 1,516 | 18,192 | 16,975 |
| 07:50 | 1,907 | 22,884 | 10,193 |
| 08:07 | 1,204 | 14,448 | 4,578 |
| 08:08 | 254 | 3,048 | 10,590 |
| 08:09 | 1,551 | 18,612 | 4,454 |
| 08:30 | 0 | 0 | 0 |
| 08:33 | 853 | 10,236 | 5,477 |
| 08:42 | 201 | 2,412 | 944 |
| 08:43 | 76 | 912 | 869 |
| 08:44 | 50 | 600 | 556 |
| 08:45 | 41 | 492 | 495 |
| 08:46 | 47 | 564 | 570 |
| 08:47 | 40 | 480 | 475 |
| 08:48 | 36 | 432 | 427 |
| 08:49 | 28 | 336 | 337 |
| 08:50 | 13 | 156 | 169 |
| 08:51 | 7 | 84 | 86 |
| 08:52 | 4 | 48 | 44 |
| 08:53 | 0 | 0 | 4 |
| 08:54 | 0 | 0 | 0 |
| 08:55 | 0 | 0 | 0 |
| 08:56 | 0 | 0 | 0 |
| 08:57 | 0 | 0 | 0 |
| 08:58 | 0 | 0 | 0 |
| 08:59 | 0 | 0 | 0 |
| 09:00 | 0 | 0 | 0 |
| 09:02 | 0 | 0 | 0 |
| 09:03 | 0 | 0 | 0 |
| 09:04 | 0 | 0 | 0 |
| 09:05 | 0 | 0 | 0 |
| 09:06 | 0 | 0 | 0 |
| 09:07 | 0 | 0 | 0 |
| 09:08 | 0 | 0 | 0 |
| 09:09 | 0 | 0 | 0 |
| 09:10 | 0 | 0 | 0 |
| 09:11 | 0 | 0 | 0 |
| 09:12 | 0 | 0 | 0 |
| 09:13 | 0 | 0 | 0 |
| 09:14 | 0 | 0 | 0 |
| 09:15 | 0 | 0 | 0 |

**Total actual records:** 57,382 across 42 reported minute rows.

**Sources:** `row_count_local.csv`; local PostgreSQL count and audit query; local reconnection and completion test logs/screenshots; Hajj Fleet Pulse handout, Milestone 1.

# Data Quality Report — Hajj Fleet Pulse
CEN2901 Data Engineering | Milestone 2

**Method.** SQL classifies raw GPS records into `silver.position` and `dq.rejected_position`. Checks cover missing fields, invalid ranges, zero coordinates, unknown buses, clock skew, late arrivals, duplicates, out-of-order reports and impossible jumps. Simulated timestamps use the run start and speed factor. `dq.summary` groups rejections by rule and server hour.

**Local test results (11 December 2026).** Of 65,911 stored raw records, 63,887 were accepted (96.93%) and 2,024 rejected (3.07%). The counts reconcile exactly. The separate 18-record fixture passed all nine rules, simulated-time checks and repeat execution.

| Rule | Rejected | Matched log events / expected reason |
|---|---:|---:|
| Duplicate | 629 | 635 / 629 |
| Out of order | 623 | 672 / 623 |
| Late | 245 | 246 / 245 |
| Missing field | 129 | 127 / 127 |
| Clock skew | 126 | 5 / 5 buses |
| Impossible jump | 122 | 124 / 114 |
| Zero coordinates | 76 | 75 / 75 |
| Unknown bus | 74 | 74 / 74 |
| Out of range | 0 | Fixture passed |
| **Total rejected** | **2,024** | — |

**Thresholds.** Late: over 45 s; clock skew: future device time over 1 s or persistent median offset over 30 s from the normal 500 ms delay (at least three samples). GPS jumps use simulated elapsed time, a 160 km/h upper bound and 100 m allowance to reduce false alarms from small position variations.

**Validation and limitations.** The local fault log contains 5,142 events, including events outside the captured sample and operational faults. Matching uses bus ID (emitted ID for unknown buses) and device timestamp; a matching rejection reason is counted once per logged event. Repeated keys and overlapping faults prevent exact row attribution, so these counts are not precision or recall estimates. Some matching events did not receive the expected reason, particularly out-of-order reports and jumps. Dropouts represent missing reports, not rejected rows. The sample began after the simulator started and ended early; validation against the instructor's full shared feed remains pending.

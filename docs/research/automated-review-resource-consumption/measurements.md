# Supporting measurement tables

Source: the authorized fixed ADS-only snapshot dated 2027-01-01. This file contains derived aggregates and safe task aliases only; it excludes canonical run IDs, provider session IDs, task snapshots and raw records. The repository is `tim-millar/agentic-developer-setup` for every row. `complete (0)` means a complete sidecar with no qualifying response measurements; `missing` means no usage sidecar.

## Per-run inventory and aggregate dimensions

Each token cell is `input total / uncached / cache read / cache write / output total / output reasoning`. Per-model response counts are listed separately. A `—` is unavailable, not zero. Runtime duration and cost are unavailable for these Codex usage records; run calendar elapsed is not model duration. Outcomes were available for all 36 runs.

| Safe task alias | Run start (UTC) | Codex client | Requested model | Usage state / responses | Observed model : responses | Token dimensions (six-field order above) | Outcome |
|---|---|---|---|---|---|---|---|
| #64-1 | 2026-09-19T10:22:02.000Z | 0.154.0 | unavailable | missing / — | — | — | available |
| #64-2 | 2026-09-19T10:51:33.000Z | 0.154.0 | unavailable | missing / — | — | — | available |
| #57 | 2026-09-20T10:04:30.000Z | 0.154.0 | gpt-5.6-sol | missing / — | — | — | available |
| #56 | 2026-09-27T07:45:50.000Z | 0.154.0 | unavailable | missing / — | — | — | available |
| #68 | 2026-09-28T22:52:07.000Z | 0.154.0 | unavailable | complete / 296 | codex-auto-review: 60, gpt-5.6-luna: 236 | 34,555,739 / 848,475 / 33,707,264 / 0 / 57,283 / 14,234 | available |
| #9 | 2026-09-30T22:34:30.000Z | 0.154.0 | unavailable | complete / 1009 | codex-auto-review: 199, gpt-5.6-luna: 810 | 135,402,718 / 10,660,318 / 124,742,400 / 0 / 247,736 / 81,954 | available |
| #79 | 2026-10-17T11:12:32.000Z | 0.162.1 | gpt-6.1-sol | complete / 226 | codex-auto-review: 69, gpt-5.6-luna: 2, gpt-6.1-sol: 155 | 35,582,381 / 1,845,165 / 33,737,216 / 0 / 193,069 / 75,749 | available |
| #10 | 2026-10-29T11:22:09.000Z | 0.164.0 | gpt-6.1-sol | complete / 242 | codex-auto-review: 84, gpt-5.6-luna: 2, gpt-6.1-sol: 156 | 42,301,799 / 2,398,823 / 39,902,976 / 0 / 180,128 / 95,273 | available |
| unavailable-1 | 2026-11-01T18:56:51.000Z | 0.164.0 | gpt-6-luna | complete (0) / 0 | none | 0 / 0 / 0 / 0 / 0 / 0 (no qualifying measurements) | available |
| #36 | 2026-11-01T18:57:02.000Z | 0.164.0 | gpt-6-luna | complete / 371 | codex-auto-review: 92, gpt-5.6-luna: 2, gpt-6-luna: 277 | 40,689,787 / 718,203 / 39,971,584 / 0 / 64,701 / 23,922 | available |
| #77 | 2026-11-04T00:16:03.000Z | 0.166.0 | gpt-6.1-sol | complete / 275 | codex-auto-review: 96, gpt-5.6-luna: 2, gpt-6.1-sol: 177 | 41,467,591 / 1,199,815 / 40,267,776 / 0 / 181,183 / 124,598 | available |
| unavailable-2 | 2026-11-07T14:29:28.000Z | 0.166.0 | gpt-6.1-sol | complete (0) / 0 | none | 0 / 0 / 0 / 0 / 0 / 0 (no qualifying measurements) | available |
| #13 | 2026-11-07T14:30:49.000Z | 0.166.0 | gpt-6.1-sol | complete / 523 | codex-auto-review: 195, gpt-5.6-luna: 2, gpt-6.1-sol: 326 | 79,158,449 / 2,627,121 / 76,531,328 / 0 / 280,704 / 152,883 | available |
| #87 | 2026-11-08T23:47:36.000Z | 0.167.0 | gpt-6.1-sol | complete / 218 | codex-auto-review: 86, gpt-5.6-luna: 2, gpt-6.1-sol: 130 | 28,985,622 / 1,189,142 / 27,796,480 / 0 / 89,319 / 53,243 | available |
| #92 | 2026-11-09T18:45:04.000Z | 0.167.0 | gpt-6-luna | complete / 31 | codex-auto-review: 9, gpt-5.6-luna: 2, gpt-6-luna: 20 | 720,729 / 89,817 / 630,912 / 0 / 5,389 / 1,713 | available |
| #89 | 2026-11-10T00:19:13.000Z | 0.167.0 | gpt-6.1-sol | complete / 382 | codex-auto-review: 83, gpt-5.6-luna: 2, gpt-6.1-sol: 297 | 68,587,959 / 1,447,479 / 67,140,480 / 0 / 199,944 / 139,531 | available |
| #86-1 | 2026-11-11T01:24:18.000Z | 0.167.0 | gpt-6.1-sol | complete / 23 | codex-auto-review: 6, gpt-5.6-luna: 2, gpt-6.1-sol: 15 | 1,324,077 / 129,965 / 1,194,112 / 0 / 4,777 / 1,464 | available |
| #98 | 2026-11-12T00:40:52.000Z | 0.167.0 | gpt-6-luna | complete / 146 | codex-auto-review: 31, gpt-5.6-luna: 2, gpt-6-luna: 113 | 9,995,983 / 172,495 / 9,823,488 / 0 / 25,178 / 8,358 | available |
| #86-2 | 2026-11-14T11:29:57.000Z | 0.167.0 | gpt-6.1-sol | complete / 280 | codex-auto-review: 120, gpt-5.6-luna: 2, gpt-6.1-sol: 158 | 55,228,622 / 1,684,942 / 53,543,680 / 0 / 223,834 / 145,624 | available |
| #11 | 2026-11-15T13:19:50.000Z | 0.167.0 | gpt-6.1-sol | complete / 240 | codex-auto-review: 80, gpt-5.6-luna: 2, gpt-6.1-sol: 158 | 48,289,269 / 1,953,653 / 46,335,616 / 0 / 178,600 / 114,360 | available |
| #102-1 | 2026-11-16T23:38:14.000Z | 0.169.0 | gpt-6.1-sol | complete / 5 | codex-auto-review: 2, gpt-5.6-luna: 2, gpt-6.1-sol: 1 | 6,764 / 1,260 / 5,504 / 0 / 17 / 0 | available |
| #102-2 | 2026-11-16T23:38:51.000Z | 0.169.0 | gpt-6.1-sol | complete / 179 | codex-auto-review: 69, gpt-5.6-luna: 2, gpt-6.1-sol: 108 | 23,847,231 / 835,903 / 23,011,328 / 0 / 120,809 / 82,129 | available |
| #103 | 2026-11-17T23:27:10.000Z | 0.169.0 | gpt-6-luna | complete / 298 | codex-auto-review: 42, gpt-5.6-luna: 2, gpt-6-luna: 254 | 23,933,893 / 433,989 / 23,499,904 / 0 / 56,325 / 28,983 | available |
| #90 | 2026-11-18T23:40:25.000Z | 0.170.0 | gpt-6-luna | complete / 163 | codex-auto-review: 5, gpt-5.6-luna: 2, gpt-6-luna: 156 | 13,875,185 / 152,817 / 13,722,368 / 0 / 18,611 / 7,724 | available |
| #12-1 | 2026-11-21T12:34:13.000Z | 0.170.0 | gpt-6.2-sol | complete / 154 | codex-auto-review: 37, gpt-5.6-luna: 2, gpt-6.2-sol: 115 | 22,641,634 / 514,402 / 22,127,232 / 0 / 93,696 / 35,318 | available |
| unavailable-3 | 2026-11-21T14:13:15.000Z | 0.170.0 | gpt-6.2-sol | complete (0) / 0 | none | 0 / 0 / 0 / 0 / 0 / 0 (no qualifying measurements) | available |
| #107 | 2026-11-21T14:14:48.000Z | 0.170.0 | gpt-6.2-sol | complete / 132 | codex-auto-review: 28, gpt-5.6-luna: 2, gpt-6.2-sol: 102 | 13,760,307 / 294,835 / 13,465,472 / 0 / 52,576 / 32,731 | available |
| #12-2 | 2026-11-21T15:58:41.000Z | 0.170.0 | gpt-6.2-sol | complete / 212 | codex-auto-review: 58, gpt-5.6-luna: 2, gpt-6.2-sol: 152 | 26,162,176 / 767,872 / 25,394,304 / 0 / 52,690 / 19,553 | available |
| #78-1 | 2026-11-22T12:53:48.000Z | 0.170.0 | gpt-6.2-sol | complete (0) / 0 | none | 0 / 0 / 0 / 0 / 0 / 0 (no qualifying measurements) | available |
| #78-2 | 2026-11-22T12:54:01.000Z | 0.170.0 | gpt-6.2-sol | complete / 116 | codex-auto-review: 41, gpt-5.6-luna: 2, gpt-6.2-sol: 73 | 9,018,244 / 369,284 / 8,648,960 / 0 / 40,079 / 16,212 | available |
| #91 | 2026-11-23T23:49:40.000Z | 0.171.0 | gpt-6.2-sol | missing / — | — | — | available |
| #71 | 2026-11-26T00:37:48.000Z | 0.172.0 | gpt-6-luna | complete / 817 | codex-auto-review: 202, gpt-5.6-luna: 2, gpt-6-luna: 613 | 97,346,691 / 1,985,027 / 95,361,664 / 0 / 267,303 / 132,793 | available |
| #115 | 2026-12-02T00:17:28.000Z | 0.172.0 | gpt-6-luna | complete / 267 | codex-auto-review: 22, gpt-5.6-luna: 2, gpt-6-luna: 243 | 18,428,402 / 185,842 / 18,242,560 / 0 / 28,634 / 8,359 | available |
| #114 | 2026-12-03T00:41:36.000Z | 0.173.0 | gpt-6-luna | complete / 117 | codex-auto-review: 20, gpt-5.6-luna: 2, gpt-6-luna: 95 | 5,164,271 / 179,183 / 4,985,088 / 0 / 15,006 / 4,533 | available |
| #118 | 2026-12-30T14:56:12.000Z | 0.178.0 | gpt-6-luna | complete / 373 | codex-auto-review: 48, gpt-5.6-luna: 1, gpt-6-luna: 324 | 35,964,404 / 387,264 / 35,577,140 / 0 / 48,020 / 11,869 | available |
| #119 | 2027-01-01T11:58:18.000Z | 0.178.0 | gpt-6-luna | complete / 441 | codex-auto-review: 62, gpt-5.6-luna: 1, gpt-6-luna: 378 | 42,056,621 / 447,504 / 41,609,117 / 0 / 49,649 / 10,650 | available |

The historical cohort is #68, #9, #79 and #10 (four runs, all usage-complete and measurement-bearing). The additional population is the remaining 32 runs: 23 usage-bearing, four complete with zero measurements and five missing usage sidecars. Thus the 36-run corpus has 31 complete sidecars, of which 27 are usage-bearing, plus four complete zero-measurement runs and five absent sidecars. Requested model is unavailable where the launcher did not record an explicit request; observed model identifiers are provider labels, not workflow roles.

## Model-specific aggregate dimensions

Token cells follow the six-field order defined above. Response share and uncached-input share use the applicable cohort response and uncached totals.

### Historical four-run cohort

| Observed model | Responses | Response share | Input total | Uncached | Cache read | Cache write | Output total | Output reasoning | Uncached share |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| codex-auto-review | 412 | 23.2% | 50,597,887 | 11,139,967 | 39,457,920 | 0 | 47,239 | 10,920 | 70.7% |
| gpt-5.6-luna | 1,050 | 59.2% | 135,459,320 | 2,991,352 | 132,467,968 | 0 | 270,454 | 88,899 | 19.0% |
| gpt-6.1-sol | 311 | 17.5% | 61,785,430 | 1,621,462 | 60,163,968 | 0 | 360,523 | 167,391 | 10.3% |
| **Total** | **1,773** | **100.0%** | **247,842,637** | **15,752,781** | **232,089,856** | **0** | **678,216** | **267,210** | **100.0%** |

### Additional 32 runs

| Observed model | Responses | Response share | Input total | Uncached | Cache read | Cache write | Output total | Output reasoning | Uncached share |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| codex-auto-review | 1,434 | 24.9% | 118,957,930 | 11,540,325 | 107,417,605 | 0 | 105,830 | 29,612 | 65.0% |
| gpt-5.6-luna | 44 | 0.8% | 202,204 | 74,204 | 128,000 | 0 | 520 | 125 | 0.4% |
| gpt-6-luna | 2,473 | 42.9% | 248,866,757 | 2,583,161 | 246,283,596 | 0 | 538,665 | 228,826 | 14.5% |
| gpt-6.1-sol | 1,370 | 23.8% | 277,024,885 | 2,654,325 | 274,370,560 | 0 | 1,225,994 | 798,322 | 14.9% |
| gpt-6.2-sol | 442 | 7.7% | 61,602,135 | 915,799 | 60,686,336 | 0 | 226,035 | 99,665 | 5.2% |
| **Total** | **5,763** | **100.0%** | **706,653,911** | **17,767,814** | **688,886,097** | **0** | **2,097,044** | **1,156,550** | **100.0%** |

### Combined 36-run corpus

| Observed model | Responses | Response share | Input total | Uncached | Cache read | Cache write | Output total | Output reasoning | Uncached share |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| codex-auto-review | 1,846 | 24.5% | 169,555,817 | 22,680,292 | 146,875,525 | 0 | 153,069 | 40,532 | 67.7% |
| gpt-5.6-luna | 1,094 | 14.5% | 135,661,524 | 3,065,556 | 132,595,968 | 0 | 270,974 | 89,024 | 9.1% |
| gpt-6-luna | 2,473 | 32.8% | 248,866,757 | 2,583,161 | 246,283,596 | 0 | 538,665 | 228,826 | 7.7% |
| gpt-6.1-sol | 1,681 | 22.3% | 338,810,315 | 4,275,787 | 334,534,528 | 0 | 1,586,517 | 965,713 | 12.8% |
| gpt-6.2-sol | 442 | 5.9% | 61,602,135 | 915,799 | 60,686,336 | 0 | 226,035 | 99,665 | 2.7% |
| **Total** | **7,536** | **100.0%** | **954,496,548** | **33,520,595** | **920,975,953** | **0** | **2,775,260** | **1,423,760** | **100.0%** |

## Interpretation and availability

All 31 present usage sidecars in this fixed snapshot state collection as complete. Five runs have no usage sidecar and are excluded from token denominators rather than treated as zero. Four complete sidecars contain no qualifying response events and contribute observed zero measurements. For the measured Codex fields, cache-write is observed zero; duration is null/unavailable and runtime cost is unavailable by source-interface contract. Reasoning output is reported as a dimension within output total, never added to output total. The model names above are exact provider-reported labels.


## Per-run, per-model token dimensions

Each row aggregates one exact observed model label within one run. Response and uncached-input shares use that run's corresponding total. Token columns retain the source field meanings; zero values are observed zeros.

| Safe task alias | Model | Responses | Response share | Uncached share | Input total | Uncached | Cache read | Cache write | Output total | Output reasoning |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| #68 | codex-auto-review | 60 | 20.3% | 51.0% | 5,028,538 | 433,082 | 4,595,456 | 0 | 4,373 | 1,120 |
| #68 | gpt-5.6-luna | 236 | 79.7% | 49.0% | 29,527,201 | 415,393 | 29,111,808 | 0 | 52,910 | 13,114 |
| #9 | codex-auto-review | 199 | 19.7% | 75.9% | 29,492,073 | 8,094,825 | 21,397,248 | 0 | 30,228 | 6,169 |
| #9 | gpt-5.6-luna | 810 | 80.3% | 24.1% | 105,910,645 | 2,565,493 | 103,345,152 | 0 | 217,508 | 75,785 |
| #79 | codex-auto-review | 69 | 30.5% | 34.7% | 5,723,130 | 640,762 | 5,082,368 | 0 | 5,888 | 1,664 |
| #79 | gpt-5.6-luna | 2 | 0.9% | 0.4% | 13,522 | 8,018 | 5,504 | 0 | 17 | 0 |
| #79 | gpt-6.1-sol | 155 | 68.6% | 64.8% | 29,845,729 | 1,196,385 | 28,649,344 | 0 | 187,164 | 74,085 |
| #10 | codex-auto-review | 84 | 34.7% | 82.2% | 10,354,146 | 1,971,298 | 8,382,848 | 0 | 6,750 | 1,967 |
| #10 | gpt-5.6-luna | 2 | 0.8% | 0.1% | 7,952 | 2,448 | 5,504 | 0 | 19 | 0 |
| #10 | gpt-6.1-sol | 156 | 64.5% | 17.7% | 31,939,701 | 425,077 | 31,514,624 | 0 | 173,359 | 93,306 |
| #36 | codex-auto-review | 92 | 24.8% | 55.6% | 7,200,400 | 399,376 | 6,801,024 | 0 | 6,086 | 1,209 |
| #36 | gpt-5.6-luna | 2 | 0.5% | 0.2% | 6,813 | 1,309 | 5,504 | 0 | 17 | 0 |
| #36 | gpt-6-luna | 277 | 74.7% | 44.2% | 33,482,574 | 317,518 | 33,165,056 | 0 | 58,598 | 22,713 |
| #77 | codex-auto-review | 96 | 34.9% | 81.8% | 7,883,154 | 981,778 | 6,901,376 | 0 | 6,168 | 1,483 |
| #77 | gpt-5.6-luna | 2 | 0.7% | 0.2% | 7,952 | 2,448 | 5,504 | 0 | 17 | 0 |
| #77 | gpt-6.1-sol | 177 | 64.4% | 18.0% | 33,576,485 | 215,589 | 33,360,896 | 0 | 174,998 | 123,115 |
| #13 | codex-auto-review | 195 | 37.3% | 78.2% | 19,575,893 | 2,054,869 | 17,521,024 | 0 | 14,707 | 4,153 |
| #13 | gpt-5.6-luna | 2 | 0.4% | 0.0% | 6,813 | 1,309 | 5,504 | 0 | 17 | 0 |
| #13 | gpt-6.1-sol | 326 | 62.3% | 21.7% | 59,575,743 | 570,943 | 59,004,800 | 0 | 265,980 | 148,730 |
| #87 | codex-auto-review | 86 | 39.4% | 83.3% | 6,939,892 | 990,196 | 5,949,696 | 0 | 6,383 | 1,663 |
| #87 | gpt-5.6-luna | 2 | 0.9% | 0.0% | 6,837 | 309 | 6,528 | 0 | 17 | 0 |
| #87 | gpt-6.1-sol | 130 | 59.6% | 16.7% | 22,038,893 | 198,637 | 21,840,256 | 0 | 82,919 | 51,580 |
| #92 | codex-auto-review | 9 | 29.0% | 23.8% | 120,987 | 21,403 | 99,584 | 0 | 611 | 262 |
| #92 | gpt-5.6-luna | 2 | 6.5% | 1.5% | 6,837 | 1,333 | 5,504 | 0 | 17 | 0 |
| #92 | gpt-6-luna | 20 | 64.5% | 74.7% | 592,905 | 67,081 | 525,824 | 0 | 4,761 | 1,451 |
| #89 | codex-auto-review | 83 | 21.7% | 54.3% | 7,434,437 | 785,861 | 6,648,576 | 0 | 6,655 | 1,774 |
| #89 | gpt-5.6-luna | 2 | 0.5% | 0.1% | 6,837 | 1,333 | 5,504 | 0 | 17 | 0 |
| #89 | gpt-6.1-sol | 297 | 77.7% | 45.6% | 61,146,685 | 660,285 | 60,486,400 | 0 | 193,272 | 137,757 |
| #86-1 | codex-auto-review | 6 | 26.1% | 26.0% | 137,153 | 33,729 | 103,424 | 0 | 636 | 384 |
| #86-1 | gpt-5.6-luna | 2 | 8.7% | 1.0% | 6,837 | 1,333 | 5,504 | 0 | 17 | 0 |
| #86-1 | gpt-6.1-sol | 15 | 65.2% | 73.0% | 1,180,087 | 94,903 | 1,085,184 | 0 | 4,124 | 1,080 |
| #98 | codex-auto-review | 31 | 21.2% | 35.2% | 1,256,800 | 60,768 | 1,196,032 | 0 | 2,242 | 499 |
| #98 | gpt-5.6-luna | 2 | 1.4% | 0.8% | 6,837 | 1,333 | 5,504 | 0 | 17 | 0 |
| #98 | gpt-6-luna | 113 | 77.4% | 64.0% | 8,732,346 | 110,394 | 8,621,952 | 0 | 22,919 | 7,859 |
| #86-2 | codex-auto-review | 120 | 42.9% | 82.0% | 13,016,339 | 1,381,011 | 11,635,328 | 0 | 5,976 | 2,081 |
| #86-2 | gpt-5.6-luna | 2 | 0.7% | 0.1% | 6,837 | 1,333 | 5,504 | 0 | 17 | 0 |
| #86-2 | gpt-6.1-sol | 158 | 56.4% | 18.0% | 42,205,446 | 302,598 | 41,902,848 | 0 | 217,841 | 143,543 |
| #11 | codex-auto-review | 80 | 33.3% | 87.7% | 9,367,439 | 1,713,423 | 7,654,016 | 0 | 6,135 | 1,657 |
| #11 | gpt-5.6-luna | 2 | 0.8% | 0.1% | 6,837 | 1,333 | 5,504 | 0 | 17 | 0 |
| #11 | gpt-6.1-sol | 158 | 65.8% | 12.2% | 38,914,993 | 238,897 | 38,676,096 | 0 | 172,448 | 112,703 |
| #102-1 | codex-auto-review | 2 | 40.0% | 0.3% | 4 | 4 | 0 | 0 | 0 | 0 |
| #102-1 | gpt-5.6-luna | 2 | 40.0% | 99.5% | 6,758 | 1,254 | 5,504 | 0 | 17 | 0 |
| #102-1 | gpt-6.1-sol | 1 | 20.0% | 0.2% | 2 | 2 | 0 | 0 | 0 | 0 |
| #102-2 | codex-auto-review | 69 | 38.5% | 55.3% | 5,453,922 | 462,178 | 4,991,744 | 0 | 6,380 | 2,315 |
| #102-2 | gpt-5.6-luna | 2 | 1.1% | 0.2% | 6,758 | 1,254 | 5,504 | 0 | 17 | 0 |
| #102-2 | gpt-6.1-sol | 108 | 60.3% | 44.6% | 18,386,551 | 372,471 | 18,014,080 | 0 | 114,412 | 79,814 |
| #103 | codex-auto-review | 42 | 14.1% | 31.3% | 1,867,060 | 135,860 | 1,731,200 | 0 | 3,187 | 990 |
| #103 | gpt-5.6-luna | 2 | 0.7% | 0.3% | 6,758 | 1,254 | 5,504 | 0 | 17 | 0 |
| #103 | gpt-6-luna | 254 | 85.2% | 68.4% | 22,060,075 | 296,875 | 21,763,200 | 0 | 53,121 | 27,993 |
| #90 | codex-auto-review | 5 | 3.1% | 15.5% | 108,905 | 23,657 | 85,248 | 0 | 431 | 200 |
| #90 | gpt-5.6-luna | 2 | 1.2% | 3.6% | 11,056 | 5,552 | 5,504 | 0 | 74 | 55 |
| #90 | gpt-6-luna | 156 | 95.7% | 80.9% | 13,755,224 | 123,608 | 13,631,616 | 0 | 18,106 | 7,469 |
| #12-1 | codex-auto-review | 37 | 24.0% | 48.8% | 3,273,236 | 250,900 | 3,022,336 | 0 | 3,502 | 1,304 |
| #12-1 | gpt-5.6-luna | 2 | 1.3% | 1.1% | 11,056 | 5,552 | 5,504 | 0 | 17 | 0 |
| #12-1 | gpt-6.2-sol | 115 | 74.7% | 50.1% | 19,357,342 | 257,950 | 19,099,392 | 0 | 90,177 | 34,014 |
| #107 | codex-auto-review | 28 | 21.2% | 44.7% | 1,315,296 | 131,680 | 1,183,616 | 0 | 2,483 | 927 |
| #107 | gpt-5.6-luna | 2 | 1.5% | 1.9% | 11,064 | 5,560 | 5,504 | 0 | 89 | 70 |
| #107 | gpt-6.2-sol | 102 | 77.3% | 53.5% | 12,433,947 | 157,595 | 12,276,352 | 0 | 50,004 | 31,734 |
| #12-2 | codex-auto-review | 58 | 27.4% | 53.8% | 3,201,284 | 413,060 | 2,788,224 | 0 | 4,040 | 1,126 |
| #12-2 | gpt-5.6-luna | 2 | 0.9% | 0.7% | 11,056 | 5,552 | 5,504 | 0 | 17 | 0 |
| #12-2 | gpt-6.2-sol | 152 | 71.7% | 45.5% | 22,949,836 | 349,260 | 22,600,576 | 0 | 48,633 | 18,427 |
| #78-2 | codex-auto-review | 41 | 35.3% | 57.6% | 2,146,178 | 212,738 | 1,933,440 | 0 | 2,841 | 722 |
| #78-2 | gpt-5.6-luna | 2 | 1.7% | 1.5% | 11,056 | 5,552 | 5,504 | 0 | 17 | 0 |
| #78-2 | gpt-6.2-sol | 73 | 62.9% | 40.9% | 6,861,010 | 150,994 | 6,710,016 | 0 | 37,221 | 15,490 |
| #71 | codex-auto-review | 202 | 24.7% | 45.9% | 18,681,430 | 910,678 | 17,770,752 | 0 | 15,490 | 3,828 |
| #71 | gpt-5.6-luna | 2 | 0.2% | 0.3% | 11,185 | 5,681 | 5,504 | 0 | 17 | 0 |
| #71 | gpt-6-luna | 613 | 75.0% | 53.8% | 78,654,076 | 1,068,668 | 77,585,408 | 0 | 251,796 | 128,965 |
| #115 | codex-auto-review | 22 | 8.2% | 27.7% | 812,359 | 51,527 | 760,832 | 0 | 1,916 | 545 |
| #115 | gpt-5.6-luna | 2 | 0.7% | 3.2% | 11,435 | 5,931 | 5,504 | 0 | 17 | 0 |
| #115 | gpt-6-luna | 243 | 91.0% | 69.1% | 17,604,608 | 128,384 | 17,476,224 | 0 | 26,701 | 7,814 |
| #114 | codex-auto-review | 20 | 17.1% | 32.2% | 608,245 | 57,717 | 550,528 | 0 | 1,778 | 589 |
| #114 | gpt-5.6-luna | 2 | 1.7% | 3.3% | 11,435 | 5,931 | 5,504 | 0 | 17 | 0 |
| #114 | gpt-6-luna | 95 | 81.2% | 64.5% | 4,544,591 | 115,535 | 4,429,056 | 0 | 13,211 | 3,944 |
| #118 | codex-auto-review | 48 | 12.9% | 60.7% | 3,322,142 | 235,147 | 3,086,995 | 0 | 3,558 | 801 |
| #118 | gpt-5.6-luna | 1 | 0.3% | 1.5% | 11,575 | 5,943 | 5,632 | 0 | 17 | 0 |
| #118 | gpt-6-luna | 324 | 86.9% | 37.7% | 32,630,687 | 146,174 | 32,484,513 | 0 | 44,445 | 11,068 |
| #119 | codex-auto-review | 62 | 14.1% | 52.0% | 5,235,375 | 232,765 | 5,002,610 | 0 | 4,625 | 1,100 |
| #119 | gpt-5.6-luna | 1 | 0.2% | 1.3% | 11,575 | 5,815 | 5,760 | 0 | 17 | 0 |
| #119 | gpt-6-luna | 378 | 85.7% | 46.7% | 36,809,671 | 208,924 | 36,600,747 | 0 | 45,007 | 9,550 |

## Requested reasoning-effort configuration

Requested reasoning effort is separate from the requested model field. Values below preserve launcher-recorded configuration; unavailable means no value was recorded.

| Safe task alias | Requested reasoning effort |
|---|---|
| #64-1 | unavailable |
| #64-2 | unavailable |
| #57 | high |
| #56 | unavailable |
| #68 | unavailable |
| #9 | unavailable |
| #79 | high |
| #10 | high |
| unavailable-1 | high |
| #36 | high |
| #77 | high |
| unavailable-2 | high |
| #13 | high |
| #87 | medium |
| #92 | medium |
| #89 | high |
| #86-1 | high |
| #98 | high |
| #86-2 | high |
| #11 | high |
| #102-1 | high |
| #102-2 | high |
| #103 | high |
| #90 | high |
| #12-1 | high |
| unavailable-3 | medium |
| #107 | medium |
| #12-2 | high |
| #78-1 | high |
| #78-2 | high |
| #91 | high |
| #71 | high |
| #115 | high |
| #114 | medium |
| #118 | high |
| #119 | high |

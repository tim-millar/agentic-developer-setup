# Automated review resource consumption investigation

## 1. Executive summary

**Established:** The four-run historical cohort is present in the authorized snapshot and its main headline figures reproduce exactly: 412 of 1,773 responses carry the `codex-auto-review` model label (23.2%); those responses contain 11,139,967 uncached input tokens, 70.7% of cohort uncached input. Run #9 accounts for most of that label's uncached input (approximately 8.09m). The 412 measurements are responses, not 412 proven review invocations.

**Supported interpretation:** the concentration combines high response volume and a materially lower cache-read proportion. In the historical cohort, review-labelled responses average 122,810 total input tokens, below the 144,926 mean for other labels, while averaging 27,039 uncached input tokens versus 3,389. In the combined snapshot the corresponding means are 91,850 versus 137,951 total input and 12,286 versus 1,905 uncached input. The measurements establish disproportionate uncached consumption and a cache-read disparity; they do not establish systematically larger total contexts or the cause of the cache disparity.

**Unresolved:** there is no supported join from a response to a review invocation or submitted GitHub review. The bounded inspection here did not establish review finding content and amendment causation well enough to assess value per resource. Token evidence is not cost or latency evidence.

**Disposition:** no orchestration, policy, or model change is justified by this evidence alone. Preserve independent review. A separate, narrowly scoped follow-up could investigate explicit review-to-PR evidence only if it can do so without transcript access or broad instrumentation.

## 2. Research scope and evidence inventory

Source was the authorized fixed ADS-only snapshot dated 2027-01-01. It contains 36 execution records, 31 complete usage sidecars, 27 usage-bearing runs, four complete zero-measurement sidecars, five runs without usage sidecars, and 36 outcome sidecars. The historical cohort is the four records for ADS #68, #9, #79 and #10, all complete and usage-bearing, with 1,773 measurements total. The other 32 runs contain 5,763 measurements: 23 usage-bearing, four complete with zero qualifying response events, and five with no usage sidecar. The combined 36-run corpus has 7,536 measurements. No investigation-generated records were included. Private run IDs and source paths are omitted; safe per-run inventory and derived resource dimensions are in [supporting measurement tables](measurements.md).

Execution timestamps and runtime versions vary across the snapshot; the historical cohort spans September–October 2026, while the additional population extends through January 2027. Expanded totals are descriptive, not a homogeneous controlled comparison. Outcome sidecars exist for all 36 executions, but availability does not supply response-to-review identity. The five executions without usage sidecars are unavailable for usage analysis, not zero-usage runs. The supplied checksum manifest was verified against all 103 listed files after resolving its run-relative paths under the snapshot's `runs/` directory. The read-only source snapshot was not modified.

The source contracts inspected were [`run-usage.md`](../../run-usage.md), [`run-telemetry.md`](../../run-telemetry.md), [`run-outcomes.md`](../../run-outcomes.md), the usage and outcome schemas, [`REVIEW.md`](../../../REVIEW.md), and [the code-review procedure](../../../.github/skills/code-review/SKILL.md). Usage records expose provider/model labels and successful response measurements. Codex usage has unavailable runtime cost; response duration is nullable. Outcome evidence describes GitHub lifecycle and reviews, not model-response ownership.

## 3. Resource measurements

Counts and token totals below are independently summed from source `usage.json` measurements. Tokens are integers; percentages are rounded to one decimal. `input_uncached` is used as recorded. Reasoning output is a subset/dimension and is not added to output total. Cache-write was zero in the examined Codex records.

### Historical cohort

| Model label | Responses | Input total | Uncached input | Cache read | Output total | Reasoning output |
|---|---:|---:|---:|---:|---:|---:|
| codex-auto-review | 412 | 50,597,887 | 11,139,967 | 39,457,920 | 47,239 | 10,920 |
| gpt-6.1-sol | 311 | 61,785,430 | 1,621,462 | 60,163,968 | 360,523 | 167,391 |
| gpt-5.6-luna | 1,050 | 135,459,320 | 2,991,352 | 132,467,968 | 270,454 | 88,899 |
| **Total** | **1,773** | **247,842,637** | **15,752,781** | **232,089,856** | **678,216** | **267,210** |

Review-labelled response share is 412/1,773 = **23.2%**. Uncached-input share is 11,139,967/15,752,781 = **70.7%**. Review-labelled aggregate cache-read/input-total is 78.0%; uncached/input-total is 22.0%. Other historical models combined are 97.7% cache-read and 2.3% uncached (192,631,936 / 197,244,750 and 4,612,814 / 197,244,750). These are ratios of summed eligible counts, not averages of response ratios.

| Task | Responses | Review-labelled responses | Review uncached input | All-model uncached input |
|---|---:|---:|---:|---:|
| #68 | 296 | 60 | 433,082 | 848,475 |
| #9 | 1,009 | 199 | 8,094,825 | 10,660,318 |
| #79 | 226 | 69 | 640,762 | 1,845,165 |
| #10 | 242 | 84 | 1,971,298 | 2,398,823 |

The per-run values are exact and independently reproduced. The #9 figures agree with the historical summary after rounding. Across review-labelled responses, mean total input is 50,597,887/412 = **122,810**, mean uncached input is 11,139,967/412 = **27,039**, median uncached input is **6,072**, and maximum uncached input is **263,014**. Other labels have mean total input 197,244,750/1,361 = **144,926**, mean uncached input 4,612,814/1,361 = **3,389**, median uncached input **1,050**, and maximum **348,732**. The uncached difference is not evidence that review-labelled total contexts are larger.

### Expanded usage-bearing snapshot

Across all 31 complete usage sidecars, 27 contain responses and four contain none. The combined corpus has 7,536 responses: input total 954,496,548; uncached 33,520,595; cache read 920,975,953; cache write 0; output total 2,775,260; reasoning output 1,423,760. The 32 additional runs contribute 5,763 responses, input total 706,653,911; uncached 17,767,814; cache read 688,886,097; cache write 0; output total 2,097,044; reasoning output 1,156,550. Five absent usage sidecars are excluded, not treated as zero. The full per-model token dimensions, per-run inventory and per-run aggregate dimensions are provided in [supporting measurement tables](measurements.md).

The combined `codex-auto-review` subset has 1,846 responses, 169,555,817 input total, 22,680,292 uncached input, 146,875,525 cache read, zero cache write, 153,069 output total and 40,532 reasoning output. Other model-label uncached totals are 3,065,556 (`gpt-5.6-luna`), 2,583,161 (`gpt-6-luna`), 4,275,787 (`gpt-6.1-sol`) and 915,799 (`gpt-6.2-sol`). Review-labelled responses are 24.5% of responses; their 22,680,292 uncached tokens are **67.7%** of 33,520,595.

For the combined corpus, review-labelled responses average 91,850 total input and 12,286 uncached input tokens; other labels average 137,951 total input and 1,905 uncached. Review-labelled median uncached input is **1,956** (n=1,846), maximum **263,014**. Other labels have median **403** (n=5,690), maximum **348,732**. For the additional 32-run population alone, review-labelled mean total/uncached input is 82,955 / 8,048; other-label means are 135,758 / 1,439. Review-labelled median/max uncached input are **1,549 / 222,188** (n=1,434); other-label median/max are **327 / 248,385** (n=4,329). Means and medians describe recorded response distributions, not independent review operations.

For the historical cohort, large individual inputs are concentrated in #9. The largest ten historical qualifying responses are:

| Rank | Task | Model label | Local sequence | Uncached input |
|---:|---:|---|---:|---:|
| 1 | #79 | gpt-6.1-sol | 113 | 348,732 |
| 2 | #9 | codex-auto-review | 628 | 263,014 |
| 3 | #9 | codex-auto-review | 624 | 262,952 |
| 4 | #9 | codex-auto-review | 743 | 256,913 |
| 5 | #9 | codex-auto-review | 416 | 255,349 |
| 6 | #9 | codex-auto-review | 833 | 254,955 |
| 7 | #9 | codex-auto-review | 270 | 250,389 |
| 8 | #9 | codex-auto-review | 977 | 249,126 |
| 9 | #9 | codex-auto-review | 521 | 248,453 |
| 10 | #9 | codex-auto-review | 771 | 248,406 |

Their combined uncached input is 2,638,289 tokens, 16.7% of historical cohort uncached input. The top ten consist of one non-review-labelled and nine review-labelled responses. This shows a tail of large requests alongside high response count.

For the **additional 32-run cohort**, the ten largest are #89 `gpt-6.1-sol` sequence 276 (248,385); #13 `gpt-6.1-sol` sequence 244 (233,830); #71 `gpt-6-luna` sequence 668 (228,400); #13 `codex-auto-review` sequence 261 (222,188); #102 `gpt-6.1-sol` sequence 118 (200,639); #13 `codex-auto-review` sequence 246 (198,346); #13 `codex-auto-review` sequence 236 (184,640); #11 `codex-auto-review` sequence 218 (174,350); #11 `codex-auto-review` sequence 215 (172,183); #11 `codex-auto-review` sequence 209 (169,648). They total **2,032,609**, or **11.4%** of the additional cohort's 17,767,814 uncached tokens. The **combined 36-run corpus has the same top ten as the historical cohort**, because its tenth-largest historical response (248,406) exceeds the largest additional-cohort response (248,385). The shared top ten total **2,638,289**, or **7.9%** of the combined corpus's 33,520,595 uncached tokens. Rank and cohort contribution are distinct from whether a response was necessary.

Combined review-labelled cache-read/input-total is **86.62%** and uncached/input-total **13.38%**. Other labels combined are **98.62%** cache-read and **1.38%** uncached. In the additional 32-run population, the corresponding review-labelled proportions are 90.30% / 9.70%, and other-label proportions 98.94% / 1.06%. Of 31 complete usage sidecars, 27 are measurement-bearing and four have zero qualifying measurements; five runs have no usage sidecar. Cache proportions use the 27 measurement-bearing sidecars. Four complete empty sidecars have no response-level ratios; measurements for five missing sidecars are unavailable. The provider interface does not establish why cache hits or misses occurred. Codex duration and runtime cost are unavailable; neither is zero. No prices, billing, latency, or subscription expenditure are inferred.

## 4. Attribution analysis

| Claim | Classification | Evidence and boundary |
|---|---|---|
| Responses with the exact `codex-auto-review` model label occurred | Directly observed | Provider usage measurements record this model string. |
| These are response measurements | Directly observed | Schema unit is a successful runtime-emitted response usage record. |
| Each response is an independent review invocation or pass | Unavailable | No invocation/pass identifier; response count cannot stand in for review count. |
| The label identifies all and only review-phase work | Unavailable | Model is an observed identifier, not a semantic phase field. |
| Repeated review of the same revision | Unavailable from usage | Outcome records may contain submitted review/revision evidence but do not join it to model responses. |
| Context was reprocessed | Plausible hypothesis | Large repeated inputs are consistent with it; token counts do not show semantic overlap or request cause. |
| Review findings caused subsequent amendments | Unavailable as a general join | Review timestamps and later changes can corroborate sequence, not causation or response ownership. |

Accordingly, this report uses “review-labelled” for model-specific measurements. GitHub reviews are separate events, not model-response events. No deterministic join was invented.

## 5. Explanatory hypotheses

| Hypothesis | Supporting evidence | Contrary evidence / unavailable evidence | Assessment and confidence |
|---|---|---|---|
| H1 Large context requirements | Review-labelled responses have large upper-tail total-input observations; substantial review context is plausible. | Historical and combined review-labelled mean total input is lower than other labels (122,810 vs 144,926; 91,850 vs 137,951). Context necessity and total-input tail comparisons by semantic review invocation are unavailable. | **Indeterminate**, low confidence in causal explanation. Higher uncached input does not establish larger total contexts. |
| H2 Repeated context processing | High response counts and repeated large uncached measurements are compatible with repeated computation. | No request/invocation identity or semantic-content fingerprint establishes overlap. Cache ratios do not prove duplicate content. | **Indeterminate**, low confidence. |
| H3 Multiple review passes | 412 historical and 1,846 combined review-labelled responses are directly observed; outcome sidecars include PR review/revision lifecycle evidence. | Responses are not invocation counts. GitHub submitted reviews and revisions are distinct units with no supported join to provider responses. | **Indeterminate**, low confidence. |
| H4 Unusually low cache reuse | Historical review-labelled cache-read share is 78.0% vs 97.7% for other labels; combined shares 86.62% vs 98.62%; additional-only shares 90.30% vs 98.94%. | Model/request mix differs, and provider cache causes are unavailable. The ratios do not establish a defect, duplicated semantics or avoidable work. | **Supported** as a descriptive disparity; cause is **indeterminate**, moderate confidence in measured ratios and low confidence in explanation. |
| H5 Provider-internal activity | The accepted interface records qualifying completed responses without workflow role, so non-explicit-review activity is possible. | The public contract does not identify provider-internal events or distinguish them from explicit review activity. No provider-internal categorization is observed. | **Plausible hypothesis**, low confidence. |
| H6 Task/review complexity | #9 dominates historical review-labelled uncached input; its associated PR has substantial adoption and validation scope. | No comparable task-complexity measure or response-to-PR attribution establishes complexity as the cause. Other large responses occur outside review-labelled measurements. | **Indeterminate**, low confidence. |
| H7 Useful verification | Public PRs #73 and #82 show concrete reported correctness/safety findings and amendment evidence; #80 records a quota-limited failure to review. | Selected examples are not representative and cannot be joined to token measurements. The #80 review did not complete, so it is not evidence of a completed no-finding pass. | **Partially supported** for examples only; low confidence for any corpus-wide usefulness conclusion. |

## 6. Qualitative review case studies

### PR #73 — dominant historical resource-consumption case

Selected because the authorized #9 outcome sidecar associates that run with PR #73, and #9 accounts for 8,094,825 review-labelled uncached tokens (72.7% of the historical review-labelled total). The PR explicitly closes issue #9 and covers framework adoption ownership metadata, validation and candidate comparison behavior.

Public comments reported concrete correctness/safety defects: a symlinked metadata directory could escape the repository-relative boundary ([finding](https://github.com/tim-millar/agentic-developer-setup/pull/73#discussion_r4161214322)); inherited Git environment could inspect or gate against the wrong repository ([finding](https://github.com/tim-millar/agentic-developer-setup/pull/73#discussion_r4174173236)); and mixed-type YAML keys could crash validation instead of producing diagnostics ([finding](https://github.com/tim-millar/agentic-developer-setup/pull/73#discussion_r4177087308)). These have credible contract, safety or availability consequences and fit the repository's Important class, rather than Nit. The review record reports the mixed-key issue fixed in the current head and describes deterministic key ordering plus top-level and nested regression coverage ([amendment evidence](https://github.com/tim-millar/agentic-developer-setup/pull/73#discussion_r4177216832)). The PR review summaries show subsequent revisions and eventual author approval/merge. Public evidence supports a finding report and that at least the mixed-key finding was addressed in code; it does not prove all concerns resolved or that review caused amendments. The #9 provider responses cannot be joined to these comments or individual review passes.

### PR #82 — safety finding, fix evidence, and a later distinct finding

Selected because it is associated with historical task #10 and exposes a concrete high-impact review/fix sequence. [The first public finding](https://github.com/tim-millar/agentic-developer-setup/pull/82#discussion_r4412120489) described reconciliation accepting locally modified ignored or hidden content without proving it committed. A subsequent PR comment documents a fix requiring HEAD/index/worktree agreement and lists real-Git regressions. This is strong evidence that the concern was addressed in code, though the comment alone does not prove causation or independent resolution. A later review raised a separate Git index flags issue, with a further proposed change; this illustrates that a review cycle can both identify a meaningful safety gap and leave additional findings. The PR merged after author approval, which does not itself establish every finding resolved.

### PR #80 — review evidence unavailable, not a negative result

Selected as a low-observable-contribution comparison case, associated with task #79. The [public review record](https://github.com/tim-millar/agentic-developer-setup/pull/80) says the automated reviewer could not review because the requester had reached a quota limit; the author later approved and the PR merged. There is therefore no automated finding to classify, and no basis to call this a no-finding or redundant review. The case demonstrates a provider/service limitation, not usefulness or lack of usefulness. The approved review state and merge are not evidence that automated review occurred.

Across these cases, findings reported, findings supported by visible implementation evidence, later code changes, reported resolution, and causal attribution remain distinct. Public PR records provide examples that review surfaced actionable safety and correctness concerns, including in the resource-dominant #9 case, but three selected cases cannot establish a generalized defect-detection rate or value per token. The runs' response measurements cannot be linked to individual PR review events.

## 7. Conclusions and recommendations

### Actionable now

None. The data establishes concentration, not avoidable work. Reducing review frequency, limiting passes, or compressing context would trade away independent verification without evidence that the affected work is redundant.

### Requires further evidence

No additional evidence-gathering issue is necessary to justify preserving review. If a later decision targets a specific review workflow change, use that change's own bounded PR case evidence and outcome criteria; do not add generic instrumentation merely to resolve attribution uncertainty that is not currently blocking a decision.

### No change recommended

Preserve current independent-review policy and orchestration pending stronger evidence. Do not infer cost or latency from tokens, or response/pass equivalence from the model label. No specific optimization issue is warranted by this investigation alone.

## 8. Reproduction instructions

The authorized investigator can reproduce the exact aggregates using the same fixed snapshot. Inventory all 36 `run.json` records; classify the four historical tasks (#68, #9, #79, #10) and the remaining 32 separately. Join sidecars by `run_id` locally; count absent usage sidecars, complete empty sidecars and measurement-bearing sidecars separately. For every available measurement group by exact `model`, sum `tokens.input_total`, `input_uncached`, `input_cache_read`, `input_cache_write`, `output_total`, and `output_reasoning`, and count measurements. Do not replace missing values with zero; the recorded cache-write zeros are observed values. Compute means as summed token count divided by eligible response count, medians over response-level recorded uncached values, and proportions from summed compatible numerators and denominators. Round displayed percentages to one decimal except where two decimals are used to preserve the supplied cache-share comparison. Sort outliers by uncached input descending, then numeric task number ascending and local sequence ascending; calculate historical, additional and combined top-ten sets separately, and divide each sum by the matching cohort's total uncached input. [Supporting tables](measurements.md) contain safe per-run inventory, full per-run model/token aggregates and cohort model dimensions. Preserve nullable duration and unavailable cost according to the source contract. No persistent analysis script was added. Public review records are linked in the case studies; outcome sidecars establish run-to-PR associations but do not join provider responses to review events.

The historical cohort headline counts, aggregates, per-run values, and top-ten contribution were independently reproduced. No private telemetry, identifiers, or paths are included.

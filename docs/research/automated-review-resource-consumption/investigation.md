# Automated review resource consumption investigation

## 1. Executive summary

**Established:** The four-run historical cohort is present in the authorized snapshot and its main headline figures reproduce exactly: 412 of 1,773 responses carry the `codex-auto-review` model label (23.2%); those responses contain 11,139,967 uncached input tokens, 70.7% of cohort uncached input. Run #9 accounts for most of that label's uncached input (approximately 8.09m). The 412 measurements are responses, not 412 proven review invocations.

**Supported interpretation:** the concentration combines high response volume and large contexts. Nearly all input is cache-read for every historical model group, while the review-labelled group still has a substantial uncached absolute total because its aggregate input is large. This does not establish waste or provider cache mechanics.

**Unresolved:** there is no supported join from a response to a review invocation or submitted GitHub review. The bounded inspection here did not establish review finding content and amendment causation well enough to assess value per resource. Token evidence is not cost or latency evidence.

**Disposition:** no orchestration, policy, or model change is justified by this evidence alone. Preserve independent review. A separate, narrowly scoped follow-up could investigate explicit review-to-PR evidence only if it can do so without transcript access or broad instrumentation.

## 2. Research scope and evidence inventory

Source was the authorized fixed ADS-only snapshot dated 2027-01-01. It contains 36 execution records, 31 usage sidecars and 36 outcome sidecars. All 31 usage records were included for the expanded descriptive cohort; the original cohort is the four records whose task identifiers are ADS #68, #9, #79 and #10. These records have complete collection state and respectively 296, 1009, 226 and 242 measurements. No investigation-generated records were included. Private run IDs and source paths are intentionally omitted.

Execution timestamps and runtime versions vary across the snapshot; the historical cohort spans September–October 2026, while the expanded cohort also includes later runs and a different Codex client version. Expanded totals are therefore shown separately and are descriptive, not a homogeneous controlled comparison. Outcome sidecars exist for all 36 executions, but availability does not supply response-to-review identity. The five executions without usage sidecars are unavailable for usage analysis, not zero-usage runs.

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

Review-labelled response share is 412/1,773 = **23.2%**. Uncached-input share is 11,139,967/15,752,781 = **70.7%**. Review-labelled aggregate cache-read/input-total is 78.0%; uncached/input-total is 22.0%. Other historical models combined are 98.1% cache-read and 1.9% uncached. These are ratios of summed eligible counts, not averages of response ratios.

| Task | Responses | Review-labelled responses | Review uncached input | All-model uncached input |
|---|---:|---:|---:|---:|
| #68 | 296 | 60 | 433,082 | 848,475 |
| #9 | 1,009 | 199 | 8,094,825 | 10,660,318 |
| #79 | 226 | 69 | 640,762 | 1,845,165 |
| #10 | 242 | 84 | 1,971,298 | 2,398,823 |

The per-run values are exact and independently reproduced. The #9 figures agree with the historical summary after rounding.

### Expanded usage-bearing snapshot

Across all 31 usage sidecars: 7,536 responses. `codex-auto-review`: 1,846 responses, 169,555,817 input total, 22,680,292 uncached input, 146,875,525 cache-read, 153,069 output and 40,532 reasoning output. Other model-label uncached-input totals were 3,065,556 (`gpt-5.6-luna`), 2,583,161 (`gpt-6-luna`), 4,275,787 (`gpt-6.1-sol`) and 915,799 (`gpt-6.2-sol`). Review-labelled responses are 24.5% of expanded responses and their uncached input is 67.9% of expanded uncached input (33,400,595 total). This larger snapshot continues to show concentration, but model-label semantics and changing client/runtime conditions limit causal interpretation.

Large individual inputs are concentrated in the historical #9 run. Median uncached input per response is 6,072 tokens for review-labelled measurements (n=412; max 263,014) and 1,050 for other labels (n=1,361; max 348,732). The largest ten qualifying responses are:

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

Cache-read and uncached counts are available for the included complete records. The provider interface does not let normalized counts establish why a cache hit/miss occurred. Codex duration and runtime cost are unavailable in the applicable source contract; neither is zero. No prices, billing, latency, or subscription expenditure are inferred.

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

| Hypothesis | Assessment | Evidence / contrary evidence / limitation |
|---|---|---|
| H1 Large context requirements | Partially supported | Review-labelled median is 6,072 uncached tokens and max 263,014; nine top-ten observations are review-labelled. This is consistent with substantial contexts, but necessary context cannot be distinguished from excess. |
| H2 Repeated context processing | Indeterminate | Large inputs across many responses are compatible; no content fingerprint or invocation linkage establishes overlap. Cache-read evidence does not establish semantic duplication. |
| H3 Multiple review passes | Indeterminate | 412 responses are directly observed, but passes/invocations are not. Submitted review and revision counts are different units. |
| H4 Low cache reuse | Partially supported | Review-labelled aggregate cache-read share is lower than other historical model labels (78.0% vs 98.1%). Cause and comparability are unknown. |
| H5 Provider-internal activity | Plausible, unverified | The interface includes qualifying completed response events without assigning workflow role; no undocumented internal interpretation is asserted. |
| H6 Task/review complexity | Indeterminate | A large task run dominates, and task scope/review obligations can plausibly drive context. No comparable complexity measure exists. |
| H7 Useful verification | Partially supported in selected cases | Public PR records show concrete review findings followed by reported resolution on #72 and #82. These cases do not establish response ownership or generalized value per token; see below. |

## 6. Qualitative review case studies

### PR #72 — substantive validation findings and later resolution

Selected because it is the historical #68 run's associated PR and has publicly visible review comments and subsequent review summaries. [A review comment](https://github.com/tim-millar/agentic-developer-setup/pull/72#discussion_r4128107589) identified that semantic validation failed to enforce a required skill category and requested a regression test. The comment describes a reproducible contract violation, consistent with an Important finding under the repository policy. A later Copilot review summary records that this finding was resolved and reports a different previously missed validation gap; the PR was subsequently merged. This establishes a reported finding and an observable later resolution status. The public record does not establish precisely which commit addressed each concern or that review caused the change. Review effort is labelled Lite in the public summaries; this is not a token-cost join.

### PR #82 — safety finding, fix evidence, and a later distinct finding

Selected because it is associated with historical task #10 and exposes a concrete high-impact review/fix sequence. [The first public finding](https://github.com/tim-millar/agentic-developer-setup/pull/82#discussion_r4412120489) described reconciliation accepting locally modified ignored or hidden content without proving it committed. A subsequent PR comment documents a fix requiring HEAD/index/worktree agreement and lists real-Git regressions. This is strong evidence that the concern was addressed in code, though the comment alone does not prove causation or independent resolution. A later review raised a separate Git index flags issue, with a further proposed change; this illustrates that a review cycle can both identify a meaningful safety gap and leave additional findings. The PR merged after author approval, which does not itself establish every finding resolved.

### PR #80 — review evidence unavailable, not a negative result

Selected as a low-observable-contribution comparison case, associated with task #79. The [public review record](https://github.com/tim-millar/agentic-developer-setup/pull/80) says the automated reviewer could not review because the requester had reached a quota limit; the author later approved and the PR merged. There is therefore no automated finding to classify, and no basis to call this a no-finding or redundant review. The case demonstrates a provider/service limitation, not usefulness or lack of usefulness. The approved review state and merge are not evidence that automated review occurred.

Across these cases, findings reported, findings supported by visible implementation evidence, later code changes, reported resolution, and causal attribution remain distinct. Public PR records provide useful examples that independent review surfaced concrete issues, but three selected cases cannot establish a generalized defect-detection rate or value per token. The runs' response measurements cannot be linked to individual PR review events.

## 7. Conclusions and recommendations

### Actionable now

None. The data establishes concentration, not avoidable work. Reducing review frequency, limiting passes, or compressing context would trade away independent verification without evidence that the affected work is redundant.

### Requires further evidence

No additional evidence-gathering issue is necessary to justify preserving review. If a later decision targets a specific review workflow change, use that change's own bounded PR case evidence and outcome criteria; do not add generic instrumentation merely to resolve attribution uncertainty that is not currently blocking a decision.

### No change recommended

Preserve current independent-review policy and orchestration pending stronger evidence. Do not infer cost or latency from tokens, or response/pass equivalence from the model label. No specific optimization issue is warranted by this investigation alone.

## 8. Reproduction instructions

The authorized investigator can reproduce the exact aggregate tables by reading every `usage.json` adjacent to the fixed snapshot's `run.json`, selecting the four task identifiers for the historical cohort, and grouping `measurements` by exact `model`. Sum `tokens.input_total`, `input_uncached`, `input_cache_read`, `input_cache_write`, `output_total`, and `output_reasoning` independently; count measurements; calculate shares from aggregate numerators and denominators. Include all 31 usage sidecars for the expanded snapshot, without treating the five absent sidecars as zero. Calculate response medians and maxima over recorded uncached-input values. Sort response-level uncached input descending, then task number and local sequence ascending for ties, to produce the top ten. Preserve null duration/cost as unavailable. This was an inline read-only calculation; no persistent analysis script was added. Public review evidence can be inspected at the linked PRs; outcome sidecars establish the run-to-PR associations but not response-to-review joins.

The historical cohort headline counts, aggregates, per-run values, and top-ten contribution were independently reproduced. No private telemetry, identifiers, or paths are included.

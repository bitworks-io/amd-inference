# FastLLM benchmark methodology

Protocol proposal v1, 2026-10-05. This is a test and publication specification, not evidence that every case has run. Current public recipe pages remain candidates. The original single-request producer and its reports stay unchanged; new concurrency reports require a separate reviewed publication contract.

## Purpose and scope

Measure useful work from the exact model artifact on the whole system, including responsiveness under concurrent agent requests, long-context behavior, correctness, capacity limits and sustained reliability. A short single-request throughput result is insufficient. Every serving artifact in the versioned catalog, including non-automatic experiments, receives an explicit coverage record for the applicable GPU/platform recipes. Mark untested, blocked, outside-policy and failed cells; never silently omit them or represent an unsupported recipe as a completed test.

The headline sequence prioritizes the catalog's automatic candidates on 7900 XT, 7900 XTX and R9700, followed by their other applicable quantizations and smaller tiers. This ordering does not exempt other catalog models from concurrency testing. Different artifacts, operating systems, backends, offload strategies and acceleration settings are separate configurations.

## Configuration identity

Before a measurement, bind the supervised run/process/listener to exact source, catalog, executable, model and launch-argument digests. Record quantization, context/KV types, attention, speculative decoding, fit behavior, selected devices, slot count and cache policy. Record the requested configuration and the effective server properties separately. An unknown physical adapter or driver binding remains unknown and prevents public promotion under the current result contract.

Include CPU model, active cores/threads, installed and usable RAM, DIMM capacities/configured speeds, motherboard/BIOS, OS patch level, GPU variant/count, driver/runtime, power plan/limits, display use and background-workload controls. Measure negotiated PCIe links/topology under a declared phase where supported. Memory bandwidth, channel operation and topology must not be inferred from nominal specifications. Record collection phase and uncertainty; do not retrofit later hardware observations into an earlier run. Public derivatives remove private identifiers while preserving relevant specifications.

## Three independent concurrency controls

| Control | Meaning | Required disclosure |
|---|---|---|
| Client concurrency C | Outstanding API requests submitted by the load generator | Submission/release timing, actual overlapping request intervals, queueing, completions and failures |
| Server slots S | Inference sequences the configured server can service | Requested and effective slots, per-sequence context and total context allocation |
| Worker count W | Separate serving processes/model copies | Exact per-worker GPU binding, routing, model and shared simultaneous measurement window |

Current normal Windows Ready checks require **S=1, W=1**. C=2/4/8 against it is a queue-pressure test, not evidence of parallel decoding. HTTP request overlap alone does not prove simultaneous GPU execution. Multi-slot continuous batching and dual-card workers require separate implementation and qualification; one model layer-split across two cards is neither two workers nor proof of a throughput gain.

For a future multi-slot experiment, compare two explicitly different policies: fixed per-user context while increasing total allocation, and fixed total allocation while dividing it among slots. Never label a total server allocation as context available to every user. Client concurrency alone does not multiply or divide a one-slot context budget. Effective per-sequence properties must be checked rather than assumed from arithmetic.

## Context and workload ladder

Start with useful **4K, 8K, 16K and 32K per-request windows**, adding the exact catalog ceiling when it is between tiers. Include smaller 1K/2K cases for calibration and mixed workloads. Add 64K/128K only in a separately reviewed experimental configuration when the exact model/backend and memory budget allow it. The current catalog ceiling is a recipe policy, not the model's architectural maximum or a measured fit curve; the current catalog tops out at 32K.

Every case records configured total/per-slot context, actual tokenizer-counted input, output target and actual output, including template/system/tool overhead. Reserve space for the output before constructing the input. A configured 32K server processing a 512-token prompt is not a 32K-context result. Confirm no truncation or context shifting altered the intended workload. If it did, fail that cell rather than calling the requested context tested.

| Workload family | Test intent |
|---|---|
| Historical baseline | Retain the exact 512/4,096 input and 128-output protocol for continuity; do not silently rewrite its producer or old reports. |
| Interactive | Short/medium actual inputs and 256/512 outputs; measure first visible text and completion latency. |
| Sustained output | 512 and, where output/context permits, 1,024 output tokens to reduce reliance on brief decode bursts. |
| Long occupied context | Increase actual input toward the effective per-request window, reserving output and protocol overhead. Check retrieval/answer quality separately from synthetic token speed. |
| Homogeneous contention | C=1,2,4,8 with equal input/output lengths; disclose S and W and retain queue delays. |
| Mixed lengths | A versioned short/long request mix in a declared order/seed; expose head-of-line blocking and per-class latency. |
| Agent fan-out | The same versioned collection of independent tasks run sequentially and concurrently; score task correctness, retries, total work completion and fairness. This needs its own task harness, not merely a throughput request batch. |

No input payload or completion text is exported by the performance collector. Preserve deterministic prompt-token digests and workload-generator provenance. Quality datasets and graders require their own version, license review, sample identifiers and privacy handling. A synthetic/repeated-prose workload is not evidence of realistic task accuracy.

## Execution, pressure and stopping

Run a single-client baseline first. Warm the exact configuration outside the measured window; report warmup count and warm/cold model state. The uncached baseline disables prefix reuse; a shared-prefix agent scenario is a separate named test with hit behavior and reuse policy recorded. Change one setting at a time for causal comparisons and counterbalance order where run-to-run drift is material.

Increase C through 1,2,4,8 at each safe applicable context. Start with five bounded measured waves per cell as a screening pass. Public latency-tail or capacity claims require a predeclared larger run: at least 100 request observations per workload/concurrency cell across at least three fresh serving runs, with errors and run-level variation retained. This minimum is a reporting floor, not a guarantee of precision. Report uncertainty and sample counts; do not present a five-sample p95 as a stable service-level estimate.

Barrier-released waves are a finite burst/closed-loop experiment. They do not measure a sustainable open-loop arrival rate or a production requests-per-second SLA. A later arrival-rate experiment must report scheduling lag, offered load and dropped/deadline requests to avoid hiding overload. Do not blend these workload types.

Predeclare per-request and whole-run deadlines, output/response limits and memory/cancellation guards. On OOM, server exit, identity change, wrong artifact/context, truncated output or failed correctness gate, retain the failure and stop escalation for that configuration. Do not reduce context, quantization, output length or offload policy silently. Retest an explicitly changed configuration under a new identity. Stop rather than attempt a destructive out-of-memory stress of the OS. Unknown memory peaks are not evidence of headroom.

After screening, qualify the proposed operating point with a bounded concurrent soak and post-run responsiveness/cleanup checks. Existing two-hour single-client soaks do not qualify concurrent use. Do not change drivers, clocks or power settings during a timed run. Telemetry collected outside timing cannot establish load-time peaks or throttling; telemetry inside timing needs declared scope, cadence/coverage and overhead assessment.

## Metrics and denominators

- Per request: actual input/output tokens, submit/start/first non-empty streamed text/end timestamps, end-to-end latency, engine-reported prefill/decode timing when valid, deadline/error/finish reason and output completeness. Client first-text latency includes queueing; do not relabel it as a measured server queue time without server evidence.
- Whole wave: elapsed time from release to the last request's terminal state, including failure/deadline time. **Successful complete output tokens / this common elapsed interval** is completed-output throughput; **successful complete requests / the same interval** is completed-request throughput. Disclose incomplete output separately. Never sum independently measured per-request token rates or discard a slow failed request from the denominator.
- Concurrency: client in-flight overlap is measured from request intervals; server execution overlap needs separate engine evidence. Neither is inferred from the requested C value.
- Summaries: median, range and distributions per request class, successful/failed/attempted counts, run-to-run variation and explicit small-sample warnings. Quality-adjusted goodput counts tasks meeting the predeclared correctness and latency criteria, not just responses with HTTP 200.
- Memory and power: dedicated/shared GPU memory, host pressure and energy per completed task where valid, phase-bound and supported. A model buffer log alone is not physical residency or total memory usage.

## Correctness and intelligence

Keep throughput and quality panels separate. The existing three-case semantic smoke is a startup diagnostic, not an intelligence score. A broader evaluation must identify dataset revision/license, exact model/tokenizer/chat template, task/sample split, sample count and denominator, selection seed, grader/version, sampling/thinking settings and permitted tools. Include structured-output/tool-call validity, retrieval at different positions in long inputs and task completion under contention. Repeat the same quality checks when changing quantization, KV cache, speculative decoding, offload or backend. Do not execute model-produced programs on a bench outside a separately reviewed isolation boundary.

A community score or another engine's published result is an external reference, not a Bitworks measurement. Different context, acceleration, data subsets and grading choices prevent an unqualified ranking.

### Independent-task screen v1

The separate `tools/task-quality-benchmark.ps1` screen uses the original, versioned task definitions and strict graders in `src/FastLlm.TaskWorkload.ps1`. It runs the **same eight tasks** at C1, C2 and C4, rather than giving the higher-concurrency condition more work. The tasks cover structured extraction, constrained answers, simple arithmetic and retrieval among deterministic distractors. This small hand-authored screen is neither a general intelligence benchmark nor a complete autonomous coding-agent evaluation. It executes no model-generated code and uses no external dataset.

Each task retains its prompt/reference identity, requested response format, actual server-reported input/output token counts, finish reason, end-to-end latency and grade. Raw prompts and model responses are not exported. Structured tasks explicitly request their schema; this is a different request protocol from the earlier unconstrained semantic canary. The predeclared grader trims leading/trailing whitespace only; legal JSON whitespace is accepted. Fenced JSON, extra text, wrong values and truncated answers are not cleaned up into passes. Earlier diagnostic failures remain unchanged.

At each concurrency level, correctly completed tasks are divided by the elapsed time of the complete attempted suite, including failed requests and between-wave work. Wave-level intervals are also retained. Planned, attempted, correct, incorrect, inconclusive and unattempted counts make an aborted screen visible; a short partial suite must not be ranked as a complete result. There are no hidden retries. In the default smoke mode, any failed or inconclusive task stops escalation to the next concurrency level. Request overlap on the normal S1/W1 server measures contention and queue pressure, not simultaneous GPU decoding.

V1 uses non-streamed responses. First-visible-text latency is therefore **not measured** and must remain null, not substituted with response-header time or completion latency. Distractor counts are text-generator settings, not token counts or context tiers. Actual usage counts are reported, but this screen does not verify complete chat-template tokenization, absence of input truncation, long-context fidelity, dedicated-memory residency or numerical equivalence. These remain separate tests. The usual contained-worker, run/process binding, source-integrity and partial-report rules apply; all qualification flags stay false. Passing mock tests establishes runner behavior only, not a model's accuracy or a recommended operating point.

### Finite quality assessment v1

The separate opt-in `-AssessmentMode` uses the same eight tasks, request bodies, strict graders and fixed C1/C2/C4 order, with at most 24 requests and no retry. It continues after a graded incorrect answer so imperfect models have a complete quality denominator. It still aborts on an inconclusive response, transport error, truncation, deadline, changed source or changed run/process identity. A wrong answer to a harmless task is not, by itself, evidence of a GPU fault; hardware warning holds remain separate and must not be bypassed with this mode.

Assessment reports use `private-task-quality-assessment`, protocol `task-quality-assessment-v1` and the declared `continue-incorrect-stop-inconclusive` policy. Execution completion and answer correctness are separate outcomes. Every wrong answer stays in the per-level counts, and its elapsed time stays in the full-suite denominator for correct-task throughput. Partial suites still have no completed-suite rate. A completed assessment with errors is neither a smoke pass nor quality qualification.

The original smoke reports remain immutable and must not be pooled with assessments as equivalent completed trials. This small fixed-order assessment has the same no-warmup, non-streaming, S1 queue-pressure and context-evidence limitations above. It is not a general intelligence score or a controlled backend/quantization comparison. Such comparisons need separately declared, matched arms and repeated trials. No assessment automatically selects a recipe or approves release.

### Separate failure-classification diagnostics

When an immutable strict task report cannot distinguish an incorrect value from extra formatting, a separately declared one-request diagnostic may classify the failure. Preserve the exact canonical prompt/reference, sampling settings, response parser and original strict grade; do not silently retry the assessment, normalize a failed answer into a pass, or revise its quality denominator. The private arithmetic diagnostic pins the historical case, uses only narrowly anchored whole-answer forms, retains no answer text or answer digest, and treats unsupported prose as unclassified. It checks run/process/source continuity and reports its request budget separately from an external process owner's deadline. A diagnostic classification applies only to that request and does not establish the cause of earlier responses whose text was not retained, a general quality score, or a release approval.

## Community evidence and coverage gaps

Use primary community reports, reproducible project notes and maintainer documentation to give useful setup guidance where Bitworks has not yet tested a configuration. Incomplete reports can still be useful: identify missing information rather than invent it or require the report to satisfy our laboratory publication contract. Display them separately as **not reproduced by Bitworks**, with the original author/link, retrieval date and an immutable source revision when available. A documentation snapshot is not necessarily the build used for the reported measurement.

Preserve the exact GPU memory variant/count, operating system (including WSL/container/VM distinctions), model generation/quantization, runtime/backend/build, host and PCIe constraints, occupied input versus configured context, output length, client demand versus execution slots, cache state and method wherever reported. Keep genuine unknowns explicit. Retain ranges, approximation, per-condition repetition counts and separate A/B passes; label which configuration produced each comparison arm. Reports by the same author on the same host are related evidence, not independent replications.

Keep per-request decode, aggregate serving throughput, synthetic microbenchmarks, warm-cache session time and quality scores distinct. Do not transfer Linux numbers to native Windows, larger-memory card results to a smaller variant, or total reusable KV capacity to a single request. Include negative findings such as spill, kernel fallback, instability and task-time regressions alongside successful configurations. A limitation on one measured software version is not automatically a limitation on later versions.

These observations may inform educational recipes and priorities for controlled lab trials, but they do not approve automatic installer selection, Bitworks rankings or hardware qualification. Track absent or conflicting evidence as dated coverage gaps. Public numeric community entries require their separate content-review/owner-approval path; subsequent source or record changes require fresh review. Preserve earlier accepted batches rather than silently rewriting them.

Maintain a separate editorial coverage index that joins frozen research registers by exact source digest and record ID. Count observations separately from related report groups; preserve card memory variants and Windows/Linux/WSL/unknown-platform boundaries. Record missing evidence at the scope actually reviewed, including model, context and concurrency where relevant. “Not located in this review” is not a claim that no such report exists. Such an index is a research aid, not a website approval or measured recipe. Publicly reviewed observations appear with their source links on the [Bitworks GPU pages](https://bitworks.io/amd-inference/); private editorial inputs are not part of the source-only benchmark-suite export.

When checking the current [research coverage index](research/COMMUNITY-COVERAGE-2026-10-05.json), read all three maps: `currentCoverage` binds the four original frozen registers, `supplementalCoverage` maps later reviewed records to the specific guidance they add and the questions that remain open, and `leadOnlyCoverage` makes retained regression/fix and tuning leads discoverable by their exact reported hardware/platform/model. Lead-only rows have no numeric benchmark metrics and do not close performance questions. An empty cell in the original-register map must not hide newer evidence. None of these maps changes the separately dated website intake/display state.

### Closing recipe gaps with external evidence

When a report supplies its harness, inspect the numerator as well as the timing window. Nonempty streaming events are not necessarily model tokens, and a silent fallback from API usage to chunk counts leaves token provenance uncertain. Preserve the author's label and values as reported, state the actual counter and timing formula beside them, and exclude event-rate proxies or unknown counter paths from verified token/s comparisons. Also check how repetitions are aggregated: a median across nine requests is not necessarily the median of three prompt medians. These limitations need not exclude useful setup observations or reproduction candidates.

Community evidence is a required supplement, not merely background reading. For each card/OS recipe without a direct Bitworks measurement, look for an exact-variant primary report and surface the relevant author-reported settings, outcomes and caveats as attributed guidance when supplied. Also check external reports for improvements and counterexamples where Bitworks already has measurements. A recipe may contain both evidence types; label each claim at its source rather than assigning the whole page a misleading “tested” badge.

Close the specific informational gap a source actually answers, while retaining the unanswered dimensions:

| Evidence located | What it can add to a recipe | What remains open |
|---|---|---|
| Author's working setup with no timing data | Attributed setup instructions and version-specific compatibility observations | Speed, quality, memory fit and sustained stability not demonstrated by that account |
| Exact-card single-request measurements | Reported single-request metric with its original timing/denominator under the stated configuration | Concurrent serving, longer occupied context and different quantizations |
| Concurrent or replicated-worker measurements | Reported aggregate throughput, stating whether generated tokens, completed requests or graded useful work; request latency and failures only when supplied | Unreported per-client rates, worker/card assignment, and matched split-versus-replica comparisons |
| Tuned kernel or backend fork | Pinned reproduction candidate with build, driver and configuration requirements | Inclusion in the installer until dependencies, licensing, correctness and matched performance are checked |
| Failure report with a later fix | Version-bounded warning and the author's reported resolution | Whether either behavior applies to our pinned build |

Every community-backed recommendation must link its source, name the applicable hardware/software combination, distinguish copied instructions from Bitworks-tested instructions, and state important unknowns beside the recommendation. Do not synthesize one apparently tested configuration from unrelated authors' model, context and speed settings. A useful incomplete recipe is preferable to an invented result; when no applicable report is found, retain a dated “evidence not yet located” note and a concrete next test/search.

Make that evidence discoverable from the recipe itself. An empty Bitworks results table should say that no **current Bitworks benchmark** is published for the recipe, not that no published results exist. When the exact GPU page contains approved community reports or scoped gap notes, link to that section beside the results area and explain that its evidence may use a different card count, OS, engine, model, quantization or context. Card-level evidence does not become an exact recipe match merely to make it visible: preserve the original associations and unknowns. A page with only a gap note must not promise measured reports; if neither reports nor notes are displayed, link to the GPU overview without a missing section anchor. Approval and installer qualification remain unchanged.

For example, the [dual-XT Windows author's report](https://www.reddit.com/r/Qwen_AI/comments/1wyo6l4/qwen_27b_and_flash_next_on_2_rx_7900_xt_am_i/) supplies a two-copy, 16-client aggregate observation. It closes the broad absence of a reported Windows replica result in our research, but not the narrower controlled C1/C2/C4/C8 split-versus-replica question, per-client latency, or confirmed card binding. Its separate mostly-empty-context Flash-Next runs do not establish occupied long-context performance. Keep the original failure reports and these new observations together; they are not contradictory measurements of one controlled configuration.

Research inclusion, website intake, owner display approval, physical qualification and automatic installer selection are separate states. External data can close editorial coverage without closing a release gate. Route new or corrected website content through Claude's existing intake workflow; do not change frozen batches or infer publication approval from a request to research gaps.

## Reproduction and publication

Existing entry points are `tools/benchmark.ps1` (single request), `tools/soak.ps1` (single-client reliability), `tools/semantic-smoke.ps1` (narrow correctness), `tools/task-quality-benchmark.ps1` (the independent-task screen above) and `tools/compare_benchmarks.py` (strict comparisons). `tools/benchmark-matrix.py` now emits a deterministic offline plan for every catalog artifact; it executes nothing. `tools/concurrency-benchmark.ps1` is a single-slot request-pressure collector with mock-process coverage, not a physically qualified concurrent Windows/AMD result. It uses a uniform fixed prompt per length, not a mixed subagent task set. Its CLI contains the collector in a child process; a controller abort record takes precedence over any child report, including one written immediately before forced termination. Preserve both files. Broad task-quality evaluation, sustained mixed-length arrivals, multi-slot serving and dual-worker measurements remain separate implementation/qualification work. New private report kinds do not automatically pass the website's existing result binder.

The owner-approved public source repository is [bitworks-io/amd-inference](https://github.com/bitworks-io/amd-inference). FastLLM names Bitworks' integration package for existing engines/models, not a new inference engine. The public methodology page links to the runner, workload definitions and tests; each future result must pin their immutable revision and a reviewed report schema/sanitized example. No sanitized physical result bundle is approved yet. Publish raw/sanitized evidence digests, complete settings, failures, context/concurrency coverage and limitations for each reviewed result. Source visibility does not itself qualify performance, grant an unselected source license or release an installer.

## Match the bench

`fast-llm.ps1 match` runs one pinned speed test on your own PC and prints one copyable line. Two numbers are comparable only when their test strings are identical.

**The test.** The model `qwen3.5-9b-q4-k-m` (its hash is checked against the catalog), a 16384-token context, one request at once, the pinned Vulkan engine from `config/catalog.json`, and the Resizable BAR workaround off. `match` starts its own server on 127.0.0.1 with fixed arguments (your saved settings are not read and are not written), runs the benchmark producer behind `tools/benchmark.ps1` with a 512-token prompt, 128 generated tokens and 5 repetitions, then stops the server on every path. It uses no network: a missing engine, model or licence receipt is a refusal that says to run `install` first. It must run as a standard user.

**The line.**

```
FastLLM match <median> tok/s (median of 5) | <test string> | driver <version> | PCIe <current> of <max> | peak <temp>
```

The test string is `fastllm:<app version or unknown>|b<engine build>|<model id>~<first 12 hex of the model sha256>@<context>x<slots>|rebar-<on|off|unknown>`. A field that could not be read prints `n/a`. The median is the decode speed (generated tokens per second) of the 512-token entry with exactly 5 samples. Resizable BAR comes from the same Vulkan heap detector `doctor` uses. When Resizable BAR is off, a second line says: "Resizable BAR is off on this PC. Turn it on in your BIOS for a comparable result."

**Exit codes.**

| Code | Meaning |
|---|---|
| 0 | Comparable: the line is printed. |
| 1 | Any other failure (a server that never became ready, a benchmark failure, no median of 5). An elevated (administrator) run also exits 1: the command line refuses it before `match` starts. |
| 2 | Refused before anything was measured: a server or `llama-server` process already running, the port in use, `-OutputPath` already exists or its folder is missing, the engine, model or licence receipt missing, a hash mismatch, the wrong engine, a non-loopback host, no GPU selected. |
| 3 | Not comparable: the model did not fit in GPU memory (a reduced-layer fit, spilled memory, a spill check that could not run, too little free VRAM on the one selected GPU), or more than one GPU selected. The lines are "NOT COMPARABLE: the model did not fit in GPU memory. Close other apps using the GPU and try again." and, for more than one GPU, "NOT COMPARABLE: multiple GPUs selected. The pinned test runs on one GPU." `match` needs exactly one selected GPU, and the free-VRAM check is on that one GPU. |
| 4 | A number is printed but it is not comparable because Resizable BAR and/or the app version is unknown. The line starts with `NOT COMPARABLE: <field> unknown | `. |

The start failure codes that `match` reports as not comparable (exit 3) are `gpu-partial-offload` (the engine put only some layers on the GPU) and `gpu-offload-evidence-missing` (the engine did not report where the layers went). They are recorded as `failureCode` in `status.json` when a start fails that way.

**What it never does.** It never downloads or installs anything, never changes your saved settings or API key, never uses an address other than 127.0.0.1, never runs elevated, never overwrites a file, and never leaves its server running. Its server start passes the internal `-NoReadyRecords` switch (not for normal use), so the start leaves no last-ready, device-identity or self-test record behind: Start at sign-in and model recovery keep your own setup. It writes only inside `<InstallRoot>\match\match-<UTC time>\` (the benchmark result, the server output and `match.json`), the new file named by `-OutputPath` if you give one, and the supervised start's own state files.

## Reference examples, not AMD evidence

[oMLX performance](https://omlx.ai/benchmarks/performance) and [intelligence](https://omlx.ai/benchmarks/intelligence) pages separate speed and quality and expose configuration/sample information. Its [public benchmark source](https://github.com/jundot/omlx/blob/main/scripts/bench.py) includes separate single-request and batching tests. These are useful transparency examples, not numerical baselines for Windows/AMD or code executed by FastLLM. The supplied shared Gemini summary was not accessible and is not a technical authority for this protocol.

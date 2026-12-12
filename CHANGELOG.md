# Changelog

FastLLM is in public Preview. Releases are signed by Bitworks LLC and published at https://github.com/bitworks-io/amd-inference/releases. Canary releases are pre-releases. Stable releases are the recommended download, starting with 2026.10.20.11.

## Unreleased

- **Match the bench:** `fast-llm.ps1 match` runs one pinned speed test (the 9B Q4_K_M model, a 16384-token context, one request at once) on your PC and prints one copyable line with the test string, or refuses with "NOT COMPARABLE" when the model did not fit in GPU memory. It starts and stops its own server, uses no network, and leaves your saved settings untouched. The start it runs uses an internal `-NoReadyRecords` switch (not for normal use), so your last-ready setup is untouched, and it needs exactly one selected GPU. A start whose engine puts only some layers on the GPU (or does not report where the layers went) now records the failure code `gpu-partial-offload` (or `gpu-offload-evidence-missing`) in the status instead of the generic `startup-or-runtime-check-failed`; the message text is unchanged. See docs/BENCHMARK-METHODOLOGY.md.
- **GPU memory check with Resizable BAR off:** when FastLLM turns on its Vulkan Resizable BAR mitigation (for example on a Radeon RX 580, which has no Resizable BAR), the engine copies the model into GPU memory through one system-memory buffer as large as the model's largest tensor, and keeps it. The GPU memory check counted that buffer as spilled memory and stopped the run. It now allows that buffer's size on top of the usual 256 MiB, using a per-model `vulkanStagingBytes` value in the model catalog, only when the mitigation is on and the engine version is verified. A model without that value, or a start without the mitigation, keeps exactly the old 256 MiB limit, and memory spilled beyond the allowance is still reported as spilled. The status block's GPU memory check gains `allowanceMiB` and `allowanceSource`.
- **Window fixes:** disabled buttons and controls now look disabled in the light and dark themes, and after Stop or an idle stop the Home status card shows its message once instead of twice.
- **More window fixes:** a Home card that needs attention offers Attach when a background run is ready. Settings shows the reason for an unavailable "2" requests at once under that row. An untouched Save no longer rewrites the settings file. The last start at sign-in no longer reads "Started" after a refused start. "Close FastLLM" and "Create a new key" answer No on Enter, and Escape answers No in every Yes/No question. In a Remote Desktop session, Choose another setup says why no setup can be offered.

## 2026.11.28.2 (stable)

- **A new FastLLM window:** FastLLM now opens a redesigned window built for Windows 11. A pane on the left goes to Home, Models, Connect, Tools and Settings, and the status card on Home shows whether FastLLM is running, with which model and at which address.
  - It follows the Windows light, dark or high contrast theme, the display scaling and the text size. On Windows 11 22H2 and later it uses the Mica background; earlier versions get a solid background. It works with the keyboard and with Narrator.
  - Settings is now a page: your changes apply when you press Save, and FastLLM asks before you leave the page with unsaved changes. It also shows the context profile and requests at once, which until now only the command line could change. The embeddings settings appear when an approved embedding model is available, or when embeddings are already on.
  - Dialogs have the new look. They ask the same questions with the same choices, and Enter and Escape do what they did before.
  - The previous window has been removed, and with it the `-Window` option of `fast-llm-ui.ps1`.
  - A PC that cannot run the new window (it needs .NET Framework 4.7.1 or later) gets a plain message that says how to use the command line, which keeps working.
  - Nothing changes in how models are chosen, downloaded or run. The new window adds no network access and no telemetry.

- **Re-published Qwen3.8 27B files (UD IQ4_XS, Q4_K_M, Q5_K_M, Q6_K_M):** the upstream conversion was re-quantized from identical weights, so the catalog now lists four new entries with a revision suffix in the id and in the local file name (for example `qwen3.8-27b-ud-q4-k-m-4af51b35`). The downloads and the pinned size and SHA-256 are the new files; the weights and licence are the same as before.
  - The four old entries stay in the catalog and are marked superseded (`supersededBy`). A superseded model is never planned, picked by a recipe, preloaded, switched to or shown in the model picker, and an explicit request for one is refused with `model-superseded`, naming its replacement. An old file already on disk stays listed, can be removed, and is never downloaded again.
  - The measured recipes for the RX 7900 XT and RX 7900 XTX now name the new files. Their expected speeds were measured on the previous file revision and the new revision is being verified: the plan says so, and the below-expected self-test message (command line and window) repeats it. Until new measurements are published these recipes ship in canary releases only; a stable release build refuses them.
  - The Q5_K_M and Q6_K_M files are checked for size, SHA-256 and licence but not benchmarked. The re-published Q5_K_M file is about 95 MiB larger and no longer fits the 24 GB conservative budget.
  - Catalog version 2026.11.25-alpha.1. A plan saved under an earlier catalog version is re-planned at start.
- **Saved context profile, requests at once and embeddings now apply to the window and to start at sign-in:** the window's Start in background and the start at sign-in now use the saved context profile, requests at once and embeddings exactly as `fast-llm.ps1 start` does; before, they ignored all three and started the default setup without saying so. When that setup cannot run they refuse and say so, never start something else: with no measured setup for the model and engine the background run ends as failed (`serving-profile-not-measured`) and the window and `status` say which setting to change, and a start at sign-in with embeddings on and no approved embedding model installed is not started (`embeddings-no-model`; the next time you open the window and in `status` FastLLM says why and how to fix it: install an approved embedding model, or turn embeddings off in Settings or with `fast-llm.ps1 settings -Embeddings off`). A model switch inside such a run plans the other model with the same profile and requests at once, and is refused when that model has no measured setup. With the three settings at their defaults nothing changes: the same server arguments and the same request.
- **Privacy and parsing:** text the engine prints while it starts is now checked for a port-in-use error without being passed to a PowerShell command, so Windows PowerShell logging cannot record it. The port in a status endpoint is read from ASCII digits only.
- **Measurement tools and serving profiles:** the benchmark now refuses a run started with a context profile, a second slot or a q8_0 KV cache, as it already refuses other non-default setups, and the concurrency tool and the diagnostics now also refuse a one-slot profile or q8_0 run (they already refused two slots). `tools/task-quality-benchmark.ps1` can opt in with `-AllowServingProfile` (and `-AcceptedLanes` for another engine lane): its report then states the serving setup it measured, and `tools/compare_task_quality.py` refuses to compare reports with different setups. The default run and its server arguments are unchanged.
- **API key (optional, off by default):** Settings... in the window (**Require an API key**) or `fast-llm.ps1 settings -ApiKey on|off|rotate|show` makes the server require a key from the next start. `settings.json` holds only the flag; the key is kept under Windows per-user protection and reaches the server through its environment, never its command line, so the server arguments are unchanged and `status`, the run log and the support bundle cannot contain it. FastLLM does not start when the key is on but cannot be read (`api-key-unavailable`), or when a key is stored and `settings.json` does not say whether to use it (`api-key-setting-unreadable`; an installation that never had a key is unaffected), and says the key is on only after a request without it was refused (401) and one with it was answered; otherwise it stops the server (`api-key-not-enforced`). Connect an app shows `API key: ********` with Show and Copy, and each client card takes the key in the setting that client's documentation names. `status` gains `apiKey`, `apiKeyId` (a short public id) and `apiKeyOutputLinesDropped` (a count of server output lines that were dropped because they held the key) only when the key is on. The benchmark report tool refuses a run started with the key on.
- **Reinstall the previous version:** `fast-llm.ps1 update -Previous` and a Reinstall previous version button in the window go back exactly one version, from the signed release page only, after a confirmation that names both versions. It is explicit (never automatic; the confirmation is always asked, so `-Unattended` and `-Yes` are refused), refused when a newer release exists, when the older version has a known security problem the installed one fixes, when the two versions cannot share data, while the API key is on or its setting cannot be read (an older version cannot use the key and would serve without one; turn the key off first, decided before any request), or when the record of the previous version is missing. It passes the same checks as an update (SHA256SUMS, size, SHA-256, Bitworks signature, exact version, file integrity). The reinstall is recorded (versions and times only) and included in the support bundle, and the update banner stays quiet about the version just left until a newer release appears. A normal update still refuses an older release.
- A run that fails because the model doesn't fit now reports `model-does-not-fit` or `no-profile-fits` instead of the generic code.
- **Failure messages in the window:** a failed action's message now shows whole in the window, on one line, without the script path or PowerShell error details; the text is unchanged. Other programs that run `fast-llm.ps1` and capture its error output get the same text and encoding as before, now on one line without PowerShell's error decoration.
- **Failed actions in the window:** a failed action now shows the message without PowerShell's error details (the script path, the At/code lines, CategoryInfo and FullyQualifiedErrorId), and **Copy full output** copies everything that was captured, unchanged. The copy is dropped when the next action starts.
- **Switching models from the window (optional):** Settings... has **Allow switching models while FastLLM runs** (off by default, applies from the next start). With it on, **Switch model...** lists each model with whether it fits (an estimate from the free GPU memory measured before the current model was loaded), is not installed or is refused, and asks the running FastLLM to switch. The window shows the outcome under the status line and, between the old and the new model, "Switching to ..." with Stop still available. A model that is the target of a pending switch cannot be removed.
- On a small screen or with large text, Settings... scrolls and Save and Cancel stay visible; the Settings window is never taller than the screen.
- **Model preload:** with an approved-models list, the preload set now also includes every approved catalog model that no tier or recipe picks (reason `approved`, after the tier models, smallest first). Without a list the set is unchanged.
- **Settings and Start in background:** the Thinking choice in Settings is now shown in full instead of being partly covered by its label. A refused Start in background caused by who owns the install or model folder now says to use a folder that only your Windows user owns, instead of suggesting a model is missing.
- **Release notes:** the GitHub release text is now read from the annotated release tag. A tag without an annotation stops the release instead of publishing the commit message as the notes.
- **Stop when idle (optional):** Settings... (and `fast-llm.ps1 settings -IdleStopMinutes`) can stop the model after 15, 30 or 60 minutes without requests, which frees its GPU memory. Off by default; the server arguments are unchanged. Apps get no answer until you start FastLLM again. `tools/benchmark.ps1`, the benchmark report tool, refuses a run started with it on.
- **GPU memory check:** after start and every minute while serving, FastLLM checks whether part of the model's memory has spilled from the GPU into system RAM (this happens when another app uses the GPU, even one started later) and says so. Measurements taken while spilled are not comparable, so a spill makes the benchmark tool (`tools/benchmark.ps1`) refuse or fail the run. The check reads the GPU memory split of the server FastLLM started, as the standard user; if it cannot run (for example on the HIP engine), FastLLM says so once, the benchmark still runs and its result is labelled "GPU memory check unavailable". Serving is never stopped by it. The benchmark comparison tool (`tools/compare_benchmarks.py`) now shows each result's recorded check (ok, unavailable, or not recorded for results from older builds); a missing check never reads as ok, and a result that recorded a spill is refused.
- **Embeddings (optional, off by default; no embedding model is listed yet):** groundwork for a second local server for embeddings (`/v1/embeddings`) beside the model. `fast-llm.ps1 settings -Embeddings on|off` and `-EmbeddingPort <n>` (default 8081) save the choice, and `start -Embeddings on` asks for it once. The embeddings server starts only after the model is Ready, runs on the CPU on its own `127.0.0.1` port, keeps running across a model switch, and a problem with it never stops or changes the model (`status` shows it in its own `sidecars` block with a failure code), except a listener that changes right after a request with the API key was sent: the key may have been seen, so FastLLM stops and asks for a new key, as it does for the model's own port. It is offered only for an installed embedding model that has a measured setup; this release lists neither, so turning it on is refused (`embeddings-no-model`) before anything starts, and every start without it is unchanged.
- **Vision (off by default; every start with it is refused for now):** `fast-llm.ps1 plan` and `start` accept `-Vision on|off` (not saved, not in the window). A vision start would give the model an image projector (`--mmproj`) in place of `--no-mmproj`, and needs a measured setup and an approved projector, none of which is listed yet, so `-Vision on` is refused with a typed reason before anything starts (`vision-not-measured`, `vision-profile-not-measured` or, with every earlier check passed, `vision-evidence-unavailable`: FastLLM cannot yet verify where the projector is loaded). With vision off, the default, every argument, file and status is unchanged and `--no-mmproj` stays.
- **Speculation (off by default; every start with it is refused for now):** `fast-llm.ps1 plan` and `start` accept `-Speculation off|ngram|mtp` (not saved, not in the window, never used by the window, the start at sign-in or the measurement tools). Speculation lets the model draft tokens ahead; with it off every start still passes `--spec-type none`, byte for byte. A start with it needs a measured row for the model, engine and context profile (`ngram`), and for `mtp` also an approved draft file; none is listed yet, so it is refused with a typed reason before anything starts (`speculation-not-measured`, `speculation-profile-not-measured`, `speculation-combination-not-offered` for 2 requests at once or `-Vision on`, and for `mtp` `speculation-evidence-unavailable`, because FastLLM cannot yet prove where the draft model is loaded). `tools/benchmark.ps1` refuses a run started with speculation on.

## 2026.11.12.2 (stable)

- **Stable release:** the same app as 2026.11.12.1 (canary), which passed Bitworks lab testing on the RX 7900 XTX (the HIP default and the Vulkan setup, Thinking off, the local chat page and a different port) and as an update from 2026.10.21.12 with FastLLM's own updater. It includes the changes of 2026.11.12.1 below.
- **No change to what FastLLM runs by default.**

## 2026.11.12.1 (canary)

- **No change to what FastLLM runs by default.** Every new serving setting below is off or at its default, so a start with no new options launches the same server arguments as before.
- **Settable port:** Settings... in the window (and `fast-llm.ps1 settings -Port <n>`) chooses the loopback port. The opt-in background host, the window and the status all use it, Copy API URL copies the running endpoint, and attaching to a background run on a different port is refused. The server stays on 127.0.0.1, and the diagnostic tools still need the default port 8080. The default is 8080.
- **Optional Thinking setting:** Settings... in the window (and `fast-llm.ps1 settings -Thinking auto|off`, or `-Thinking off` on plan, install and start) can turn thinking off, which adds `--reasoning off` to the server arguments. Auto is the default and leaves today's arguments unchanged. Quality with thinking off is not measured by Bitworks, and `tools/benchmark.ps1`, the benchmark report tool, refuses a run started with it off.
- **Optional local chat page:** Settings... in the window (and `fast-llm.ps1 settings -ChatPage on|off`, or `-ChatPage on` on plan, install and start) can turn on the llama.cpp chat page, off by default. It omits only `--no-ui`; the server stays on 127.0.0.1 with `--no-agent`, so there are no built-in tools. An Open chat button opens it while a run with the page is serving. `tools/benchmark.ps1`, the benchmark report tool, refuses a run started with the page on.
- **Free up disk space:** the Downloaded models button in the window (and `fast-llm.ps1 models -Installed`, `-Remove <id>` and `-RemoveQuarantined`) lists the downloaded models with their size and the free disk space, removes one after a confirmation, and removes leftover partial downloads after a second one. A model that is being served, used by a background run or downloaded is refused, and your licence consent records are kept. Until now only the uninstaller removed models.
- **Run log and support bundle:** each server start writes a small log (the newest 20 are kept, each capped at 256 KiB) with the settings, phases, startup and placement numbers, self-test numbers, failure codes and exit code. It never holds prompts, answers, chat text or server output after the server is ready. Open logs in the window opens the folder. Save support bundle... in the window (and `fast-llm.ps1 doctor -SupportBundle <zip> [-ListOnly]`) lists what it will contain, then writes one redacted zip to the place you choose. Nothing is uploaded.
- **Connect an app:** the Connect an app button in the window (and the new `connection` object in `fast-llm.ps1 status`) shows the base URL, the Anthropic base URL, the model name to send and this setup's context limit, each with a Copy button, plus a settings card per client (any OpenAI-compatible app, Open WebUI, Continue, Cline and Roo Code, Claude Code, Codex), each copied from that client's own documentation. When the context is below 32,768 tokens it says plainly that coding agents' longer requests are refused. `/v1/responses` is labelled partial at this engine version. **Check the API formats** (and `fast-llm.ps1 doctor -ApiCheck`) sends one short fixed prompt to the chat, messages and responses endpoints of a Ready server and shows pass or fail; it is never run by start, and keeps no prompt or answer text.
- **4 GB cards get a model:** the preload set's 4 GB tier is now measured on an RX 6400: 3443 MiB free at idle, and 2419 MiB at the conservative budget. FastLLM now plans a model for both budgets:
  - Qwen3.5 4B IQ4_XS needs 3200 MiB free (previously 3400), from its measured peak plus the fit target;
  - Qwen3.5 2B Q6_K, a new catalog entry (Apache-2.0, Unsloth GGUF), needs 2112 MiB free.

  Every other preload tier plans the same models as before. A card with less free VRAM than any model used to need can now plan the 2B.
- **Catalog version 2026.11.08-alpha.1.** A plan saved under an earlier catalog version is re-planned at start.
- **Lab diagnostics stay pinned:** these diagnostics are pinned to the reviewed 2026-08-30 catalog digest, which is kept as a test fixture:
  - Vulkan capability snapshot;
  - GGML Vulkan capability collector;
  - CPU reference lab;
  - backend parity;
  - sampler diagnostic;
  - Vulkan cooperative-matrix screen;
  - Vulkan vidmem trial and benchmark.

  They refuse this catalog until they are re-reviewed. The report comparators still verify 2026-08-30 reports.

## 2026.10.21.12 (stable)

- **Stable release:** the same app as 2026.10.21.11 (canary), which passed Bitworks lab testing on the RX 7900 XT and XTX (the live update and the serving smoke with the HIP default and the Vulkan setup). It includes the changes of 2026.10.21.11 below.
- **No change to what FastLLM runs by default.** The fixes affect the optional ADLX probe component only.

## 2026.10.21.11 (canary)

- **No change to what FastLLM runs by default.** Both changes below affect the optional ADLX probe component only.
- The ADLX probe accepts AMD's driver library when Windows verifies it through the driver catalog (Microsoft-signed) and the file's embedded signer is AMD; previously only the embedded AMD signature was accepted, so the probe failed under some logon types.
- An installed ADLX probe that cannot run no longer stops a benchmark: the result records ADLX as unavailable (probe failed) and is measured without ADLX identity and telemetry. Explicit `-AdlxExecutablePath`/`-AdlxExecutableSha256` still fail closed.

## 2026.10.20.14 (stable)

- **Stable release:** the same app as 2026.10.20.13 (canary), which passed Bitworks lab testing on the RX 7900 XT and XTX (the live update and the serving smoke with the HIP default and the Vulkan setup). It includes the changes of 2026.10.20.12 and 2026.10.20.13 below.
- **No change to what FastLLM runs by default.** The new optional ADLX probe component is installed only after you accept its license, and the other changes affect diagnostic tools only.

## 2026.10.20.13 (canary)

- Stable candidate: the same commit as 2026.10.20.14.
- **Optional ADLX probe component:** FastLLM can now install `bitworks-adlx-probe`, the signed ADLX probe from release `adlx-probe-v3`, after you accept its license (`fast-llm.ps1 components -Install bitworks-adlx-probe`). Its license is not Apache-2.0; see `licenses/adlx-probe/EULA.md`. Nothing installs it by default. When it is installed and verified, `tools/benchmark.ps1` uses it, so benchmark reports carry the card's PCI identity, PCIe link and in-run telemetry. `-NoAdlxProbe` turns that off, and explicit `-AdlxExecutablePath` and `-AdlxExecutableSha256` arguments still win. Components gain a `tool` kind. The measurement methodology and the producer version are unchanged. `NOTICE` and `THIRD_PARTY_NOTICES.md` describe the probe's license.

## 2026.10.20.12 (canary)

- **No change to what FastLLM runs by default.** Both changes below affect diagnostic tools only: the benchmark report and the semantic-smoke check.
- **Benchmark producer vnext.4: served-device cross-check:** the benchmark report's `binding.servingDeviceCrossCheck` compares the PCI address the engine reported using with the bound adapter's D3DKMT address. `agree` means the engine-reported device is the bound adapter; a `mismatch` (or an engine reporting more than one device) makes the binding `ambiguous`. The Vulkan engine reports no address, so the check is `not-available` there. `recipe.adapters[].backend` is the probe backend the planner used to find the card (Vulkan, also on HIP plans); the serving backend is `recipe.backend` and the new top-level `engine.backend` (with `engine.version` and `engine.componentId`). The binding remains a host-level single-AMD-adapter elimination, and `recipeAdapterCrossCheck: agree` on HIP is the planner's view, not the HIP runtime's. The semantic-smoke report now carries `backend`. Measurement methodology is unchanged; vnext.3 numbers remain comparable.
- **Semantic smoke can accept the HIP lane:** the shared semantic-smoke state check can now accept a HIP (ROCm, llama.cpp b11658) serving state when a caller opts in. It checks that the engine version, backend and reported device names belong to the same lane. FastLLM's own semantic smoke and the bench automation opt in. The other diagnostic tools stay Vulkan-only.

## 2026.10.20.11 (stable)

- **First stable release of FastLLM Preview.** FastLLM is still labelled Preview.
- **No app changes:** this is the same app as 2026.10.15.13 (canary), which passed Bitworks lab testing on the RX 7900 XT and XTX.
- **Update channels:** an install follows the channel it was built for unless you change the `updateChannel` setting. The stable channel is offered only stable releases. The canary channel is offered the newest release of either kind, so it is also offered stable releases that are newer than the canary you have.

## 2026.10.20.10 (canary)

- Stable candidate: the same commit as 2026.10.20.11.

## 2026.10.15.13 (canary)

- **Diagnostics shows the whole report:** the Diagnostics button now shows the shortened report that fits the window, instead of a full report that was cut off. If a report is still too long, the window says so and names `fast-llm.ps1 doctor` for the full one.
- **Clearer background status after signing out of Windows:** background mode runs only while you are signed in. After you sign back in, FastLLM now says the last background run ended without Stop, instead of asking you to review it. Starting in the background right after that no longer shows a false "Another background request now owns this installation" notice while the new run loads.
- **"Stopped" stays visible:** after you stop a background run, opening Diagnostics or running a setup check no longer replaces "Stopped. The background run ended."
- **Sizes say MiB:** component sizes and the uninstaller's size prompt are binary megabytes and are now labelled MiB.
- **Device identity records:** a selected-device line where the engine reports an unknown device id is recorded with that reason instead of as malformed, and HIP device lines are recorded too. Neither is ever used to guess which card is in use. A cut or incomplete GGML Vulkan identity record now reports an error instead of looking like no record.

## 2026.10.15.12 (canary)

- **A new start no longer shows the previous run's self-test:** after Stop and a new Start, Install & start or a setup picked from Choose another setup, the notes and the "See results" link from the earlier run are cleared while the new run previews.
- **A stopped background run no longer reads like a problem:** after you stop a background run and reopen FastLLM, it now says there is no background run instead of asking you to review the previous one.
- **The component consent window names the model:** it now says, for example, "Qwen3.8-27B UD-Q4_K_M" instead of the internal setup id.

## 2026.10.15.11 (canary)

The same changes were tagged as 2026.10.15.10, but that version was not published because a release check failed on the build runner.


- **No stale Ready after a restart:** after Stop and a new Start, the window no longer shows the previous run's Ready line, engine line or self-test results while the new server is still loading. They appear once the new run reports them.
- **The uninstaller shows the real size of downloaded data:** large model files were counted by their low 32 bits only, so a 16 GB model showed as a few GB. It also now offers to remove the downloaded engine components (the HIP engine and AMD runtime) together with the models and engines. Settings, consent records and logs are still kept, and the default answer is still No.
- **Clearer messages:**
  - After you stop a background run, the window says "Stopped. The background run ended." instead of asking you to review it. A run that ends or changes without your Stop keeps the cautious message.
  - When FastLLM opens, the status line reads "Not running. Install & start sets up and starts the best setup for your card." instead of telling you to install the driver and runtime first.
  - The empty list of installed components says "No engine components are installed."
- **Corrected setup warnings:** the Vulkan warning no longer says Vulkan is the only enabled engine, and a Bitworks-measured HIP setup is no longer called experimental. Community HIP setups keep that label.
- **The model license review opens without the text selected,** and Enter still cancels.
- **Long status lines are no longer cut off:** they end in an ellipsis and show the full text when you hover over them.

## 2026.10.15.9 (canary)

- **Install & start and Start / download work again from the window:** 2026.10.15.7 shortened the setup check's report, but it was printed as one long line that the window's output capture cut off. It is now printed on short lines.
- **Driver guidance opens again:** it read the full diagnostic report, which is larger than the window's output capture keeps. It now reads the shortened report, which keeps the driver guidance unchanged.

## 2026.10.15.8 (canary)

- **HIP is now the default on the RX 7900 XT and RX 7900 XTX:**
  - Lab results (result pages are linked under 2026.10.15.6 below): at a 512-token prompt, the XT reads 799.1 tok/s against 507.0 tok/s on Vulkan (+57.6%), and the XTX 876.3 against 654.1 (+34%). Generation speed is about the same (XT -1%, XTX +3%). The builds compared are HIP b11658 and Vulkan b10698.
  - FastLLM only makes a HIP setup the default when its measured prompt speed is at least the Vulkan setup's and its generation speed is at least 97% of it. The recipe build checks this.
- **Extra components on first use, about 565 MB (539 MiB) to download and about 2.33 GB (2.17 GiB) on disk once unpacked, decimal units unless noted:**
  - llama.cpp b11658 HIP (about 1.20 GB unpacked) from github.com, and the AMD ROCm 10.0 gfx1100 runtime (about 1.13 GB unpacked) from stable.repo.amd.com.
  - Bitworks hosts neither. Each file is checked against its pinned size and SHA-256.
- **One consent for the components, then the model license:**
  - The window shows **Install engine components** first, with each license link and one tick per component.
  - From the command line: `fast-llm.ps1 install -AcceptLicense`.
- **Optional setting to accept for you:**
  - Window: "Install engine components automatically (accept their licenses for me)", confirmed with "I accept these licenses".
  - Command line: `fast-llm.ps1 settings -ComponentLicenses accept-automatically -AcceptLicense`. Turn it off with `settings -ComponentLicenses ask`.
  - It covers only the licenses (matched by title and host) shown when you turned it on. If a component needs one that is not covered, FastLLM asks again.
- **A visible Vulkan fallback:**
  - If the license is declined, the HIP components are missing or fail their file check (and, in the window, if they cannot be installed), Windows blocks or cannot load the HIP files, the card cannot use HIP, or the HIP server does not start, FastLLM starts the Vulkan setup and says so. `status.json` records it as `fallback`, and the window's status line names the engine ("Running on HIP (AMD ROCm 10.0)" or "Running on Vulkan (fallback: ...)").
  - It never falls back after the server was ready.
  - A declined license is remembered for that setup and not asked again until you choose it under **Choose another setup** (or turn the automatic setting on).
  - An explicit `-Recipe`, or a setup you pick under **Choose another setup**, never falls back.
  - `start` never installs engine components.
- **Also:** new command-line options `start -PlannedRecipe <id>`, and `-UseFallback [-FallbackReason components-declined|components-install-failed]` on `plan`, `install` and `start`, and the `settings` command. The window notice now reads "Preview. Windows + AMD Radeon. Vulkan or HIP engine. Text-only models." The community screening tool reads `gpuVariants` and no longer flags HIP as unshipped on cards with a shipped HIP chain.
- **What has not changed:** Vulkan remains the fallback and the default on other cards, and experimental setups stay behind their switch.

## 2026.10.15.7 (canary)

- **Install & start and Start / download work again from the window:** they no longer stop at "The setup check returned no usable bounded diagnostic." The setup check now asks for a compact report, so it fits well within the size the window reads. Diagnostics still shows the full report.
- **Background hint text:** the hint under the background controls now shows "Install & start" instead of "Install  start".

## 2026.10.15.6 (canary)

- **HIP setups for the RX 7900 XT and RX 7900 XTX are now measured by Bitworks:**
  - [RX 7900 XT result](https://bitworks.io/amd-inference/recipes/rx-7900-xt-20gb-windows-hip-qwen3-8-27b-iq4xs/#lab-observation): 32.3 tok/s generation and 799.0 tok/s prompt, at a 512-token prompt.
  - [RX 7900 XTX result](https://bitworks.io/amd-inference/recipes/rx-7900-xtx-24gb-windows-hip-qwen3-8-27b-q4km/#lab-observation): 33.7 tok/s generation and 876.3 tok/s prompt, at a 512-token prompt.
  - The builds differ: HIP b11658, Vulkan b10698.
- **Where they appear:** under **Choose another setup**, without turning on experimental components.
- **What has not changed:**
  - They are still never picked automatically.
  - They still need each component's license accepted before anything downloads.
  - The default Vulkan setup is unchanged.

## 2026.10.15.5 (canary)

- **HIP setups (experimental, off by default):**
  - On the RX 7900 XT and RX 7900 XTX, FastLLM can run llama.cpp's HIP build (b11658) with AMD's ROCm 10.0 runtime, as an alternative to the default Vulkan setup.
  - FastLLM downloads the HIP build from llama.cpp's GitHub releases, and AMD's runtime from AMD's own repository, straight to your PC. Bitworks hosts none of these files.
  - Each file is checked against its pinned size and SHA-256 before use.
- **License acceptance:**
  - Before anything downloads, FastLLM lists each component with a link to its license and asks you to accept each one.
  - Declining downloads nothing.
- **How to choose one:**
  - HIP setups are never picked automatically.
  - Turn on "Experimental community components" in settings and choose one under **Choose another setup**.
  - From the command line: `fast-llm.ps1 components -Install llama.cpp-hip-b11658 -AcceptLicense`, then `start -Recipe <id> -AcceptExperimental`.
  - Bitworks has not yet measured these setups on these cards.
- **If Windows blocks a file:** the AMD runtime files are not code-signed. If Windows blocks them (for example Smart App Control), FastLLM stops and says so. It never switches to Vulkan on its own.
- No change to the default Vulkan setup.

## 2026.10.15.4 (canary)

- **Components, experimental and off by default:**
  - FastLLM can install other engine builds side by side, under its own `components` folder.
  - Each component is downloaded only from its listed official source, and checked against its pinned size, SHA-256 and per-file list before use.
  - From the command line: `fast-llm.ps1 components -List`, `components -Install <id>` and `components -Remove <id>`.
  - The FastLLM window lists installed components with their disk use and a Remove button.
- **Experimental community recipes:**
  - They stay hidden unless you turn on "Experimental community components" in settings.
  - They are never picked automatically.
  - From the command line they need `-AcceptExperimental`.
  - This release ships none.
- No change to the default setup for the RX 7900 XT or RX 7900 XTX.

## 2026.10.15.3 (canary)

- Documentation: this changelog. No product change since 2026.10.15.2. This release also exercises the in-app update path from 2026.10.15.2.

## 2026.10.15.2 (canary)

- **In-app updates:**
  - FastLLM checks for a newer release at most once a day with a single request to the GitHub releases API; you can turn this off in settings.
  - A banner offers the update. FastLLM installs it only after you confirm, and only if it is signed by Bitworks LLC, carries the expected version, and matches the published `SHA256SUMS`.
  - From the command line: `fast-llm.ps1 update-check` and `fast-llm.ps1 update`.
- **Install integrity:** `fast-llm.ps1 doctor` and the first launch of each version verify the installed files against the signed catalog.
- **Documentation:** a public README and security policy for the Preview release.

## 2026.10.15.1 (canary)

- **Best setup per card.** FastLLM identifies the card and picks the setup Bitworks measured on it, linking to the result page: RX 7900 XT (IQ4_XS, 16K context) and RX 7900 XTX (Q4_K_M, 32K context). Other cards get an estimated setup.
- **Self-test.** A short self-test runs before FastLLM reports ready. Results stay on your PC.
- **Resizable BAR.** On by default as Auto: FastLLM applies a workaround when Resizable BAR appears to be off, and tells you how to turn it on.
- **Fix:** the Start Menu launcher now works on PCs with Windows' default PowerShell script policy.

## 2026.10.14.2 (canary)

- First signed Preview release.
- **Known issue (fixed in 2026.10.15.1):** on PCs with Windows' default PowerShell script policy, the Start Menu launcher did not start FastLLM.

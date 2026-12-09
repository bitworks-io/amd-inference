# FastLLM for AMD Radeon (Preview)

> **Preview.** FastLLM is in public preview for Windows PCs with AMD Radeon graphics. Releases are signed by Bitworks LLC.
> Licensed under the Apache License 2.0 (see `LICENSE`).

FastLLM is Bitworks' integration and configuration package for running a local, OpenAI-compatible model server on an AMD Radeon card. It is not a new inference engine: it uses pinned llama.cpp binaries (Vulkan, and HIP on the RX 7900 XT and XTX) and existing model files, and keeps model provenance and upstream licenses visible.

## What it does

FastLLM looks at your card each time it starts, then picks a model and settings that fit. Every choice carries a label that says how much evidence stands behind it:

- **Measured by Bitworks on this card**
- **Community recipe, reproduced by Bitworks**
- **Experimental community recipe, not reproduced by Bitworks**
- **Estimated for your card**
- **Chosen by you**

Measured recipes link to Bitworks results pages. Those pages are lab observations (not fully qualified): see for example the [RX 7900 XT recipe](https://bitworks.io/amd-inference/recipes/rx-7900-xt-20gb-windows-qwen3-8-27b-iq4xs/#lab-observation). Their class is "Bitworks lab observation (not fully qualified)". Four measured setups exist so far (Vulkan and HIP on each of the RX 7900 XT and XTX). Estimates for other cards are estimates, not promises about fit, answer quality or speed.

More about the project and its recipes: [Bitworks AMD inference](https://bitworks.io/amd-inference/).

## Requirements

- Windows 10 or 11, x64.
- An AMD Radeon GPU with a working Vulkan driver.
- Vulkan is the engine on other cards and the fallback on the RX 7900 XT and XTX, where HIP (AMD ROCm) is the default. HIP needs extra components (about 565 MB to download, about 2.33 GB on disk), installed after you accept their licenses; if they are not installed or HIP cannot run, FastLLM starts the Vulkan setup and says so.
- Text-only models.
- A standard user account. No administrator rights are needed.

## Install

1. Open the [Releases page](https://github.com/bitworks-io/amd-inference/releases).
2. Download `FastLLM-Setup-<version>.exe` from the newest release.
3. Run it. The installer is per-user and needs no administrator rights. The publisher is Bitworks LLC.

If Windows SmartScreen shows a warning, choose "More info → Run anyway" after checking the publisher (see the next section).

## Verify a download

Each release publishes `SHA256SUMS`, `fastllm-<version>.zip`, an `.offer.json`, a `.signing-report.json`, the SBOM (`.cdx.json`) and `THIRD_PARTY_NOTICES.md`.

Compare the installer's hash with the `SHA256SUMS` entry:

```powershell
(Get-FileHash .\FastLLM-Setup-<version>.exe -Algorithm SHA256).Hash
```

Check the signature, and confirm the publisher is `O=Bitworks LLC`:

```powershell
Get-AuthenticodeSignature .\FastLLM-Setup-<version>.exe | Format-List Status, SignerCertificate
```

The exact certificate pins are described in [SECURITY.md](SECURITY.md). To check an existing install, run `fast-llm.ps1 doctor`; it reports `installIntegrity`.

## Match the bench

`fast-llm.ps1 match` runs the pinned speed test on your PC and prints one copyable line, or refuses with "NOT COMPARABLE" instead of printing a misleading number. It needs the model and engine already installed (run `install` first), starts and stops its own server, and changes none of your settings. The test, the line format and the exit codes are in [docs/BENCHMARK-METHODOLOGY.md](docs/BENCHMARK-METHODOLOGY.md).

## Updates

FastLLM checks for a newer release at most once a day, with a single unauthenticated request to the GitHub API. You can turn this off in settings (`updateCheck`). The release channel is the `updateChannel` setting; pre-releases are offered only on the canary channel.

Nothing installs without a click. `fast-llm.ps1 update-check` shows what is available and `fast-llm.ps1 update` installs it after your confirmation. Every update is verified before it runs; see "Update security" in [SECURITY.md](SECURITY.md). `fast-llm.ps1 update -Previous` (or the window's Reinstall previous version button) goes back one version after a confirmation naming both versions, when it is safe to; it is never automatic.

## Privacy

- No telemetry.
- The server listens on 127.0.0.1 only.
- Self-test results stay on your PC (`selftest.json`).

## Resizable BAR

FastLLM checks Resizable BAR (Smart Access Memory) at each start and works around it being off. The setting is Auto by default (`-VulkanBarMitigation auto`): the workaround applies only when the check confidently finds Resizable BAR off, and `-VulkanBarMitigation off` turns it off. See [docs/RESIZABLE-BAR.md](docs/RESIZABLE-BAR.md) for what it does and how to turn it on.

## Use the API

FastLLM serves an OpenAI-compatible API on this computer only. The **Connect an app** button in the window shows the values below for your running setup, with a Copy button for each, plus a ready-to-paste settings card for each client. `fast-llm.ps1 status` prints the same facts in its `connection` object.

- **Base URL:** `http://127.0.0.1:8080/v1`. If you changed the port (see Port), use that port. For Claude Code, the Anthropic base URL is the same address without `/v1`.
- **Model name:** the name FastLLM serves for the running setup. Send exactly that name; `GET /v1/models` lists it, and `fast-llm.ps1 status` shows it as `connection.modelName`.
- **Context limit:** this setup's context in tokens, shown as `connection.contextTokens` and in the Connect an app window. Requests longer than the limit are refused with an error.
- **API key:** by default FastLLM sets none, so any key string works (this is FastLLM's own fact, not something a client's documentation says); use any text where an app asks for one. If you turn the optional API key on (see API key below), every request needs that key, and the Connect an app window shows where each client takes it.

**Short contexts and coding agents.** When FastLLM is not running or the context limit is not known, the window shows: "FastLLM is not running, so the context limit is not known yet. Coding agents often send requests longer than 32,768 tokens; check the limit after FastLLM starts." When the context limit is below 32,768 tokens, the window shows: "This setup's context is <n> tokens. Coding agents such as Claude Code, Codex, Cline and Roo Code often send longer requests; those requests are refused with an error." A request and its answer together must fit within the limit; anything longer is refused.

Endpoints on the base URL:

| Path | What it is |
| --- | --- |
| `/v1/chat/completions` | OpenAI-compatible chat |
| `/v1/completions` | OpenAI-compatible text completion |
| `/v1/models` | model list |
| `/v1/messages` | Anthropic-compatible |
| `/v1/responses` | partial at this engine version |

One short example per client type. Each client's own documentation is linked from its card in the window; FastLLM makes no claim about how well a client behaves with a local model.

```
# Any OpenAI-compatible app: Base URL http://127.0.0.1:8080/v1, Model <the model name>, API key: any text.
curl http://127.0.0.1:8080/v1/chat/completions -H "Content-Type: application/json" -d '{"model":"<the model name>","messages":[{"role":"user","content":"Hello"}],"max_tokens":16}'
```

```
# Anthropic-format client: send to /v1/messages. For Claude Code the documented settings are:
$env:ANTHROPIC_BASE_URL = "http://127.0.0.1:8080"
$env:ANTHROPIC_AUTH_TOKEN = "any-text"
# Claude Code is designed for Anthropic's Claude models; results with a local model may vary.
```

```
# Responses-format client (for example Codex), in config.toml. /v1/responses: partial at this engine version.
# The provider block follows the Codex documentation's local example (base_url ends in /v1 there too, with no key setting).
# wire_api = "responses" is the setting the documentation's proxy and Azure examples use; FastLLM's own fact: it serves the Responses API at /v1/responses.
# FastLLM's own fact: it needs no key, so this card sets none.
model = "<the model name>"
model_provider = "fastllm"

[model_providers.fastllm]
name = "FastLLM"
base_url = "http://127.0.0.1:8080/v1"
wire_api = "responses"
```

**Check the API formats.** **Check the API formats** in the Connect an app window (or `fast-llm.ps1 doctor -ApiCheck`) sends one short fixed prompt to `/v1/chat/completions`, `/v1/messages` and `/v1/responses` of the running server and prints a pass or fail for each, with the HTTP status, token counts and time. It needs a Ready server, never runs on its own, and keeps no prompt or answer text; the run log records only the numbers and verdicts.

## Port

The server listens on port 8080 by default. To change it, use Settings... in the window, or run `fast-llm.ps1 settings -Port <n>` (1024 to 65535); the change applies at the next start. The server always stays on 127.0.0.1, whatever the port. The diagnostic tools (semantic smoke, the concurrency benchmark, backend parity, the driver-module collector and the coopmat screen) need the default port 8080.

## Thinking

Thinking is Auto by default, and Auto leaves the server arguments exactly as they were. Settings... in the window (or `fast-llm.ps1 settings -Thinking off`) can turn it off. The choice reads "Off: faster answers. Quality with thinking off is not measured by Bitworks." and adds `--reasoning off` to the server arguments; the change applies at the next start. `tools/benchmark.ps1`, the benchmark report tool, refuses a run started with thinking off, so set Thinking to Auto, start again, then benchmark. Each request can also ask for this itself, whatever the setting: send `reasoning_effort` or `chat_template_kwargs: {"enable_thinking": false}` in the request body.

## Local chat page

The local chat page is off by default, and FastLLM stays API-first. Settings... in the window (or `fast-llm.ps1 settings -ChatPage on`) can turn it on; the change applies at the next start, and an Open chat button then opens it in your browser while the run is serving. Turning it on omits only the `--no-ui` server argument: the page runs on 127.0.0.1 only, with the same port as the API, and has no built-in tools (`--no-agent` stays). Chats are kept by your browser, not by FastLLM. If the chat page still appears after you turn it off, clear the browser's site data for 127.0.0.1:<port>. `tools/benchmark.ps1`, the benchmark report tool, refuses a run started with the page on, so turn it off, start again, then benchmark.

Stop the model when idle is off (Never) by default. Settings... in the window (or `fast-llm.ps1 settings -IdleStopMinutes 15`, `30` or `60`; `0` is Never) can stop the model after that many minutes without requests, which frees its GPU memory. The server arguments are the same either way. The window and the CLI then say "Stopped after N min idle to free GPU memory. Apps get no answer until you start FastLLM again." and nothing answers on the port until you start again. A request that arrives in the second before the stop gets a dropped connection. `start -IdleStopMinutes <n>` sets it for that run only. The benchmark report tool refuses a run started with it on.

## API key (optional)

The API key is off by default. With it on, the server answers only requests that carry the key (`Authorization: Bearer <key>`); `/health` stays open. It keeps out web pages that reach 127.0.0.1 and other Windows accounts on the same PC. It does not stop a program that runs as your own Windows user, and it adds no encryption.

- **Turn it on or off:** tick **Require an API key** in Settings... in the window, or run `fast-llm.ps1 settings -ApiKey on` (or `off`). Turning it on creates a key if there is none. The change applies at the next start.
- **See or copy the key:** the Connect an app window shows `API key: ********` with **Show** and **Copy**; each client card shows `<your FastLLM key>` where the key goes, and the card's Copy button puts the real key in. `fast-llm.ps1 settings -ApiKey show` prints the key, and only that command does.
- **A new key:** **Create a new key...** in Settings, or `fast-llm.ps1 settings -ApiKey rotate`. The new key applies at the next start; from then on the old key stops working and your apps need the new one. Until you restart, the window says "restart to use the new key".
- **Where the key lives:** `settings.json` holds only `"apiKey": "on"` or `"apiKey": "off"`. The key is kept in `api-key.dat` in the install folder, protected for your Windows user (DPAPI). The server gets it through its environment, never on its command line, so `status`, the run log and the support bundle cannot contain it. `status` shows `apiKey: "on"` and a short key id (`apiKeyId`).
- **FastLLM proves it:** after the server is healthy, FastLLM sends one request without the key (it must be refused with 401) and one with it (it must be answered). Only then does anything say the key is on. If the server does not enforce the key, FastLLM stops it (`api-key-not-enforced`).
- **It fails closed:** if the key is on but the stored key cannot be read (for example after a moved profile or a restored backup), FastLLM does not start (`api-key-unavailable`) and never starts without the key. Nothing creates a key behind your back: use Create a new key. The same holds when a key is stored and `settings.json` does not say whether to use it - it has no `apiKey` value, cannot be read, or was deleted (`api-key-setting-unreadable`): FastLLM does not guess. Choose with `fast-llm.ps1 settings -ApiKey on` or `-ApiKey off`, or tick or clear **Require an API key** in Settings. An installation that never had a key is not affected: with no key stored, no setting means off.
- **When FastLLM is not running:** the key protects the server only while it runs. While FastLLM is stopped (also after the idle stop), another program on the PC, including one under another Windows account, can listen on the same port, and an app that keeps calling that port then sends its key to that program. FastLLM checks the listener for its own requests (and stops with `api-key-listener-changed` if it changed right after one), but it cannot do that for your apps. If that may have happened, create a new key; the old one stops working at the next start.
- **Copying the key:** Copy keeps the key out of the Windows clipboard history and the cloud clipboard. It stays on the clipboard until you copy something else, so you can paste it later.
- **The local chat page:** with the chat page on, the page itself still opens without the key (the server serves its files to anyone on this PC, by upstream design) and asks for the key in its own settings. FastLLM never puts the key in an address.
- **Not for benchmarks:** `tools/benchmark.ps1` and the diagnostic tools send no key, and the benchmark report tool refuses a run started with the key on.

## Switching models from the window

Switching models while FastLLM runs is off by default. To use it, tick **Allow switching models while FastLLM runs** in Settings...; it applies from the next start (a run that is already going keeps the setting it started with, and the **Switch model...** button says so). With it on, **Switch model...** opens a list of every model with an answer for each one: it is the one running, it fits, it does not fit, it is not installed, FastLLM refuses it (for example the license is not accepted on this PC, or the file is damaged), or FastLLM cannot tell yet and checks when it switches. Only models that fit, or that FastLLM checks at the switch, can be picked. Switching never goes to an experimental model (start it from the command line instead). The list never downloads or installs anything.

"Fits" is an estimate. FastLLM works it out from the free GPU memory measured before the current model was loaded, because while a model is loaded its memory is not free and adding it back would be a guess. When you pick a model, FastLLM finishes the requests in progress, stops the current model and starts the new one with the same checks as any start, with a fresh look at the free memory. If the new model cannot start, the previous model is started again once. Stop always wins, also while a switch is under way. If requests are still in progress after a minute the switch is refused and you can try again. The window shows the outcome of the switch under the status line.

## Logs and support bundle

Each server start writes a small log to `state\logs\run-<time>-<id>.jsonl` under the install folder. FastLLM keeps the newest 20 logs, each at most 256 KiB. **Open logs** in the window opens the folder.

What a log keeps: the model, recipe, engine version, context size, port, thinking and chat page settings of the run; the phases (preparing, loading, checking, ready, stopped, failed); the parsed startup and GPU placement numbers (layer counts, device names, buffer sizes in MiB); the self-test verdict, speeds and timings; failure codes; and the exit code. For a failure before the API checks start, the error message is kept as well. After that only a fixed sentence and the failure code are kept.

What is never kept: prompts, answers, chat text, the self-test text, request or response bodies, or anything the server prints after it is ready. FastLLM does not pass llama-server a log file, and the server's output is discarded once it is ready.

**Save support bundle...** in the window (or `fast-llm.ps1 doctor -SupportBundle <new-file>.zip`) writes one zip you can attach to a support request: the diagnostics report, the newest 5 run logs, a few settings (no licence titles or hosts), the installed components and the version. The window first lists every file and how many identifying items (user name, computer name, profile folder, Windows SIDs, MAC addresses, device instance ids) were replaced with placeholders, then asks where to save it. `-ListOnly` prints that list and writes nothing. The bundle is capped at 8 MiB, is never written over an existing file, and is saved only where you choose: FastLLM does not upload it or send it anywhere.

## Free up disk space

Downloaded models are about 1.6 to 29 GB each. The Downloaded models button in the window lists them with their size and the free disk space; Remove asks first (the answer defaults to No) and deletes only that model, which you can download again later. Your licence consent records are kept, so a model you download again does not ask again. A model that FastLLM is serving, that a background run uses, or that is being downloaded cannot be removed; the window says so and removes nothing. The Remove leftover partial downloads button is enabled only when interrupted downloads and files that failed their check are left in the models folder, and asks a second time.

From a command line:

- `fast-llm.ps1 models -Installed` lists the downloaded models, the leftover files and the free disk space (add `-AsJson` for the rows).
- `fast-llm.ps1 models -Remove <model id>` shows what it removes and asks. Add `-Yes` to skip the question (a script has to).
- `fast-llm.ps1 models -RemoveQuarantined -Yes` deletes the leftover partial downloads it lists; without `-Yes` it only lists them and stops.

`-Remove` and `-RemoveQuarantined` take the same lock as an install or a start, so they stop with `operation-in-progress` while one is running (`-Installed` takes no lock).

## Uninstall

Use Windows Settings, Apps, FastLLM. Downloaded models and engines are kept unless you choose to delete them when asked.

## Optional ADLX probe

An optional component adds the card's PCI identity, PCIe link and in-run telemetry to benchmark reports. It is available from release `adlx-probe-v3`; install it with `fast-llm.ps1 components -Install bitworks-adlx-probe`, which asks you to accept its license. It is not Apache-2.0 (see `licenses/adlx-probe/EULA.md`) and is not installed by default. `tools/benchmark.ps1` uses it when it is installed and verified; `-NoAdlxProbe` turns that off.

## Building from source and tests

Release builds, signing and verification are in `release/` and `.github/workflows/`. Read the [benchmark methodology](docs/BENCHMARK-METHODOLOGY.md) and the [lab guide](docs/PUBLIC-LAB-GUIDE.md) for the measurement tools.

Run the portable Python tests:

```sh
python3 -m unittest discover -s tests
```

PowerShell suites run in CI on Windows. A passing mock test is not a physical AMD result.

## License

Apache-2.0; see `LICENSE`. Upstream engines and models keep their own terms: see `NOTICE` and `THIRD_PARTY_NOTICES.md`.

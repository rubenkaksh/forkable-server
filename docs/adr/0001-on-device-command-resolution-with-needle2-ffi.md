# ADR-0001: On-device command resolution with Needle 2 over hand-rolled Dart FFI

**Status:** Accepted
**Date:** 2026-09-24
**Deciders:** rubenk

## Context

The todos app (Flutter + Serverpod) gets a chat-style command bar: the user types free text
("tick off groceries") and the app runs the matching action. This is Layer A of the SLM
action-mapping idea (`learn/slm-action-mapping-handoff.md`). Layer B, which logs intent events to
the backend to inform UX, is deferred to a later ADR.

Forces:
- **Goal:** portfolio demo / POC. The story is "a tiny model, on-device, private", so the choice
  of model matters as much as whether the feature works.
- **Platforms:** iOS on a real device, plus macOS desktop. No Android and no web.
- **Vocabulary:** the existing three server operations only (add, complete, list).
- **Raw text never leaves the device.**

The source blueprint recommended the `cactus` Flutter plugin. Checked on 2026-09-24: `cactus`
v1.3.0 was published about 9 months ago, predates Needle 2 (Aug 2026), and its docs never mention
Needle. Needle 2 itself ships as a C library (`needle.h` + `libneedle.a`, with the model weights
embedded), plus a CLI, Python and WASM. There is no Dart or Swift wrapper.

## Decision

Link Needle 2's static library into the iOS and macOS Runners and call it from Dart through a
hand-written FFI binding (four functions: `needle_load`, `needle_init`, `needle_complete`,
`needle_reset`). The libraries are pinned to Hugging Face revision `32e9e3a` with sha256 checks,
fetched by `server_base_flutter/tool/fetch_needle.sh` and gitignored. Inference runs in a
background isolate, and calls are serialized because the C API owns one process-global
conversation.

The model only proposes a command. Dart decides what runs:
- Exactly one valid call, resolved to exactly one open todo → run it.
- Ambiguous (several matching todos, or several calls) → ask back with choice chips.
- Empty input, no call, no match, or an engine error/timeout → "didn't understand". No retry.
- Needle's `confidence` field is **not** used for any decision (see Evidence).

## Options Considered

### Option A: Needle 2 via hand-rolled Dart FFI (chosen)
| Dimension | Assessment |
|---|---|
| Complexity | Medium: xcconfig linking, FFI, isolate. All proven by a spike before the plan. |
| Cost | Free, Apache-licensed weights. 13.5 MB per platform library. |
| Footprint | 22–28 MB RAM, 70–120 ms cold-process, ~30 ms warm |
| Team familiarity | Dart FFI is new to the project. The API surface is 4 functions. |

**Pros:** it is the actual 14 MB-model story; no plugin to trust; grammar-constrained tool calls.
**Cons:** Apple-silicon only; libs are built for macOS 26 / iOS 26.5 (linker warnings on older targets);
native build config to maintain; a young vendor (Cactus, YC S25).

### Option B: `cactus` Flutter plugin with a supported model (e.g. Qwen3-0.6B)
| Dimension | Assessment |
|---|---|
| Complexity | Low: plugin API with built-in tool calling |
| Cost | Model download of hundreds of MB |
| Footprint | ~30× the model size |
| Team familiarity | Plugin API, but the package is stale (9 months) |

**Pros:** least native work. **Cons:** not Needle, so the demo loses its point; stale package.

### Option C: Both behind one interface
**Pros:** a vendor-risk hedge. **Cons:** roughly twice the Layer A work for a POC. The resolver
interface (`IntentModel`) keeps this possible later without building it now.

## Evidence (spike, 2026-09-24, macOS 15.6, Apple silicon)

- `needle test`: 377/377 conformance checks pass.
- The final tool set (`learn/needle-tools-baseline.json`) gets **14/15** representative phrasings
  right. The miss ("cross off call mom") returns two calls, which becomes an ask-back.
- Tool descriptions that include example phrasings lifted accuracy from ~9/15 to 14/15. A system
  prompt added nothing. The `list_todos` enum filter was ignored (always "all"), so it was dropped.
- `confidence` is uncalibrated: correct answers scored as low as 0.002, and "no call" answers
  scored 0.99.
- An empty input produces a hallucinated `list_todos` call, so it must be caught before the model.
- Dart FFI from `Isolate.run` works. Native state persists across isolates. Calling
  reset + init per call gives the same deterministic output as the CLI.
- macOS debug and iOS simulator builds export `needle_*` when linked with `-force_load … -lc++`.

## Trade-off Analysis

The deciding factor is that the portfolio claim needs to be true. A 14 MB model resolving
commands in ~30 ms with no network is the demo, and Option B cannot make that claim. Option A's
risks (native linking, vendor maturity) were retired or bounded by the spike: linking is proven on
both platforms, and the `IntentModel` interface limits the cost of a vendor swap to one class.

## Consequences

- **Easier:** swapping in Needle 3 or another engine means changing one class. Tool descriptions
  are versioned in Dart next to the command types, and an eval test (real engine, 15 phrasings)
  guards them.
- **Harder:** a fresh clone needs `tool/fetch_needle.sh` before a native build. Intel Macs and
  Android get no on-device model, so the command bar reports "unavailable".
- **Revisit:** iOS 26.5+ minimum implied by the library build; Needle 3; Layer B event schema and
  consent (next ADR); whether `confidence` becomes useful in a later model version.

## Action Items

1. [x] Link the static libs and add the FFI bindings (commit `70b391c`)
2. [ ] Implement the plan: `docs/superpowers/plans/2026-09-24-needle-layer-a.md`
3. [ ] Real-device pass on iPhone: latency and RAM, 20–30 phrasings per action
4. [ ] ADR-0002: Layer B intent-event schema, trigger and consent

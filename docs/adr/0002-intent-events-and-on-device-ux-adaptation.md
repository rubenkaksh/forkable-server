# ADR-0002: Intent events and on-device UX adaptation (Layer B)

**Status:** Accepted (2026-10-04, rubenk, as written)
**Date:** 2026-09-24
**Deciders:** rubenk

## Context

Layer A (ADR-0001) turns free text into add / complete / list on-device. Layer B is the point of the
project: the app learns where each user wants to land and simplifies the UX to get them there.
Decisions from the 2026-09-24 questionnaire (`learn/slm-decisions.md`, rounds 5–6):

- **Event-driven.** Every action emits an event: typed commands, ask-back picks and cancels,
  didn't-understand, and taps. Counts over events decide the adaptation.
- **Structured payload only.** Raw typed text never leaves the device.
- **Consent:** opt-in toggle, off by default.
- **v1 learning = automated UI adaptation.** The handoff had put this at v2+; the user moved it into v1.
- **Counting is on-device first, per user.** The server receives events only when the user opts in.
- **Adaptations:** suggested command chips, list reordering, promoting the input mode, and recurring
  todo prompts.
- **Transport:** append-only table plus batched upload.

The central tension: consent is off by default, yet adaptation must work for everyone. That forces
the counts to live on the device, with the server as an optional, aggregate-only sink.

## Decision

```
 CommandBar ─┐                         ┌─▶ LocalEventStore (SQLite, append-only) ─▶ counts ─▶ AdaptationEngine ─▶ UI
 TodosScreen ├─▶ IntentEventBus (Stream)┤
   (taps)   ─┘                         └─▶ UploadQueue ──(consent on)──▶ Serverpod intentEvents.upload ─▶ intent_events (Postgres)
```

1. **One event type, one bus.** `IntentEvent { clientEventId (uuid), occurredAt, source: typed | tap,
   outcome: run | askBack | askBackPicked | askBackCancelled | notUnderstood, action: add | complete | list | null,
   todoId (local only), confidence?, latencyMs?, toolSchemaVersion, appVersion }`. Producers publish to
   an in-app `IntentEventBus`, and consumers subscribe. No producer knows about storage or upload.
2. **The local store is the source of truth.** An append-only SQLite table on the device. Counts are
   queries over it. It is written regardless of consent, because it never leaves the device.
3. **The adaptation engine is pure functions over counts**, producing an `AdaptationState`:
   - *Suggested chips:* the top-N (action, todo) pairs by recent frequency, shown above the command bar.
   - *List order:* open todos sorted by how soon, historically, the user completes similar items.
     Stable tie-break by `createdAt`.
   - *Input mode:* if typed events make up ≥ 60% of recent actions, focus the command bar on open.
   - *Recurring prompts:* a title added ≥ 3 times over 30 days is offered back after it's completed.
   - **Cold-start guard:** no adaptation until there are ≥ 10 events. Changes use hysteresis, so the
     UI doesn't reshuffle on every tap.
4. **Upload happens only while consent is on.** It is batched (on a size or time threshold, or on
   app pause) and idempotent on `(userId, clientEventId)`. The server payload **drops `todoId` and
   anything textual**, and keeps action, outcome, source, timing and versions. Turning consent off
   stops the queue and discards un-sent events.
5. **Server:** an `IntentEvent` Serverpod model (table `intent_events`), an `intentEvents.upload(List<…>)`
   endpoint behind auth, following the existing Endpoint/Service/Repository template. Aggregates
   are SQL views, for cross-user reports only. They never drive an individual user's UI.

## Options Considered

### Counting location
| Option | Verdict |
|---|---|
| **On-device first, server opt-in** | **Chosen.** Adaptation works for all users. The privacy claim stays true. |
| Server only | Users who haven't opted in never adapt, which is most users given the default-off consent. |
| Server with consent on by default | Contradicts the structured-only, private pitch. |

### Transport
| Option | Verdict |
|---|---|
| **Append-only table + batch upload** | **Chosen.** Fits the template. Offline-tolerant. No broker. |
| Serverpod streams | Live, but offline still needs a buffer. More moving parts. |
| Broker (Redis/Kafka) | Right at scale, overkill for a POC. |

### Local store
| Option | Verdict |
|---|---|
| **SQLite via `drift`** (proposed) | Typed queries for counts, well maintained, mirrors the server's SQL. |
| `floor` | Considered for animated_forms (queue card T19). Its maintenance status is unverified. |
| JSON file / shared_preferences | Fine for counters, poor for windowed queries ("last 30 days"). |

## Consequences

- **Easier:** every future signal is just another event type. Adaptation rules are pure functions,
  so they're unit-testable from fixture event lists. The server gains cross-user insight without
  holding any text.
- **Harder:** the UI changes by itself, so every adaptation needs a cold-start guard, hysteresis
  and a stable order, or the app feels erratic. Two stores (local and server) with different
  payloads have to stay versioned.
- **Revisit:** a "delete my uploaded data" endpoint (consent withdrawal); whether global aggregates
  should seed new users' defaults (the "blended" option, rejected for v1); retention on both stores.

## Action Items

1. [ ] Layer B plan, sliced as vertical tracer bullets:
   (a) event model + bus + local store + emit from CommandBar and taps;
   (b) adaptation engine + suggested chips;
   (c) list order + input mode + recurring prompts;
   (d) consent toggle + upload queue + Serverpod model/endpoint/migration + SQL views.
2. [ ] Execute plan code against real data before dispatch (Rule 3). Verify `drift` on iOS and macOS.
3. [ ] Live check of Layer A in the running app (blocks nothing here, but should happen first).

# SMS Detection Pipeline — Rebuild Handoff

**Session date:** 3 December 2026
**Device tested on:** Samsung SM-M356B (Galaxy M35), Android 17 / API 37, One UI 9.0
**Branch:** `main` (all changes uncommitted at time of writing — see "Current state")

---

## 1. What was asked

The app flagged almost any SMS as a scam and pushed the elder's risk score up.
The ask: rebuild SMS detection to Truecaller's standard, after studying how
Truecaller actually works.

---

## 2. Research: how Truecaller actually does it

From press coverage and Truecaller's own ML Engineer job posting (no official
engineering blog on the internals exists):

1. **Multi-class categorisation, not binary scam detection.** Smart SMS sorts
   into buckets (personal / important / others / spam). Bank and payment
   notifications go to "Important" — they are *categorised*, not flagged.
   The question is never "is this a scam?", it is "what kind of message is this?"
2. **Sender identity is the primary trust signal.** Message IDs, green tick,
   verified business, government directory. Content is secondary.
   In India this works structurally: all legitimate commercial SMS is routed
   through TRAI's DLT registry with a registered 6-character header
   (`VM-HDFCBK-S`; since May 2025 an operator prefix, entity name, and a
   category suffix `-P`/`-S`/`-T`/`-G`). A business *cannot legally* send
   commercial SMS from a 10-digit mobile, so a "bank" message from one is a
   spoof by construction.
3. **Fraud protection is separate from spam filtering** and leans on community
   reports, not keyword lists.
4. Processing is on-device for privacy.

---

## 3. Measured baseline (the actual problem)

A 65-sample labelled corpus of realistic Indian SMS was built, then the legacy
pipeline (`_isOtpOrCode` pre-filter + `SmsClassifier`) was measured on it:

```
LEGACY:  precision 73.7%   recall 70.0%   false-positive rate 11.1%
         5 of 45 legitimate messages inflated the risk score
```

False positives included: housing-society maintenance dues → `electricity_scam`
score 55; regional gas bill → score 60 HIGH; kirana shop order → score 80 HIGH;
coaching-class advert → score 50.

**Root cause:** the engine scored *atmosphere*, not mechanism. `+8` for "Dear
Customer", `+10` for ALL CAPS, `+25` for any unrecognised link, `+15` for a
random mobile sender. All of these appear in ordinary legitimate Indian SMS, so
the score crept upward on bills and promos until it crossed the threshold.

Two more legacy defects found and proven with tests:

- **The OTP pre-filter discarded real fraud.** Anything containing
  `otp|code|verification|pin|password` plus 4+ digits was dropped *before
  classification*. Measured: KYC-phishing (classifier would have said score 100
  HIGH) and UPI-PIN fraud (score 100) never reached the classifier at all.
- **Sender whitelist was trivially bypassable.** `_isDltWhitelistedSender` used
  `senderUpper.contains(suffix)`. `"VI"` is whitelisted, so `VM-VISCAM` returned
  SAFE score 0. Also `suffix.startsWith(known.substring(0,3))` let
  `VM-SBIFAKE` through.

---

## 4. What was built

### New engine: `lib/services/sms_intelligence/`

Five files. It asks three separate questions in order instead of one.

| File | Role |
|---|---|
| `sms_verdict.dart` | Result types: `SenderClass`, `SmsCategory`, `FraudMechanism`, `SmsAction`, `SmsVerdict` |
| `sender_identity.dart` | **Stage 0** — DLT header parsing, **exact** entity matching, 8 sender classes |
| `url_intel.dart` | URL extraction, registrable-domain parsing, brand-lookalike and hostile-TLD detection |
| `fraud_mechanisms.dart` | **Stage 2** — the 6 mechanism detectors (the core) |
| `message_category.dart` | **Stage 1** — 8-way categorisation |
| `sms_intelligence.dart` | Orchestrator + **Stage 3** decision matrix |

### The six fraud mechanisms

Fraud requires a concrete way to be harmed. Nothing accumulates — each
mechanism either fires or does not.

| | Mechanism | Severity |
|---|---|---|
| M1 | `credentialHarvest` — asks for OTP/PIN/CVV/Aadhaar/PAN | primary |
| M2 | `paymentInducement` — demands money without commercial authority | primary |
| M3 | `remoteAccessOrApk` — AnyDesk/TeamViewer/APK sideload | primary |
| M4 | `hostileLink` — brand lookalike, high-abuse TLD, APK, IP literal | strong |
| M5 | `callbackHarvest` — call a personal number about a bank/govt matter | secondary |
| M6 | `identitySpoof` — claims an institution the sender cannot be | secondary |

Every detector is **sender-aware** and **negation-aware**:

- A payment demand from a DLT-registered business is a bill; the same demand
  from a 10-digit mobile is extortion.
- "Bank never asks for your OTP" is the bank's own advisory, not a request.
- "Share OTP with the delivery agent" from a verified courier is legitimate.
- "Submit your PAN at the nearest CAMS centre" is in-person — the opposite of
  credential harvesting, which needs a remote channel to exfiltrate to.

### Decision matrix (Stage 3)

```
fraud if  primary >= 1
       || (strong >= 1 && (secondary >= 1 || senderUntrusted))
       || (secondary >= 2 && senderUntrusted)
       || strong >= 2
       || (priorReports >= 2 && any mechanism)
```

Anything below that bar becomes **`watch`**: recorded for the guardian,
invisible to the elder, **and with no effect on the risk score**. The legacy
engine had no such tier, so every borderline message rang an alarm.

A `savedContact` is **never** accused of fraud — suspicious contact traffic goes
to `watch` instead. A false accusation against a family member is the failure
that gets the app uninstalled.

---

## 5. Results

| Corpus | Legacy precision / recall | New precision / recall |
|---|---|---|
| Main (65 samples) | 73.7% / 70.0% | **100% / 100%** |
| Held-out (25 samples) | 80.0% / 80.0% | **100% / 100%** |

**Honest caveat:** the held-out set first scored 76.9% precision with 3 false
positives ("submit PAN at nearest centre", "submit Aadhaar at ration shop",
COD "pay the delivery agent"). Two rules were then added — the in-person
destination suppressor and the COD suppressor. Those encode real semantic
distinctions rather than memorised samples, but the held-out set is no longer
strictly unseen. **A fresh held-out set would give a more honest number.**

On the held-out set the new engine also caught two frauds the legacy pipeline
missed entirely: a UPI collect-request scam (which never uses the word "pay")
and a pure vishing setup (no link, no credential ask — only a regulator spoof
plus a personal callback number).

---

## 6. Pipeline rewiring

### `lib/services/background_service.dart`

- **Removed the OTP pre-filter.** Only empty/<3-char messages are discarded now.
  OTP handling belongs to the engine, which has an `otp` category.
- **Removed the 3-second debounce.** It dropped messages by arrival time
  regardless of content, so during a burst — exactly when a scam campaign lands
  — most messages were never analysed. Content-hash dedup already suppressed
  genuine duplicates.
- **Risk score moves only on confirmed fraud** (`verdict.affectsRiskScore`).
  This is the direct fix for the original complaint.
- **Contact cache** with a 30-minute TTL. The full address book used to be
  loaded on *every* SMS, in a background isolate.
- **`messageHash()` is SHA-256**, so client and server derive the same value.
  Previously the client sent Dart `String.hashCode` while the backend stored a
  SHA-256 digest in the same `content_hash` column.
- **Monotonic notification ids.** Was `DateTime.now().millisecond` (0–999), so
  alerts overwrote each other.
- **Local sender reputation** store, bounded to 200 entries.
- **SAFE messages now sync** (throttled, 15 min). The old `else` branch only set
  a timestamp and sent nothing, leaving the backend's `impact = -1` decay path
  unreachable.

### `lib/services/alert_policy.dart`

Reduced to pacing only. It used to re-judge whether a "scam" was scam enough,
which meant genuine fraud could be suppressed because the rolling score was low.
A `block` verdict now bypasses cooldowns, capped at 3 per 10 minutes.

### Backend

- **`routers/risk.py` — per-user idempotency.** This was the worst bug found.
  The lookup had no `user_id` filter and `ProcessedMessage.msg_hash` carried a
  **global** UNIQUE constraint, so the first user in the entire system to receive
  a mass-blasted scam consumed its hash and every other recipient got
  `{"status": "ignored", "reason": "duplicate"}` — no stored analysis, no alert,
  no risk update. Scam campaigns send identical text to thousands of numbers,
  which is precisely the case that produced zero protection for everyone but the
  first user.
- **The engine's real category and confidence are now stored.** The server used
  to re-derive confidence from the coarse label as a flat 80 or 90, so a
  borderline message and an obvious attack both reached the guardian as "80%".
  Worse, `SUSPICIOUS` was relabelled `SCAM` client-side, so a score-25 message
  was reported as 80%.
- **`RiskEntry` is created** for fraud, so background detections are linkable
  and resolvable. Previously only `RiskState` was touched, leaving every
  background detection with `risk_entry_id: null` and unresolvable via the
  false-positive flow.
- **`schemas/schemas.py`** — `SmsRiskEvent` gained optional `category`,
  `sender_class`, `action`, `confidence`, `mechanisms`, `explanation`. All
  optional so an older client still validates.
- **`migrate_processed_messages.py`** — idempotent and resumable (pysqlite
  autocommits DDL, so a partial failure must be resumable). Already run on
  `backend/eldercare.db`.

### Crash fixes (these were real, and device-confirmed)

1. **`lib/config/api_config.dart` — safe without dotenv.**
   All 15 keys were `static final` fields reading `dotenv.env[...]` directly.
   `dotenv.env` **throws** `NotInitializedError` when `load()` has not run, and
   `load()` only runs in `main()` on the main isolate. The background SMS
   isolate has its own memory and no loaded environment.
   Crash path: scam SMS while app killed → background isolate → `processSms` →
   `VoiceAlertService.speakAlert` → `VoiceEngine.initialize` →
   `ElevenLabsService.isConfigured` → `ApiConfig.elevenLabsApiKey` → throw.
   No `runZonedGuarded` on that isolate, so it went unhandled.
   Now: all keys are getters going through `_env()`, which catches and returns a
   documented default. Getters also fix a second bug — `static final` cached the
   first value, so a field touched before `load()` finished stayed empty forever.
2. **`background_service.dart` — `ensureEnvLoaded()`** in both background entry
   points. Without it the background isolate had no environment at all, so voice
   alerts and the AI brain silently did nothing there.
3. **The voice alert's unhandled async error.** Was:
   ```dart
   try { VoiceAlertService().speakAlert(...); } catch (_) {}   // not awaited
   ```
   A `try/catch` cannot see an un-awaited future's failure. Awaiting it instead
   serialised the pipeline behind TTS (measured: 15s per blocked message, so a
   6-message burst took 90s). Correct answer: **do not await, but attach
   handlers** — `_speakScamWarning()` uses `.timeout(30s).then(...).catchError(...)`.

### Logging hygiene

- `lib/voice/voice_selector.dart` — 21 lines per init → 1, and now logs the
  **top 5 by score** instead of the first 20 in device order. The old spam filled
  a tenth of `AppLogger`'s 200-entry circular buffer and pushed SMS diagnostics
  out of it.
- `lib/services/health_profile_service.dart` — logged the **entire health
  profile** in plaintext: date of birth, blood group, medical conditions,
  emergency contact phone, home address. Now logs field *names* only.
  (`AppLogger` prints inside an `assert` so release builds strip it, but debug
  builds run on real phones and logcat reaches bug reports and `adb` dumps.)

### `/risk/sync` 404 (fixed last, see "Current state")

`api_service.dart` POSTed to `/risk/sync`; the backend never defined that route,
so every call 404'd silently.

Root cause was elsewhere: `routers/guardian.py` read
`elder.risk_state.current_score` **straight off the column**, bypassing
`_apply_decay()`. `RiskState.current_score` is only written when a threat is
recorded and decay happens at read time, so **the guardian dashboard showed a
score that had never decayed**. The client's `/risk/sync` push was a workaround
for that, and it never worked.

Fix applied:
- `guardian.py` now reads through `get_current_risk(elder.id, db)["score"]`, the
  same accessor the elder's own `/risk` endpoint uses, so both views agree.
- The client push was removed (`syncRiskScore` deleted from `api_service.dart`,
  `_syncRiskToBackend` deleted from `risk_score_provider.dart`).

**Why not just add the endpoint:** the two scores are not on the same scale. For
one fraud SMS the client engine adds a bump of 6 while the server adds
`confidence // 3` (~21). There is no `min`/`max` reconciliation — whichever
wrote last would corrupt the other. The server is already self-sufficient: it
raises on `sms-event` with the engine's real confidence, decays on read, and
derives `active_threats` from `RiskEntry`.

---

## 7. Tests

| Suite | Count | Command |
|---|---|---|
| Flutter unit | 193 | `flutter test` |
| Backend | 6 | `cd backend && ./venv/Scripts/python.exe -m pytest test_sms_event_isolation.py -q` |
| On-device integration | 14 | `flutter test integration_test/sms_pipeline_test.dart -d <id> --timeout none` |

New test files:

- `test/support/sms_corpus.dart` — 65 labelled samples, with a note on each
  explaining *why* it carries that label
- `test/support/sms_corpus_holdout.dart` — 25 held-out samples
- `test/support/benchmark.dart` — precision/recall/confusion-matrix harness
- `test/sms_baseline_benchmark_test.dart` — documents the legacy baseline
- `test/sms_intelligence_benchmark_test.dart` — 19 tests incl. contract
  assertions (precision floor, "no legit message moves the risk score", "a saved
  contact is never accused", substring-bypass regression)
- `test/sms_holdout_benchmark_test.dart` — legacy vs new on unseen data
- `test/api_config_safety_test.dart` — 11 tests, incl. one asserting that
  `dotenv.env` itself throws, so the defensive layer's premise is verified
- `test/carrier_deliverable_probe_test.dart` — verified fraud texts that a
  carrier will actually deliver (see §9)
- `backend/test_sms_event_isolation.py` — 6 tests for the cross-user bug
- `integration_test/sms_pipeline_test.dart` — on-device suite

`integration_test` was added to `dev_dependencies` in `pubspec.yaml`.

---

## 8. Device verification (all confirmed on the real phone)

Full fraud path on a real inbound SMS from an unsaved number:

```
20:25:54  SMS        │ FG-MAIN SMS received from +9178419xxxxx
20:25:54  SMS        │ FG-MAIN SMS → pipeline
20:25:55  SMS        │ SMS Fraud action=block score=64 sender=personalMobile
20:25:56  RISK       │ Provider hard refresh → score=6 threats=1
20:25:56  SMS        │ Backend sync OK
20:25:56  VOICE_ALERT│ speaking: scam (high) — "Saavdhan! ... dhokha ho sakta hai"
20:26:26  RISK       │ Risk score decayed: 6 → 5 (1x windows)
```

Notification posted:
```
id=1001  importance=4  channel=elder_care_alerts  color=0xfff44336
title = 🚨 Dhokhadhadi ka message — +9178419xxxxx
text  = Aapse OTP/PIN maanga ja raha hai. Bank/sarkar ka naam galat use hua
```

Score 64 matched the unit-test prediction exactly — on-device and off-device
engines agree bit for bit.

Also verified:

- Both listener paths: `BG` (killed-app `backgroundMessageHandler`) and
  `FG-MAIN` (main isolate). Dedup prevented double-processing both times.
- `dotenv loaded in background isolate` — the fix, on the path that used to throw.
- `Voice alert failed: TimeoutException after 0:00:30` — the 30s timeout fired
  and `.catchError` caught it. The old code would have thrown an unhandled async
  error here. **The diagnosed crash path was triggered for real and handled.**
- Safe path: saved contact → `Personal / categorize / score 0`, no alert.
- Foreground service: `isForeground=true`, `foregroundId=888`, DATA_SYNC,
  persistent notification on `elder_care_service`.
- `IncomingSmsReceiver` registered for `SMS_RECEIVED`; `BootReceiver` registered.
- Battery optimisation already disabled (required for service survival on Samsung).
- `carrier_headers.json` loads from the real asset bundle, not the fallback set.
- Latency: 5s cold (dotenv + asset + first address-book scan), **0s warm**.

---

## 9. How to run a real SMS test (non-obvious)

Two things silently defeat it:

1. **Carrier/handset filtering.** Indian carriers apply TRAI/DLT scrubbing to
   person-to-person SMS and drop anything with a URL; Google Messages adds its
   own scam filter on top. The obvious phishing samples **cannot be delivered**
   handset-to-handset. Use the verified no-URL, no-"OTP" texts in
   `test/carrier_deliverable_probe_test.dart`. Shortest one:
   ```
   Bank se bol raha hoon. Aapka account band ho jayega. Turant apna ATM pin batao warna paisa doob jayega.
   ```
   → `block`, score 64, `credentialHarvest + identitySpoof`.
2. **The sender must not be in the elder's contacts.** A saved contact is never
   accused of fraud, by design. To test without touching contacts:
   ```powershell
   adb shell pm revoke com.example.eldercare_ai android.permission.READ_CONTACTS
   ```
   This also restarts the app, clearing the contact cache. **Re-grant afterwards**
   (it was re-granted at the end of this session; verified `granted=true`).

`adb shell am broadcast -a android.provider.Telephony.SMS_RECEIVED` does **not**
work — it needs `BROADCAST_SMS`, which the shell user lacks, and the manifest
receiver is guarded by that permission. A second real handset is required.

To see Dart logs: `flutter run -d <id>`. Samsung's logcat suppresses app
`print` output, so `adb logcat -s flutter:V` shows nothing useful on this device.

---

## 10. Current state

`flutter analyze` on all new/changed files: clean (one pre-existing `info` at
`api_service.dart:254`, unrelated).

**Nothing is committed.** The working tree holds every change described above.

Verified green after the final `/risk/sync` fix:

```
flutter test                           →  193 passed
backend pytest (sms_event_isolation)   →    6 passed
flutter analyze (new/changed files)    →  clean
```

The on-device suite was last run *before* the `/risk/sync` fix. It does not
touch that code path, but re-run it if you want a complete signal:
`flutter test integration_test/sms_pipeline_test.dart -d <id> --timeout none`

### Known remaining work

| # | Item | Notes |
|---|---|---|
| 1 | `/sms/analyze-sms` still uses the legacy backend analyser | The manual SMS Analyzer screen calls it, so that screen keeps the old behaviour. The new engine is on-device only. Consider having the screen show the on-device verdict too. |
| 2 | Legacy `sms_classifier.dart` (2424 lines) still present | Only used for `reportFalsePositive` by two screens. That feedback loop does reach the new engine's whitelist (verified by test). Safe to keep; eventually migrate the two call sites. |
| 3 | Wake word may never start | `[WAKE] Wake word detection STARTED` was never logged, while `STOPPED` logged 3×. Note `stop()` logs unconditionally with no guard (`wake_word_service.dart:109`), so the 3 STOPPEDs do **not** prove 3 cycles. Needs investigation — "Veda" may not work at all. |
| 4 | `initECAIBackground()` structure | `_createNotificationChannel()` sits outside the try/catch; `configure()` failure is swallowed and `startService()` runs anyway on an unconfigured service; `startService()` is neither awaited nor guarded, so "Background service started" logs before the service actually starts. It works on this device, but the error handling is wrong. |
| 5 | `flutter_background_service_android` warning | "This class should only be used in the main isolate" on every background isolate start, during `DartPluginRegistrant.ensureInitialized()`. Benign (all later steps run) but noisy. |
| 6 | Two parallel decay implementations | Client `RiskScoreEngine` and server `_apply_decay` compute the same quantity from the same events on different scales. Works, but it is one concept in two places. |
| 7 | Build is throttled by config | `android/gradle.properties` has `kotlin.incremental=false`, `org.gradle.parallel=false`, `org.gradle.workers.max=1`. Probably added to avoid OOM (`-Xmx8G`). Cold build ~3m20s. Tuning this would save minutes per iteration. |
| 8 | Fresh held-out corpus | See the caveat in §5. |
| 9 | Pre-existing release blockers (not touched) | `applicationId` is still `com.example.eldercare_ai`; no `key.properties` so release builds sign with the debug key; `.env` is bundled as a Flutter asset and was committed to git history (rotate those keys); `usesCleartextTraffic="true"`; backend CORS `allow_origins=["*"]`. |

### Design decisions a future agent should not undo without reading §3–4

- **"Not in our whitelist" must stay neutral.** The bundled list holds a few
  hundred entities; India has millions of DLT-registered businesses. Every local
  bank, clinic, school and regional utility lands there. Treating unlisted as
  suspicious is what produced the 11% false-positive rate.
- **Brand resemblance is a prior, not a verdict.** Legitimate brands run many
  sibling headers (`SBIINB`, `SBIOTP`, `SBICRD`) that cannot be enumerated.
  `SenderIdentity.brandClaim` only matters once the body has shown a mechanism.
  Resolving lookalikes properly needs a server-side verified-sender registry —
  that is what Truecaller's Message IDs are.
- **Precision is held above recall.** An elder who gets false warnings stops
  reading warnings. The `watch` tier exists so borderline messages still reach
  the guardian without alarming the elder or moving the score.
- **Speech is fire-and-forget with handlers attached.** Not awaited (serialises
  the pipeline), not bare (unhandled async error on an isolate with no zone
  guard).

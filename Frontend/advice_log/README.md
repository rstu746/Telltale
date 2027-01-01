# Telltale: the app (advice_log)

Telltale, a personal health journal for the gap between appointments. You
get 15 minutes with your doctor and forget most of what happened in the two
weeks before; Telltale remembers. You describe how you feel in a line; the app
logs it under the right complaint, counts it, spots patterns over time and
turns everything into a one-page summary for your GP or physio. It is a
journal, not an adviser: it gives no treatment advice, checks no doses and
interprets no readings, and leaves treatment to the GP or physio. Sleep, steps, heart rate and workouts from Apple Health or Health
Connect (where Garmin, Apple Watch, Fitbit, Oura and others sync) appear next
to the journal. The assistant runs **on the phone**, so nothing you write or
import leaves the device unless you share it.

- [Features](#features)
- [Architecture](#architecture)
- [Private on-device AI](#private-on-device-ai)
- [Device health data](#device-health-data)
- [Where data is stored](#where-data-is-stored)
- [Requirements](#requirements)
- [Running and testing](#running-and-testing)

## Features

- **Onboarding**: medical disclaimer, name, reasons for use, assistant tone,
  and an optional download of the private AI model.
- **Today**: greeting, quick log with suggestion chips, "How is it today?"
  follow-ups on yesterday's symptom entries (Better / Same / Worse, saved in
  the entry), daily mood/energy check-in, *Body today* (sleep, steps,
  resting heart rate, active minutes against your own average), weekly
  stats and streak, recent logs.
- **Log conversation**: one question at a time (onset, severity, triggers,
  related symptoms); questions already answered are skipped. Automatic
  classification you confirm or correct, related past entries, entry details
  (title, severity, symptoms, summary). Replies stream in as they are written.
- **Safety**: emergency and crisis wording (EN/NL) shows an urgent-help banner
  and a fixed text that points to the local emergency number or a crisis line.
- **Challenges**: write that you start one ("modified 75 Hard: 90 minutes
  exercise, 3L water, 10 pages, diary every day") and your own list becomes
  its parts. Later entries get a question per part they talk about; the
  diary entry and exercise minutes fill in by themselves
  (`services/challenges/`). It counts, it doesn't advise: nothing about
  medicines, fasting, weight loss or calories.
- **Journal**: search (titles, labels and message text), filter by category,
  grouped by month, swipe to delete.
- **Insights**: 7/30/90 days: averages, mood & energy chart, logs by category,
  activity, most logged labels, and *Body & activity*: sleep, steps, active
  minutes and resting heart rate charts, plus patterns between log
  categories and device data.
- **Doctor report**: period presets or custom range, category filter, a
  summary of the whole period at the top (written by the app, or by the
  on-device AI on request and marked as such), optional per-entry AI
  summaries, optional device averages, copy or share.
- **After a medicine or activity** (Insights, Medicines): how complaints
  went after a medicine or an activity, counted from the user's own notes
  ("better or gone within 4 hours, 3 of 5 times"). What came after what,
  never whether something works; treatment is for the GP or physio.
- **Settings**: profile, tone, language (English / Nederlands), AI & privacy
  (download, switch or delete the model), health data (connect, sync now,
  disconnect and delete), reminders, app lock, backup / restore / export,
  privacy policy, data controls.
- **Reminders**: an optional daily check-in reminder at a chosen time and
  follow-up reminders at 09:00 the morning after a symptom entry. Scheduled
  on the phone; the text is always generic ("How are you feeling today?").
- **App lock**: optional Face ID / Touch ID / fingerprint with the device
  passcode as fallback, on launch and after more than a minute away; the
  app is covered in the app switcher.
- **Backup and export**: one file with the whole journal, encrypted with a
  password (AES-256-GCM, PBKDF2-HMAC-SHA256 with 200,000 rounds), saved via
  the share sheet and restored from Files; CSV export of entries, check-ins
  and device data.
- Light and dark theme.

## Architecture

The app keeps the structure of the original template: one folder per page
with a BLoC (`bloc/<page>_bloc.dart` plus `part` files for events and states),
repositories registered in `get_it`, a static `Database` over Hive, and
`easy_localization` for strings (`assets/translations/en.json`, `nl.json`).

### Layers

```mermaid
flowchart TB
  ui["UI: pages and BLoCs<br/>Today · Journal · Insights · Doctor report<br/>Settings · Onboarding · Log conversation"]
  repos["Repositories (get_it)<br/>ChatRepository · CheckInRepository<br/>SettingsRepository · HealthRepository"]

  subgraph services["Services"]
    direction LR
    assistant["AssistantService<br/>prompts and fallbacks"]
    helpers["SafetyService · SimilarityService<br/>InsightsCalculator · ReportBuilder"]
    health["HealthPluginSource · HealthAggregator<br/>HealthContext · HealthPatterns"]
  end

  platformHealth[("Apple Health / Health Connect<br/>Garmin, Apple Watch, Fitbit, Oura…")]

  subgraph ai["Assistant engines"]
    direction LR
    router["AiEngineRouter"]
    onDevice["OnDeviceLlmEngine<br/>flutter_edge_ai + LiteRT-LM"]
    rules["Guided mode<br/>LocalClassifier + GuidedAssistant"]
  end

  subgraph storage["Storage on the phone"]
    direction LR
    hive[("Hive: chats, messages,<br/>check-ins, daily device data,<br/>preferences<br/>AES-256 encrypted")]
    keystore[["Keychain / Keystore<br/>encryption key"]]
    modelFile[("Model file<br/>excluded from backups")]
  end

  ui --> repos
  repos --> services
  repos --> hive
  keystore -. "unlocks" .-> hive
  health -- "read-only" --> platformHealth
  assistant --> router
  router --> onDevice
  router --> rules
  onDevice -- "OnDeviceModelService<br/>download, load, delete" --> modelFile
```

### One logged message, step by step

```mermaid
sequenceDiagram
  actor user as User
  participant bloc as ChatBloc
  participant repo as ChatRepository
  participant assistant as AssistantService
  participant engine as AI engine
  participant db as Hive (encrypted)

  user->>bloc: "My back hurts since yesterday"
  bloc->>repo: sendMessage()
  repo->>db: save user message
  opt First message of an entry
    repo->>assistant: classify()
    assistant->>engine: JSON schema: title, label, symptoms, severity, domain
    engine-->>assistant: pain / Lower back pain / severity 4
    repo->>db: save classification
  end
  repo->>repo: safety check and related past entries
  repo->>assistant: reply(history, tone, related, safety)
  assistant->>engine: system prompt + conversation transcript
  loop While the model writes
    engine-->>bloc: partial reply
    bloc-->>user: text appears
  end
  repo->>db: save assistant reply
  bloc-->>user: confirm category, show similar entries
  Note over assistant,engine: No model installed, or the model fails:<br/>guided questions and the keyword classifier take over
```

### Code map

```
lib/
  models/                       Chat (log entry), Message, CheckIn, HealthDomain,
                                AiTone, UserProfile, Classification,
                                DailyMetrics (one imported day)
  services/
    database.dart               encrypted Hive boxes, preferences, key handling
    llm/
      llm_engine.dart           LlmEngine interface
      on_device_llm_engine.dart LiteRT-LM chat, JSON output, context trimming
      on_device_model_service.dart  download, activate, load, delete
      on_device_models.dart     model catalog (Gemma 4 E2B, Qwen 2.5 1.5B)
      ai_engine_router.dart     on-device (writing help) / guided selection
    assistant_service.dart      prompts, LLM ↔ local fallback
    local_classifier.dart       offline domain/label/severity
    journal_guide.dart          situations: which complaint, one clarifying question
    conversation_planner.dart   ask / advise / follow-up for other topics
    guided_assistant.dart       offline follow-up questions
    safety_service.dart         emergency / crisis detection, diagnosis guardrail
    app_lock_service.dart       Face ID / passcode lock
    reminder_service.dart       daily reminder, follow-ups (local notifications)
    backup_service.dart         encrypted backup / restore, CSV export
    similarity_service.dart     related entries
    insights_calculator.dart    stats for Insights / Today
    report_builder.dart         doctor report text
    health/
      health_source.dart        HealthSource interface
      health_plugin_source.dart Apple Health / Health Connect via `health`
      health_aggregator.dart    samples → one DailyMetrics per day
      health_context.dart       usual values, text for the on-device AI
      health_patterns.dart      device data on days with vs without entries
  repositories/                 chat, check-in, settings, health
  pages/                        shell, onboarding, home (Today), chat, journal, privacy,
                                insights, report, settings
  widgets/                      shared UI (entry card, domain badge, AI badge, …)
```

Hive adapters (`*.g.dart`) follow the `hive_generator` output. New fields
use new field indexes, so data from earlier versions still loads.

## Private on-device AI

Users download a model once from Settings (or the last onboarding step);
after that every reply, classification and summary is generated locally with
[LiteRT-LM](https://ai.google.dev/edge/litert-lm/overview) through
[`flutter_edge_ai`](https://pub.dev/packages/flutter_edge_ai).

| Model | Download | Licence | Notes |
|---|---|---|---|
| Gemma 4 E2B (recommended) | 2.6 GB | Apache 2.0 | Best quality, good Dutch |
| Qwen 2.5 1.5B | 1.6 GB | Apache 2.0 | Smaller download, a little faster, weaker Dutch |

Both are public, commit-pinned Hugging Face files (no account or token), and
the download is checked against its expected size. Gemma runs with a
2048-token context so phone GPUs can run it at float16; older turns are
trimmed to fit.

Replies are always rule-based (guided mode). The on-device model is only
optional "Writing help" in Me: when it is installed, it can write the
summary in the doctor report. Nothing is sent to a cloud model.

### How the assistant decides what to say

Telltale is a journal, so conversations stay short: at most one
clarifying question, then a receipt of what was logged. It gives no
treatment or self-care advice, no doses and no verdict on readings; for
treatment it points to the GP or physio, and anything that may need
urgent care gets the local emergency number.

`JournalGuide` recognises common situations (sleep, cold symptoms,
headache, dizziness, stomach, pain, tiredness, stress, exercise) so an
entry is logged under the right complaint and can get one clarifying
question with concrete options, in English and Dutch (`guide.*` in the
translation files, so it can be reviewed).

Questions about the user's own notes ("how many bad nights this month?")
are answered from the journal. Health questions are not answered by the
app: they go on the list for the next appointment. Questions like *"is
this cancer?"* always get a fixed answer: the app doesn't speculate and
points to logging symptoms and the GP.

## Device health data

Telltale does not talk to Garmin, Fitbit or Oura servers. Their phone apps
already write into the phone's health store, and the app reads daily
summaries from there with the [`health`](https://pub.dev/packages/health)
package: **read-only**, no account, no server.

```mermaid
sequenceDiagram
  participant watch as Garmin Connect,<br/>Apple Watch, Oura…
  participant store as Apple Health /<br/>Health Connect
  participant repo as HealthRepository
  participant db as Hive (encrypted)
  participant ai as On-device AI

  watch->>store: sync (their own apps)
  repo->>store: read last 30 days on connect,<br/>then from 2 days before the last sync
  store-->>repo: samples (steps, sleep stages, heart rate, …)
  repo->>repo: HealthAggregator: one summary per day,<br/>overlapping sleep merged, duplicates removed
  repo->>db: save DailyMetrics
  Note over repo,ai: When you log something
  repo->>ai: "Sleep last night: 4 h 50 min (usual 7 h 30 min)…"
  Note over ai: Added for the on-device model only
```

| Read | iOS (HealthKit) | Android (Health Connect) |
|---|---|---|
| Steps, active energy | daily totals, de-duplicated across devices by the OS | same |
| Active minutes | exercise time, workouts | workouts |
| Sleep | asleep / stages, in-bed as fallback | sleep stages, session as fallback |
| Resting heart rate, HRV | resting HR, HRV (SDNN) | resting HR, HRV (RMSSD) |
| Weight, blood pressure, blood oxygen, respiratory rate | ✓ | ✓ |

- **Today** compares last night and today with your own 30-day average.
- **Insights** draws the period per metric and lists patterns such as *"On
  days with Headache, your sleep averaged 6 h 10 min, against 7 h 30 min on
  other days"* (at least 3 such days and 5 other days; observations, not
  causes).
- **Doctor report** can add period averages.
- Syncs when the app opens (at most every 30 minutes) or with *Sync now*.
  *Disconnect and delete* removes the imported copy; access itself is
  managed in the Health app (iOS) or Health Connect (Android).
- **Garmin users:** in Garmin Connect, turn on sharing with Apple Health or
  Health Connect first.

Platform setup: `com.apple.developer.healthkit` entitlement and
`NSHealthShareUsageDescription` plus `NSHealthUpdateUsageDescription` (App Store
Connect requires both, though the app never writes) (iOS); `READ_*` Health
Connect permissions,
the permission-rationale intent filter and `FlutterFragmentActivity`
(Android).

## Where data is stored

Everything stays in the app's private storage on the phone; there is no
server or account.

| Data | Location | Protection |
|---|---|---|
| Journal entries, conversations, check-ins | Hive boxes in the app's Documents directory | AES-256 encrypted |
| Profile and preferences | Hive `preferences` box, same directory | AES-256 encrypted |
| Encryption key | iOS Keychain / Android Keystore (`flutter_secure_storage`) | OS-protected |
| A journal without its key | `old-journal-*` folder in the Documents directory | still encrypted and never opened or cut off with another key (`JournalFiles`); moved there when the user restores a backup or starts a new journal, removed only by *Delete all health data* |
| Language choice | UserDefaults / SharedPreferences | not sensitive |
| Imported device data (daily summaries) | Hive `daily_metrics` box in Application Support `device-data/` | AES-256 encrypted; excluded from iCloud and Google backups (Apple doesn't allow HealthKit data in iCloud); deleted with *Disconnect and delete* |
| AI model files | Documents directory | public files, excluded from iCloud and Google backups |
| Backups you make in the app | wherever you save them | AES-256-GCM with your password |

The journal is included in device backups, so it moves to a new phone with a
restore; imported device data is imported again from Apple Health / Health
Connect, and the large model files simply download again. The in-app
backup moves everything (except device-specific settings) without a device
backup.

The privacy policy is bundled with the app (Settings → Privacy policy) from
[`assets/privacy/`](assets/privacy/privacy_policy_en.md).

## Requirements

- Flutter 3.44.x (Dart 3.12). Flutter 3.50 crashes inside the engine as soon
  as the on-device model generates (reproduced with both models), so the
  project is pinned to `>=3.44.0 <3.47.0`; `.fvmrc` selects 3.44.9 for
  [FVM](https://fvm.app).
- iOS 15+ (memory entitlements in `ios/Runner/Runner.entitlements`; the
  `Podfile` raises pods to iOS 15 for Xcode 27). Android 11+ (minSdk 30),
  arm64 devices. Linux and macOS desktop builds are for development and
  the real-model tests; there are no web or Windows targets, because the
  app relies on phone-only plugins (on-device AI, Health, Face ID,
  notifications).
- Memory: measured peak about 2.2 GB (Gemma 4 E2B) and 2.5 GB (Qwen 2.5)
  running on CPU; plan for phones with 6 GB+ RAM.

## Running and testing

```bash
flutter run
```

Unit, repository and widget tests (also run by the `Checks` workflow on
every pull request):

```bash
flutter test
```

On-device inference with a real model (downloads it on first run; Linux
needs `libgtk-3-dev`, `libsecret-1-dev` and `xdg-user-dirs`):

```bash
xvfb-run flutter test integration_test/on_device_ai_test.dart -d linux \
  --dart-define=TEST_MODEL=qwen-2.5-1.5b   # or gemma-4-e2b
```

Screens of the app answering with the on-device model:

```bash
xvfb-run flutter test integration_test/screenshots_test.dart -d linux \
  --dart-define=SCREENSHOT_DIR=/tmp/shots
```

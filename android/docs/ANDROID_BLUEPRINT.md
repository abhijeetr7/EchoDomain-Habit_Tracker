# Ripple Android Implementation Blueprint

Kotlin + Jetpack Compose implementation of Ripple v1.0 — Complete Edition.
This blueprint mirrors the shipped iOS codebase 1:1 in behavior. The
`shared-spec/` directory is the single source of truth for every catalogue
and rule; Android must NEVER re-declare catalogue contents.

## Package layout

```
android/
├── app/                        # Application, Hilt entry, navigation host
├── core/
│   ├── common/                 # Result wrappers, dispatchers, time utils
│   ├── database/               # Room: 21 entities (docs/DATABASE_SCHEMA.md),
│   │                           #       DAOs, migrations
│   ├── datastore/             # Preferences (theme, accent, font, toggles)
│   ├── domain/                 # PURE engines — no Android imports:
│   │   ├── StreakEngine.kt        (mirror of StreakEngine.swift)
│   │   ├── FreezeLedger.kt        (idempotent chronological replay)
│   │   ├── GoalEngine.kt
│   │   ├── HabitLoggingService.kt
│   │   ├── ConsistencyEngine.kt
│   │   ├── ReminderSuggestionEngine.kt (circular weighted median, min-5)
│   │   ├── HabitStackingEngine.kt
│   │   ├── FocusEngine.kt          (end-date countdown)
│   │   ├── MoodAnalysisEngine.kt
│   │   └── InsightsEngine.kt
│   ├── designsystem/          # tokens from shared-spec/design-tokens, themes,
│   │                          # 24 colors, 5 accents, 6 fonts, motion policy
│   ├── gamification/         # AchievementEngine, ChallengeEngine,
│   │                          # PondProgressionEngine (deterministic)
│   ├── analytics/            # WrappedGenerationEngine
│   ├── backup/               # RippleBackupCodec (docs/BACKUP_FORMAT.md —
│   │                          # byte-exact), Argon2id (BouncyCastle),
│   │                          # DriveService (appDataFolder, OAuth via
│   │                          # GoogleIdToken/Play Services)
│   ├── security/              # Keystore token store, encrypted prefs
│   └── notifications/         # AlarmManager/WorkManager local reminders
├── feature/                   # one Gradle module per section:
│   ├── today/  habits/  calendar/  insights/  stacking/  focus/
│   ├── wellbeing/  journal/  achievements/  challenges/  pond/
│   └── wrapped/  sharing/  settings/
├── platform/
│   ├── usage/                 # UsageStatsManager repository + permission flow
│   ├── blocking/              # restriction manager + overlay fallback
│   ├── widgets/               # Jetpack Glance: all five families
│   ├── drive/                 # Drive API v3 appDataFolder client
│   └── media/                 # PNG/GIF/MP4 export (MediaCodec)
└── build-logic/               # convention plugins
```

## Technology mapping

| Concern | iOS (shipped) | Android (this blueprint) |
| --- | --- | --- |
| UI | SwiftUI | Jetpack Compose, Material 3 |
| State | `@Observable` store | ViewModel + StateFlow |
| DB | SwiftData | Room + SQLite, `dayKey` TEXT columns |
| DI | constructor wiring | Hilt |
| Prefs | UserDefaults-backed struct | DataStore |
| Widgets | WidgetKit + App Intents | Glance + AppWidgetProvider (+ `RemoteViews` for interactive) |
| Reminders | UNUserNotificationCenter | WorkManager + AlarmManager |
| Focus timer | end-date `LiveSession` | monotonic `elapsedRealtime` + end-date check |
| Usage data | DeviceActivityReport ext → app group | UsageStatsManager polling → Room `app_usage_daily` |
| Restrictions | ManagedSettings + shields | supported restriction mechanisms + voluntary overlay |
| Drive | URLSession + Keychain tokens | Google Drive API v3 + Keystore tokens |
| Encryption | CryptoKit AES-GCM + Argon2 | AES/GCM Cipher + BouncyCastle Argon2id |
| Share cards | `ImageRenderer`/AVAssetWriter | Compose `GraphicsLayer` record → MediaCodec |
| Deep links | `ripple://` | intent filters `ripple://…` |

## The five widgets (Glance)

1. **Habits 4×2** — `GlanceAppWidget` with progress rings (2×2 grid).
2. **Single Habit 2×2** — configurable via ` GlanceWidgetReceiver` config
   activity reading the shared snapshot file.
3. **Streak** — biggest current streak.
4. **Heatmap** — last 7 days.
5. **Quick Tick** — interactive: `actionRunCallback<QuickTickAction>` →
   same repository call as the app → `updateAll` after success.

Widget data comes from a JSON snapshot in the app's private storage written
by the repository after each change — never a second engine.

## Digital Wellbeing on Android — policy-compliant by design

- **UsageStatsManager** with explicit Usage Access onboarding; permission
  revocation detection (`PackageManager.hasGrantedAppOps`).
- **No AccessibilityService as the default blocking mechanism** (Google Play
  policy). If a justified, disclosed overlay implementation is shipped, it
  must be optional and policy-reviewed.
- Fallback ladder identical to iOS: `none → softFocus → monitoring →
  enforcement` (Compose voluntary focus screen with countdown).
- Daily budgets via repository monitoring + WorkManager evaluation; never
  promise termination of other apps.

## Backup parity (MANDATORY)

`core/backup/RippleBackupCodec.kt` must pass, in CI:

1. **Read** `test-data/backups/vector-unencrypted.ripplebackup` (byte layout
   in docs/BACKUP_FORMAT.md; verified bytes shown there).
2. **Regenerate** it byte-identically from the documented inputs
   (sorted-keys JSON, same manifest, same checksum).
3. **Round-trip** its own corpus: export → read → compare models.
4. **Reject** bit-flipped payloads and orphan habit logs.
5. **Cross-platform:** an Android export must restore on iOS (and vice
   versa) — both CI pipelines run the vector test.

KDF: Argon2id with parameters from the header (BouncyCastle
`Argon2BytesGenerator`); AES-256-GCM with the header nonce; tag appended.

## Determinism requirements

- Streak ledger: chronological replay; identical outputs for identical
  (logs, schedule) — port the 13 StreakEngineTests to JUnit verbatim.
- Pond: identical inputs ⇒ identical seed/layout (port
  `testPondIsDeterministicFromData`).
- Reminders: circular weighted median; identical suggestions; 5-sample floor.
- Catalogues: load JSON; assert 86 achievements / 10 challenges at startup
  in debug builds.

## Gradle targets

`minSdk 29` (spec §2 baseline), `targetSdk 36`, Kotlin 2.x, AGP 8.x,
compile-time KSP for Room + Glance. Modules compile independently
(`:core:domain` must have zero Android dependencies — enforce with a
lint rule: forbidden import `android.*`).

# Ripple Database Schema (v1)

SwiftData implementation: `ios/RippleCore/Persistence/RippleModels.swift`
(19 SwiftData classes covering the 21 spec tables — stacks+items are one
relation pair, and the catalogue tables live in shared JSON, not the DB).
Android Room mirrors this schema; table/column names below are the
canonical identifiers used in the backup wire format.

## Conventions

- **Primary keys:** stable UUIDs (strings in Room). Never rowids — they must
  survive backup/restore across platforms.
- **Dates:** every completion stores BOTH `dayKey` (local calendar date,
  `"yyyy-MM-dd"`) and a UTC timestamp (`completedAt`). Evaluations use
  `dayKey`; display/insight timing uses the timestamp.
- **Soft deletes:** `deletedAt` where history must round-trip backups and undo.
- **Catalogue refs:** string keys into `shared-spec/catalogues/`.
- **Timezone:** stored per schedule (`timezone` identifier).

## Tables

### habits
`id` PK · `name` · `icon` · `colorKey` (24) · `cardStyle` (22) · `position`
· `starred` (unlimited) · `status` (active|archived|deleted) · `goalType`
(daily|weekly|monthly|none) · `goalKind` (check|amount|avoid) ·
`dailyTarget?` · `weeklyTarget?` · `unit?` · `createdAt` · `updatedAt` ·
`deletedAt?` · `stackPosition?`

### habit_schedules
`id` PK · `habitId` FK→habits · `weekdays[]` (Calendar weekday 1–7; empty =
every day) · `restDays[]` (never break streaks, never consume freezes) ·
`timezone` · `startDateKey` (nothing counts before) · `endDateKey?`
(challenge-bounded) · `updatedAt`

### habit_logs
`id` PK · `habitId` FK · `dayKey` · `amount` (individual entry — multi-count
habits insert N rows/day) · `completedAt` UTC · `note?` · `createdAt` ·
`updatedAt` · `deletedAt?`

**Integrity rule:** a day's total is ALWAYS the sum of its surviving logs.
No denormalized counters.

### streak_states (derived, rebuildable)
`id` PK · `habitId` · `currentStreak` · `bestStreak` · `freezeBalance`
(max 2) · `lastEvaluatedDayKey?` · `updatedAt`

### streak_events (derived ledger, rebuildable)
`id` PK · `habitId` · `eventType` (freezeEarned|freezeConsumed|
streakBroken|streakMilestone|restDayProtected) · `dayKey` · `reason` ·
`createdAt`

Derived rows are **rebuilt chronologically** on every recalculation —
never appended blindly (idempotency contract, BUSINESS_RULES §2).

### habit_stacks / habit_stack_items
`stacks: id` PK · `name` · `position`.
`items: id` PK · `stackId` FK · `habitId` FK · `position` ·
`requiresPrevious` (dependency for Up Next).

### reminders
`id` PK · `habitId` FK · `time` (time-of-day anchor) · `adaptive`
(smart-reminder engine may adjust) · `enabled` · `lastSuggestedTime?`

### focus_sessions
`id` PK · `habitId?` · `sceneCode` (14 scenes) · `plannedMinutes` ·
`startedAt` · `endedAt?` · `endAtPlanned` (**end-date countdown basis** —
never wall-clock drift) · `completed` · `loggedHabitLogId?` (auto-logging link)

### focus_rules
`id` PK · `habitId?` · `name` · `startTime` · `endTime` · `weekdays[]` ·
`appSelectionTokens[]` (FamilyControls/usage tokens) · `themeName` (9) ·
`enabled`

### app_usage_daily
`id` PK · `dayKey` · `appIdentifier` · `appName` · `durationSeconds` ·
`opens` · `updatedAt` — populated by the DeviceActivity report extension
(iOS) / UsageStatsManager polling (Android); guarded by explicit permission.

### app_limits
`id` PK · `appIdentifier` · `appName` · `dailyBudgetSeconds?` ·
`lockUntil?` (temporary lock)

### mood_entries
`id` PK · `habitId?` · `habitLogId?` (mood attached to a specific check-in) ·
`dayKey` · `mood` (emoji raw value, 5 options) · `note` · `createdAt` ·
`deletedAt?`

### user_achievements
`id` PK · `code` (key into the 86-record catalogue JSON — the catalogue
itself ships in `shared-spec/`, never the DB) · `unlockedAt` ·
`celebratedAt?` · `progressSnapshot`

### user_challenges
`id` PK · `challengeCode` (key into the 10-record catalogue) ·
`startDateKey` · `endDateKey` · `status` (active|completed|cancelled) ·
`habitId` FK (the auto-created habit)

### pond_state
`id` PK · `progressionLevel` (0–10) · `lilyPadCount` · `lotusCount` ·
`koiCount` · `decorationCount` · `rippleEpoch` · `visualSeed`
(deterministic scene seed) · `updatedAt` — **entirely derived**; deleting
this table and regenerating must yield the same values.

### theme_settings
`id` PK · `themeMode` (light|dark|oled|auto) · `accentName` (5) ·
`fontName` (6) · `appIconName` (8)

### widget_settings
`id` PK · `widgetType` (habits4x2|single2x2|streak|heatmap|quickTick) ·
`configuration` (map)

### backup_history
`id` PK · `createdAt` · `checksum` (sha256 of plaintext body) ·
`destination` (local|googleDrive) · `recordCounts` (map) · `sizeBytes` ·
`schemaVersion`

## Migrations

- SwiftData: versioned schema migrations; every migration needs a test
  (spec §14.2 "Database migration → existing records preserved").
- Room: `Migration` objects under `core/database/migrations`, one test each.
- Backup `schemaVersion` drives cross-version restore; the backup format is
  versioned independently of DB schema versions.

# Ripple Business Rules — Cross-Platform Parity Contract

Authoritative behavioral specification. **Android and iOS MUST implement
these rules identically.** Each rule lists its iOS implementation site;
the Android blueprint points at the mirrored Kotlin file. The XCTest suite
`Tests/DomainTests/` is executable documentation — Android tests must
assert the same outcomes.

## 1. Logging rules (spec §3.1)

| Rule | iOS site |
| --- | --- |
| A check-in is an individual record, never a Boolean on the habit | `HabitLog` model; `HabitLoggingService.checkIn` |
| One tap on the ring records progress toward the target | `HabitCardView` ring button |
| A second tap when complete **undoes the latest applicable entry** (restores amount exactly) | `HabitLoggingService.undoLatest` |
| Multi-count habits accumulate individual entries toward the daily target | `GoalEngine.dayTotal` sums surviving entries |
| Reaching the target triggers confetti | `ConfettiBurst` on `targetReached` |
| Historical days can be corrected; all affected statistics recalculate | `DayEditorSheet` + `setDayTotal`; engines derive from logs |
| Undo is offered after destructive actions | toast pattern + `UndoCheckInIntent` |

## 2. Streaks, freezes, rest days (spec §3.2) — the subtle ones

The four day states are **NOT equivalent** (spec §13):

1. **Missed scheduled day** — due, not done. Breaks the streak **unless a
   freeze is consumed**. Consumed freezes write `freezeConsumed` ledger events.
2. **Planned rest day** — never breaks streaks, never consumes a freeze,
   never counts toward freeze earning. Neutral.
3. **Unscheduled day** (habit not due that weekday) — invisible to the
   streak. Neither earns nor breaks.
4. **Incomplete amount day** — for amount habits only: counts as missed
   (subject to freeze) until the daily target is reached.

### Freeze rules

- **Earning:** one freeze per **7 consecutive qualifying days**
  (a qualifying day = scheduled + completed; frozen days count as qualifying).
- **Cap:** at most **2** freezes stored. Extra credit is held (not lost) and
  re-earned when a slot frees.
- **Consumption:** automatic, on the **first** otherwise-missed scheduled
  day. A second consecutive miss with no freeze breaks the streak.
- **Idempotency:** the ledger is replayed chronologically from the habit's
  start date on every recalculation; derived events are rebuilt, never
  duplicated (`StreakEngineTests.testFreezeLedgerIsIdempotentAcrossRecalculations`).
- Today never breaks a streak while it is still running (incomplete today
  simply doesn't count yet).

## 3. Goals (spec §13 "Important calculation decisions")

- Goal types: **daily, weekly, monthly, none** — all first-class.
- Amount-based goals compare the **day's summed entries** against the target.
- **Monthly goals never require every calendar day** — progress is
  completions ÷ monthly target, nothing more.
- **No-goal habits are always valid** and remain fully trackable
  (calendar, streaks by any-activity, insights).
- Weekday target scaling: weekly targets are evaluated against scheduled days
  in the week, not fixed 7.
- Avoid-type habits (No Sugar): success = day passed with no violation log.

## 4. Smart reminders (spec §3.4) — deterministic, local-only

- Estimator input: **local completion timestamps only**.
- **Minimum 5 completions before any suggestion.**
- Estimate = circular weighted median of completion time-of-day minus a
  15-minute lead margin; completions inside the last 60 days weigh double.
- Identical inputs ⇒ identical suggestion (tested).
- Manual override always wins; adaptive suggestions can be disabled at any time.
- Never transmitted anywhere.

## 5. Habit stacking (spec §3.3)

- Multiple named sequences; items have stable positions and optional
  `requiresPrevious` dependencies.
- Completing a habit promotes the **first incomplete** step in its stack to
  **Up Next** (banner). Steps that require the previous one and follow an
  incomplete step are `blocked`.
- Reordering re-derives states purely from today's logs.

## 6. Focus timer (spec §3.5)

- Presets 5–45 min + custom 1–90.
- Countdown is **end-date-based** — recomputed from the planned end date on
  every resume so backgrounding/suspension cannot drift it
  (`FocusEngine.LiveSession.remaining`).
- Pause accumulates paused time; cancel discards; completion fires a local
  notification and can auto-log the linked habit.
- 14 scenes, all unlocked; Reduce Motion pauses ambient animation.

## 7. Digital wellbeing honesty rules (spec §5.2, §6)

- Permission **denied/revoked/unavailable** never disables any unrelated
  feature. The capability ladder: `none → softFocus → monitoring → enforcement`.
- iOS enforcement uses FamilyControls + DeviceActivity + ManagedSettings and
  **requires Apple's entitlement** — until granted the app offers scheduled
  sessions + the voluntary soft-focus screen.
- The soft-focus screen never claims to block other apps or pause their audio.
- Android restrictions respect Google Play's Accessibility API policy — no
  AccessibilityService as the default blocking mechanism.
- All states persist across restarts (Focus Lock state machine, spec §6.1).

## 8. Achievements (spec §3.8)

- Exactly **86** records, five tiers (Bronze/Silver/Gold/Platinum/Diamond),
  12 families — defined once in `shared-spec/catalogues/achievements.json`,
  loaded by both platforms; **never** re-declared in code.
- Unlock conditions are deterministic functions of habit data
  (`GamificationEngine.currentValue`).
- Unlocks queue celebrations exactly once; re-evaluation can never
  re-celebrate an already-unlocked badge.

## 9. Challenges (spec §3.10)

- Exactly **10** programs. Starting one **automatically creates its habit**
  with the catalogue's schedule/target/end date.
- Records track start, end, completion, cancellation; progress derives from
  the auto-created habit's logs (never a parallel counter).

## 10. Ripple Pond (spec §3.9)

- Pond state is **derived deterministically** from: active habits (lily pads),
  streak milestones ÷ 7 (lotus), achievements ÷ 3 (koi), completed challenges
  (decorations), recent misses (calmer water).
- Same data ⇒ identical pond (`testPondIsDeterministicFromData`).
- Missed days only reduce ripple intensity. **Never** remove pads, kill koi,
  or show dead/shaming imagery.

## 11. Backup (spec §7)

- AES-256-GCM encryption, Argon2id KDF (params serialized in the header so
  both platforms derive the same key).
- Byte format: see `docs/BACKUP_FORMAT.md` — the executable contract is
  `scripts/make_backup_vector.py`.
- Checksum verified **before** any database write; orphan/duplicate records
  fail validation; restore is replace-or-empty, never silent merge.
- Drive backups REQUIRE a passphrase (local exports may be plaintext with a
  strong UI warning). Recovery passphrase loss = unrecoverable backup —
  warned before the first encrypted backup.

## 12. Mood journal (spec §3.7)

- Moods are optional, never required for check-ins.
- Insights may present **correlations** ("you tend to feel…") and must never
  make causal claims.

## 13. Performance budgets (spec §12)

- Check-in pipeline: < 100 ms local.
- Dashboard render: < 300 ms typical datasets.
- Analytics derive from event records; expensive projections cached but
  always rebuildable from source records (never the source of truth).

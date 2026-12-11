# Contributing to Ripple

Non-negotiable product rules for every contribution:

1. **No monetization code.** No ad SDKs, no StoreKit/billing, no paywalls,
   no "pro" flags anywhere in the tree (CI greps for them — see
   `scripts/validate_repo.py`).
2. **No tracking.** No analytics, no crash-reporting SDKs, no remote push.
   The only permitted network code is Google OAuth + Drive appDataFolder,
   and only behind the user-controlled Drive backup toggle.
3. **Catalogues are shared.** Never hard-code achievement/challenge/color/
   style contents in Swift or Kotlin — add records to
   `shared-spec/catalogues/` and regenerate (`scripts/generate_catalogues.py`).
   Counts are asserted (86/10/24/17+5/14/9/8/5/6/10).
4. **Business rules are a contract.** Changes to streaks/freezes/goals/
   reminders semantics must update `docs/BUSINESS_RULES.md` and both
   platforms' test suites in the same PR.
5. **Backup format is frozen** unless bumped: any change to
   `.ripplebackup` bytes requires a formatVersion bump, a new test vector
   (`scripts/make_backup_vector.py`), and both readers updated together.
6. **Domain purity.** `RippleCore/Domain` (and Android `:core:domain`)
   must stay free of UI/platform imports — engines are pure and mirrored.
7. **Wellbeing honesty.** Never claim enforcement the OS doesn't provide;
   keep the soft-focus fallback and permission ladders intact.
8. Tests: every engine change ships with a test; every DB migration ships
   with a migration test.

Run the full structural validation before opening a PR:

```bash
python3 scripts/validate_repo.py
python3 scripts/make_backup_vector.py   # if backup code changed
```

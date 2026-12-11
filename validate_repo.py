#!/usr/bin/env python3
"""Ripple repo structural validation.

Checks the deliverable tree end-to-end inside this (Linux) sandbox where no
Swift toolchain exists:
  1. Required files exist at expected paths.
  2. Catalogue counts match the spec exactly (86/10/24/17+5/14/9/8/5/6/10).
  3. Every Swift file parses for balanced delimiters (sanity net for
     hand-written code; NOT a compiler — Xcode does the real check).
  4. No monetization artifacts (no StoreKit imports, no ad SDKs).
  5. Backup vector is present and re-verifiable.
  6. App icons all generated.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
errors = []

def check(cond, msg):
    if not cond:
        errors.append(msg)
        print("  ✗", msg)
    else:
        print("  ✓", msg)

print("== 1. required files ==")
required = [
    "README.md",
    "docs/BUSINESS_RULES.md",
    "docs/BACKUP_FORMAT.md",
    "docs/DATABASE_SCHEMA.md",
    "docs/ACCEPTANCE_MATRIX.md",
    "android/docs/ANDROID_BLUEPRINT.md",
    "shared-spec/catalogues/achievements.json",
    "shared-spec/catalogues/challenges.json",
    "shared-spec/catalogues/card-styles.json",
    "shared-spec/catalogues/colors.json",
    "shared-spec/catalogues/focus-scenes.json",
    "shared-spec/catalogues/lock-themes.json",
    "shared-spec/catalogues/app-icons.json",
    "shared-spec/catalogues/accents.json",
    "shared-spec/catalogues/fonts.json",
    "shared-spec/catalogues/share-themes.json",
    "ios/project.yml",
    "ios/Ripple/RippleApp.swift",
    "ios/Ripple/AppDependencies.swift",
    "ios/RippleCore/Persistence/RippleModels.swift",
    "ios/RippleCore/Domain/StreakEngine.swift",
    "ios/RippleCore/Domain/GoalEngine.swift",
    "ios/RippleCore/Domain/HabitLoggingService.swift",
    "ios/RippleCore/Domain/ReminderAndStacking.swift",
    "ios/RippleCore/Domain/RippleCatalog.swift",
    "ios/RippleCore/Gamification/GamificationEngine.swift",
    "ios/RippleCore/Analytics/InsightsEngine.swift",
    "ios/RippleCore/Backup/BackupCodec.swift",
    "ios/RippleCore/Backup/BackupWire.swift",
    "ios/RippleCore/Backup/BackupService.swift",
    "ios/RippleCore/DesignSystem/RippleTheme.swift",
    "ios/RippleCore/DesignSystem/RippleMotion.swift",
    "ios/RippleCore/Intents/RippleIntents.swift",
    "ios/RippleCore/Notifications/RippleNotifications.swift",
    "ios/Integrations/GoogleDrive/DriveBackupDestination.swift",
    "ios/Integrations/PlatformUsage/WellbeingProvider.swift",
    "ios/Integrations/PlatformAppBlocking/FocusLockStateMachine.swift",
    "ios/Features/Dashboard/TodayView.swift",
    "ios/Features/Habits/HabitsView.swift",
    "ios/Features/Habits/HabitEditorView.swift",
    "ios/Features/Calendar/CalendarAndGrids.swift",
    "ios/Features/Insights/ExploreView.swift",
    "ios/Features/RipplePond/PondScene.swift",
    "ios/Features/RipplePond/PondAndExploreViews.swift",
    "ios/Features/Settings/SettingsView.swift",
    "ios/Extensions/Widgets/RippleWidgets.swift",
    "ios/Extensions/DeviceActivityMonitor/RippleDeviceActivityMonitor.swift",
    "ios/Extensions/ShieldConfiguration/RippleShield.swift",
    "ios/Tests/DomainTests/StreakEngineTests.swift",
    "ios/Tests/DomainTests/GoalReminderAndGamificationTests.swift",
    "test-data/backups/vector-unencrypted.ripplebackup",
    "scripts/generate_catalogues.py",
    "scripts/make_backup_vector.py",
    "scripts/make_app_icons.py",
]
for rel in required:
    check((ROOT / rel).exists(), rel)

print("== 2. catalogue counts ==")
cat = ROOT / "shared-spec" / "catalogues"
a = json.loads((cat / "achievements.json").read_text())
c = json.loads((cat / "challenges.json").read_text())
cs = json.loads((cat / "card-styles.json").read_text())
col = json.loads((cat / "colors.json").read_text())
fs = json.loads((cat / "focus-scenes.json").read_text())
lt = json.loads((cat / "lock-themes.json").read_text())
ai = json.loads((cat / "app-icons.json").read_text())
ac = json.loads((cat / "accents.json").read_text())
ft = json.loads((cat / "fonts.json").read_text())
st = json.loads((cat / "share-themes.json").read_text())
check(len(a["achievements"]) == 86 and len(set(x["code"] for x in a["achievements"])) == 86,
      f"achievements == 86 (got {len(a['achievements'])})")
check(len(a["tiers"]) == 5, "achievement tiers == 5")
check(len(c["challenges"]) == 10, f"challenges == 10 (got {len(c['challenges'])})")
check(len(cs["animated"]) == 17 and len(cs["classic"]) == 5, "card styles 17+5")
check(len(col["colors"]) == 24, f"colors == 24 (got {len(col['colors'])})")
check(len(fs["scenes"]) == 14, f"focus scenes == 14 (got {len(fs['scenes'])})")
check(len(lt["themes"]) == 9, f"lock themes == 9 (got {len(lt['themes'])})")
check(len(ai["icons"]) == 8, f"app icons == 8 (got {len(ai['icons'])})")
check(len(ac["accents"]) == 5, f"accents == 5 (got {len(ac['accents'])})")
check(len(ft["fonts"]) == 6, f"fonts == 6 (got {len(ft['fonts'])})")
check(len(st["themes"]) == 10, f"share themes == 10 (got {len(st['themes'])})")

print("== 3. Swift delimiter sanity ==")
swift_files = sorted((ROOT / "ios").rglob("*.swift"))
bad = []
for f in swift_files:
    src = f.read_text()
    # strip strings/comments crudely but effectively for delimiter counting
    src = re.sub(r'"""[\s\S]*?"""', '""', src)
    src = re.sub(r'"(?:\\.|[^"\\])*"', '""', src)
    src = re.sub(r"//[^\n]*", "", src)
    src = re.sub(r"/\*[\s\S]*?\*/", "", src)
    for o, c in [("{", "}"), ("(", ")"), ("[", "]")]:
        if src.count(o) != src.count(c):
            bad.append(f"{f.relative_to(ROOT)}: {o}{c} {src.count(o)}≠{src.count(c)}")
            break
check(not bad, f"all {len(swift_files)} Swift files balanced" + ("" if not bad else f" — bad: {bad[:4]}"))

print("== 4. no monetization artifacts ==")
monetization = []
for f in swift_files:
    src = f.read_text()
    if re.search(r"import StoreKit|import AdSupport|ASIdentifierManager|GADBanner", src):
        monetization.append(str(f.relative_to(ROOT)))
check(not monetization, "no StoreKit/ad SDK imports" + ("" if not monetization else f": {monetization}"))

print("== 5. backup vector re-verification ==")
import hashlib, struct
vec = (ROOT / "test-data" / "backups" / "vector-unencrypted.ripplebackup").read_bytes()
check(vec[:4] == b"RPLB", "magic bytes")
check(struct.unpack(">H", vec[4:6])[0] == 1, "format version 1")
hlen = struct.unpack(">I", vec[8:12])[0]
header = json.loads(vec[12:12 + hlen].decode())
body = json.loads(vec[12 + hlen:].decode())
digest = hashlib.sha256(vec[12 + hlen:]).hexdigest()
check(digest == header["manifest"]["payloadChecksum"], "checksum matches")
check(len(body["habits"]) == 2 and len(body["habitLogs"]) == 5, "vector content")

print("== 6. app icons ==")
icons = ROOT / "ios" / "Resources" / "AppIcons"
expected_icons = ["AppIcon-Classic", "AppIcon-Dark", "AppIcon-Bloom", "AppIcon-Koi",
                  "AppIcon-Dawn", "AppIcon-Grove", "AppIcon-Violet", "AppIcon-Mono"]
for name in expected_icons:
    n = len(list((icons / name).glob("*.png")))
    check(n == 9, f"{name}: 9 sizes (got {n})")

print()
if errors:
    print(f"FAILED: {len(errors)} problem(s)")
    sys.exit(1)
print(f"ALL CHECKS PASSED — {len(swift_files)} Swift files, tree complete")

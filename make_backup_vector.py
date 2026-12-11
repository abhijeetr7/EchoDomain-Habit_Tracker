#!/usr/bin/env python3
"""Cross-platform backup test vector generator + format verifier.

Produces test-data/backups/vector-unencrypted.ripplebackup in EXACTLY the
byte format documented in docs/BACKUP_FORMAT.md (consumed by iOS's
BackupCodec and mirrored by the Android reader):

  magic(4) "RPLB" | version(2 BE) | flags(2 BE) | headerLen(4 BE)
  | header JSON | payload

Then VERIFIES it by parsing with an independent reader implementation —
proving the format spec is self-consistent and implementation-free.

This script is the executable contract for the Android team: their
BackupReaderTest must be able to read these bytes.
"""
import hashlib
import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "test-data" / "backups"
OUT.mkdir(parents=True, exist_ok=True)

MAGIC = b"RPLB"
VERSION = 1

# ------------------------------------------------------------- sample payload
habit_reading = {
    "id": "11111111-1111-1111-1111-111111111111",
    "name": "Reading",
    "icon": "📖",
    "colorKey": "Indigo",
    "cardStyle": "Aurora",
    "position": 0,
    "starred": True,
    "status": "active",
    "goalType": "daily",
    "goalKind": "amount",
    "dailyTarget": 20.0,
    "weeklyTarget": None,
    "unit": "pages",
    "createdAt": "2026-01-01T08:00:00Z",
    "updatedAt": "2026-12-10T21:00:00Z",
    "deletedAt": None,
    "stackPosition": None,
}
habit_water = {
    "id": "22222222-2222-2222-2222-222222222222",
    "name": "Water",
    "icon": "💧",
    "colorKey": "Ocean",
    "cardStyle": "Bubbles",
    "position": 1,
    "starred": False,
    "status": "active",
    "goalType": "daily",
    "goalKind": "amount",
    "dailyTarget": 8.0,
    "weeklyTarget": None,
    "unit": "glasses",
    "createdAt": "2026-01-01T08:00:00Z",
    "updatedAt": "2026-12-10T21:00:00Z",
    "deletedAt": None,
    "stackPosition": None,
}

def log(habit_id, day, amount, hour):
    return {
        "id": f"00000000-0000-0000-0000-{int(day[-2:]):012d}{hour:02d}",
        "habitId": habit_id,
        "dayKey": day,             # local calendar date
        "amount": amount,
        "completedAt": f"{day}T{hour:02d}:15:00Z",   # true UTC event time
        "note": None,
        "createdAt": f"{day}T{hour:02d}:15:00Z",
        "deletedAt": None,
    }

logs = [
    log(habit_reading["id"], "2026-12-11", 20, 8),
    log(habit_reading["id"], "2026-12-10", 12, 21),
    log(habit_reading["id"], "2026-12-09", 25, 20),
    log(habit_water["id"], "2026-12-11", 2, 9),
    log(habit_water["id"], "2026-12-11", 2, 14),
]

body = {
    "habits": [habit_reading, habit_water],
    "habitLogs": logs,
    "schedules": [],
    "stacks": [],
    "reminders": [],
    "focusSessions": [],
    "focusRules": [],
    "appLimits": [],
    "moods": [],
    "achievements": [],
    "challenges": [],
    "pondState": None,
    "preferences": {
        "themeMode": "dark",
        "accentName": "Teal",
        "fontName": "System",
        "appIconName": "Ripple Classic",
        "weekStartsMonday": True,
        "reduceMotion": False,
        "notificationsEnabled": True,
        "smartRemindersEnabled": True,
    },
}

# --------------------------------------------------------------- archive body
# Deterministic encode: sorted keys, UTF-8, no whitespace. iOS uses
# .sortedKeys too — byte-stable checksums across platforms.
payload = json.dumps(body, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")
checksum = hashlib.sha256(payload).hexdigest()

manifest = {
    "formatVersion": 1,
    "appVersion": "1.0.0",
    "platform": "python-vector",     # vectors are platform-neutral by design
    "createdAt": "2026-12-11T00:00:00Z",
    "counts": {
        "habits": 2, "habitLogs": 5, "schedules": 0, "stacks": 0,
        "reminders": 0, "focusSessions": 0, "focusRules": 0, "appLimits": 0,
        "moodEntries": 0, "achievements": 0, "challenges": 0, "pondStates": 0,
    },
    "payloadChecksum": checksum,
    "schemaVersion": 1,
    "timezoneIdentifier": "UTC",
}

header = {
    "kdf": "argon2id",
    "kdfParams": {"iterations": 2, "memoryKiB": 65536, "parallelism": 1, "outputLength": 32},
    "salt": "",
    "nonce": "",
    "encrypted": False,
    "manifest": manifest,
    "passphraseHint": "",
}
header_bytes = json.dumps(header, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")

flags = 0  # unencrypted vector (encrypted vectors require device KDF; the
           # format is identical, only flags bit0 = 1 and payload is GCM)

blob = (
    MAGIC
    + struct.pack(">H", VERSION)
    + struct.pack(">H", flags)
    + struct.pack(">I", len(header_bytes))
    + header_bytes
    + payload
)

vector_path = OUT / "vector-unencrypted.ripplebackup"
vector_path.write_bytes(blob)

# --------------------------------------------------------------- verification
# INDEPENDENT reader: parse using only the documented layout.
def parse(data: bytes):
    assert data[:4] == MAGIC, "magic mismatch"
    version, = struct.unpack(">H", data[4:6])
    assert version == VERSION, "version mismatch"
    flags, = struct.unpack(">H", data[6:8])
    header_len, = struct.unpack(">I", data[8:12])
    header_json = json.loads(data[12:12 + header_len].decode("utf-8"))
    payload_bytes = data[12 + header_len:]
    body = json.loads(payload_bytes.decode("utf-8"))
    digest = hashlib.sha256(payload_bytes).hexdigest()
    assert digest == header_json["manifest"]["payloadChecksum"], "checksum mismatch"
    habit_ids = {h["id"] for h in body["habits"]}
    orphans = [l for l in body["habitLogs"] if l["habitId"] not in habit_ids]
    assert not orphans, "orphan logs"
    return version, flags, header_json, body

v, f, h, b = parse(blob)
assert len(b["habits"]) == 2 and len(b["habitLogs"]) == 5
assert h["manifest"]["counts"]["habits"] == 2
assert h["manifest"]["counts"]["habitLogs"] == 5
assert h["kdf"] == "argon2id"
assert f == 0

print("wrote", vector_path, f"({len(blob)} bytes)")
print("checksum:", checksum)
print("round-trip parse OK: 2 habits, 5 logs, manifest verified")

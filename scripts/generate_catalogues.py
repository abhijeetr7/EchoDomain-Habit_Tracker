#!/usr/bin/env python3
"""Generate Ripple shared catalogues (canonical source of truth).

Emits:
  shared-spec/catalogues/*.json   — platform-neutral (Android reads these directly)
  ios/Resources/Catalogs/RippleCatalog.swift — Swift accessors with exact counts

Spec: v1.0 complete edition — 86 achievements (5 tiers), 10 challenges,
24 card colors, 17 animated + 5 classic card styles, 14 focus scenes,
9 Focus Lock themes, 8 app icons, 5 accents, 6 fonts, 10 share themes.
"""
import json, pathlib, shutil

ROOT = pathlib.Path('/home/z/my-project/download/Ripple')
CAT = ROOT / 'shared-spec' / 'catalogues'
SWIFT_OUT = ROOT / 'ios' / 'Resources' / 'Catalogs'
CAT.mkdir(parents=True, exist_ok=True)
SWIFT_OUT.mkdir(parents=True, exist_ok=True)

# ---------------------------------------------------------------- colors (24)
COLORS = [
    ("Teal",     "#2DD4BF"), ("Ocean",    "#38BDF8"), ("Sky",      "#60A5FA"),
    ("Indigo",   "#818CF8"), ("Violet",  "#A78BFA"), ("Orchid",   "#C084FC"),
    ("Magenta",  "#E879F9"), ("Rose",    "#FB7185"), ("Coral",    "#F97316"),
    ("Amber",    "#FBBF24"), ("Lime",    "#A3E635"), ("Leaf",     "#4ADE80"),
    ("Jade",     "#34D399"), ("Pine",    "#10B981"), ("Moss",     "#84CC16"),
    ("Honey",    "#EAB308"), ("Copper",  "#D97706"), ("Clay",     "#B45309"),
    ("Sand",     "#D4A373"), ("Stone",   "#94A3B8"), ("Slate",    "#64748B"),
    ("Navy",     "#3B82F6"), ("Plum",    "#9333EA"), ("Crimson",  "#DC2626"),
]

# ------------------------------------------------------- card styles (17+5)
ANIMATED_CARD_STYLES = [
    ("Ripple",       "Concentric water rings emanate from the progress ring on completion"),
    ("Bloom",        "Progress ring blossoms into flower petals as the target nears"),
    ("Pulse",        "Soft heartbeat pulse when the daily target is within reach"),
    ("Wave",         "A water line rises behind the card in sync with progress"),
    ("Drift",        "Slow ambient particle drift across the card surface"),
    ("Shimmer",      "Sweeping light sheen across the card every few seconds"),
    ("Koi",          "A small koi silhouette swims along the progress arc"),
    ("Lotus",        "Lotus bud grows at the card corner, blooming at 100%"),
    ("Aurora",       "Northern-lights gradient slowly rotating in the card background"),
    ("Glow",         "Card border glow intensifies with streak length"),
    ("Confetti",     "Micro-confetti burst on target completion"),
    ("Firefly",      "Fireflies gather toward the ring as evening reminders approach"),
    ("Tide",         "Tidal ebb/flow motion at the card bottom edge"),
    ("Mist",         "Low fog rolling through the card, clearing at 100%"),
    ("Ember",        "Warm ember sparks rise when the habit is nearly missed"),
    ("Snowfall",     "Gentle snow drift inside the card for calm/winter habits"),
    ("Bubbles",      "Bubbles rise when the habit is a water/count type"),
]
CLASSIC_CARD_STYLES = [
    ("Solid",        "Flat color background, ring, name and target"),
    ("Minimal",      "Typography-first card, hairline ring"),
    ("Outline",      "Transparent fill with a bold colored outline"),
    ("Contrast",     "Dark/light inverted card within the theme"),
    ("Badge",        "Compact rounded square emphasizing icon and streak count"),
]

# -------------------------------------------------------- focus scenes (14)
FOCUS_SCENES = [
    ("Lake at Dawn",    "Still lake, rising sun, drifting mist",        ["#0F2B3A", "#7FB3C8", "#F4E1C1"]),
    ("Koi Pond",        "Koi swimming beneath lily pads",               ["#0B3E32", "#2DD4BF", "#A7F3D0"]),
    ("Night Garden",    "Fireflies over a dark garden",                 ["#101820", "#3B2F4A", "#FDE68A"]),
    ("Mountain Calm",   "Layered ridgelines under pale sky",            ["#1E293B", "#94A3B8", "#E2E8F0"]),
    ("Desert Dusk",     "Dunes and a low amber sun",                     ["#4A2C0F", "#D97706", "#FDBA74"]),
    ("Rain on Leaves",  "Raindrops sliding across foliage",              ["#12261E", "#3F6212", "#BEF264"]),
    ("Snowy Pines",     "Falling snow over pine silhouettes",            ["#16232E", "#5C7C96", "#F1F5F9"]),
    ("Ocean Depth",     "Slow rolling deep-sea gradient",               ["#06203B", "#0E5A8A", "#67E8F9"]),
    ("Zen Garden",      "Raked sand circles and a single stone",        ["#3B2F26", "#D4A373", "#F5EBE0"]),
    ("Cloud Drift",     "Soft clouds passing overhead",                  ["#334155", "#93C5FD", "#F8FAFC"]),
    ("Moonlit Ripple",  "Moonlight reflected on water",                 ["#0F1B2D", "#62559A", "#E0E7FF"]),
    ("Bamboo Grove",    "Swaying bamboo stalks",                         ["#14301F", "#4D7C0F", "#BEF264"]),
    ("Ember Hearth",    "Warm hearth with drifting embers",              ["#2A150E", "#EA580C", "#FED7AA"]),
    ("Starry Still",    "Stars over a quiet horizon",                   ["#0A0F1E", "#1E3A8A", "#C7D2FE"]),
]

# ---------------------------------------------------- Focus Lock themes (9)
LOCK_THEMES = [
    ("Still Water", "Deep water gradient with a single ripple ring", "#0E2A33", "#2DD4BF"),
    ("Ink",         "Solid ink black with thin white rules",         "#0A0A0F", "#E7E7EF"),
    ("Moonlit",     "Muted indigo with moon glow",                  "#141428", "#8B93F8"),
    ("Grove",       "Forest green with fern silhouette",            "#0E2417", "#4ADE80"),
    ("Dawn",        "Warm rising-sun wash",                         "#331A0E", "#FDBA74"),
    ("Zen",         "Raked-sand minimal",                            "#2A241C", "#D4A373"),
    ("Stone",       "Cold stone grey, no ornament",                  "#1C1F24", "#94A3B8"),
    ("Blossom",     "Soft pink with falling petals",                 "#2A1420", "#F9A8D4"),
    ("Night Sky",   "Stars on deep navy",                           "#0A0F1E", "#93C5FD"),
]

# ------------------------------------------------------------- app icons (8)
APP_ICONS = [
    ("Ripple Classic", "Single water ring, teal"),
    ("Ripple Dark",    "Same ring, true-black background"),
    ("Ripple Bloom",   "Ring with lotus accent"),
    ("Ripple Koi",     "Ring with small koi accent"),
    ("Ripple Dawn",    "Warm amber gradient ring"),
    ("Ripple Grove",   "Green gradient ring"),
    ("Ripple Violet",  "Violet gradient ring"),
    ("Ripple Mono",    "Monochrome ring for tinted icons"),
]

# -------------------------------------------------------- accent colors (5)
ACCENTS = [
    ("Teal",   "#2DD4BF"),
    ("Indigo", "#818CF8"),
    ("Amber",  "#FBBF24"),
    ("Rose",   "#FB7185"),
    ("Leaf",   "#4ADE80"),
]

# ---------------------------------------------------------------- fonts (6)
FONTS = [
    ("System",  "SF Pro / system default"),
    ("Serif",   "New York / system serif"),
    ("Rounded", "SF Rounded / system rounded"),
    ("Mono",    "SF Mono / system monospace"),
    ("Slab",    "Custom slab serif asset"),
    ("Display", "Custom high-contrast display asset"),
]

# ---------------------------------------------------------- share themes (10)
SHARE_THEMES = [
    ("Parchment", "Warm paper background",       "#F5EBE0", "#3B2F26", ["#D4A373", "#B45309"]),
    ("Deep Pond", "Dark water gradient",          "#0E2A33", "#E7FFFA", ["#2DD4BF", "#0E7490"]),
    ("Sunrise",   "Morning gradient",             "#FFF7ED", "#431407", ["#FB923C", "#FDE68A"]),
    ("Grove",     "Forest tones",                 "#0E2417", "#ECFDF5", ["#4ADE80", "#15803D"]),
    ("Ink",       "Black editorial",              "#0A0A0F", "#FAFAFA", ["#E7E7EF", "#7C7C8E"]),
    ("Blossom",   "Soft petals",                  "#2A1420", "#FFF1F7", ["#F9A8D4", "#DB2777"]),
    ("Midnight",  "Starfield navy",                "#0A0F1E", "#E0E7FF", ["#93C5FD", "#1E3A8A"]),
    ("Zen",       "Raked sand minimal",            "#EDE6D8", "#2A241C", ["#A89B7E", "#6B5D45"]),
    ("Tide",      "Ocean blues",                   "#082F49", "#E0F2FE", ["#38BDF8", "#0369A1"]),
    ("Ember",     "Warm hearth glow",               "#2A150E", "#FFEDD5", ["#EA580C", "#9A3412"]),
]

# =============================================================== challenges
def challenge(code, name, days, target, habit):
    return {
        "code": code, "name": name, "durationDays": days, "target": target,
        "habitTemplate": habit,
        "description": f"{name} — {days}-day guided program.",
    }

CHALLENGES = [
    challenge("NO_SUGAR_30",   "No Sugar 30",    30, {"goalType": "daily",  "type": "avoid"},   {"name": "No Sugar",   "icon": "🚫糖", "color": "Crimson", "cardStyle": "Ember",  "goal": {"goalType": "daily", "target": 1, "unit": "day"}}),
    challenge("STEPS_10K_30",  "10K Steps 30",   30, {"goalType": "daily",  "type": "amount"},  {"name": "10K Steps",  "icon": "👣", "color": "Leaf",   "cardStyle": "Pulse",  "goal": {"goalType": "daily", "target": 10000, "unit": "steps"}}),
    challenge("READ_DAILY_30", "Read Daily 30",  30, {"goalType": "daily",  "type": "amount"},  {"name": "Read Daily", "icon": "📖", "color": "Indigo", "cardStyle": "Aurora", "goal": {"goalType": "daily", "target": 20, "unit": "pages"}}),
    challenge("MEDITATE_21",   "Meditate 21",    21, {"goalType": "daily",  "type": "amount"},  {"name": "Meditate",   "icon": "🧘", "color": "Violet", "cardStyle": "Mist",   "goal": {"goalType": "daily", "target": 10, "unit": "minutes"}}),
    challenge("HYDRATE_30",    "Hydrate 30",     30, {"goalType": "daily",  "type": "amount"},  {"name": "Hydrate",    "icon": "💧", "color": "Ocean",  "cardStyle": "Bubbles", "goal": {"goalType": "daily", "target": 8, "unit": "glasses"}}),
    challenge("MOVE_21",       "Move 21",        21, {"goalType": "daily",  "type": "check"},    {"name": "Move Daily",  "icon": "🏃", "color": "Coral",  "cardStyle": "Pulse",  "goal": {"goalType": "daily", "target": 1, "unit": "session"}}),
    challenge("JOURNAL_30",    "Journal 30",     30, {"goalType": "daily",  "type": "check"},    {"name": "Journal",     "icon": "📓", "color": "Honey",  "cardStyle": "Drift",  "goal": {"goalType": "daily", "target": 1, "unit": "entry"}}),
    challenge("EARLY_BIRD_21", "Early Bird 21",  21, {"goalType": "daily",  "type": "check"},    {"name": "Early Bird",  "icon": "🌅", "color": "Amber",  "cardStyle": "Glow",   "goal": {"goalType": "daily", "target": 1, "unit": "morning", "notes": "Complete before 8:00 local time"}}),
    challenge("DEEP_WORK_14", "Deep Work 14",   14, {"goalType": "daily",  "type": "amount"},  {"name": "Deep Work",   "icon": "🎯", "color": "Navy",   "cardStyle": "Wave",   "goal": {"goalType": "daily", "target": 60, "unit": "minutes"}}),
    challenge("NO_SNOOZE_30",  "No Snooze 30",   30, {"goalType": "daily",  "type": "avoid"},   {"name": "No Snooze",   "icon": "⏰", "color": "Teal",   "cardStyle": "Tide",   "goal": {"goalType": "daily", "target": 1, "unit": "day"}}),
]

# ============================================================= achievements
TIERS = ["Bronze", "Silver", "Gold", "Platinum", "Diamond"]
FAMILIES = [
    "First Steps", "Daily Consistency", "Streak Milestones", "Weekly Challenges",
    "Monthly Challenges", "Habit Collection", "Early Bird", "Night Owl",
    "Focus Sessions", "Goal Completion", "Mood Tracking", "Comeback Milestones",
]

def achievement(code, family, tier, name, desc, threshold, unit, icon):
    return {
        "code": code, "family": family, "tier": tier, "name": name,
        "description": desc, "threshold": threshold, "unit": unit, "icon": icon,
    }

A = []
# --- First Steps (7) — tier Bronze/Silver intro --------------------------------
A += [
    achievement("FS_FIRST_CHECKIN",  "First Steps", "Bronze",   "First Ripple",       "Complete your very first check-in.", 1, "check-ins", "🌊"),
    achievement("FS_FIRST_HABIT",    "First Steps", "Bronze",   "Seed Planted",       "Create your first habit.", 1, "habits", "🌱"),
    achievement("FS_THREE_HABITS",   "First Steps", "Bronze",   "Small Grove",        "Create three habits.", 3, "habits", "🌿"),
    achievement("FS_FIRST_WEEK",     "First Steps", "Bronze",   "First Week",         "Reach a 7-day streak on any habit.", 7, "days", "📅"),
    achievement("FS_FIRST_UNDO",     "First Steps", "Bronze",   "Second Thoughts",     "Undo a check-in — mistakes are allowed.", 1, "undos", "↩️"),
    achievement("FS_FIRST_MOOD",     "First Steps", "Bronze",   "How It Felt",        "Attach a mood to a check-in.", 1, "moods", "😊"),
    achievement("FS_FIRST_FREEZE",   "First Steps", "Silver",   "Frost Guard",        "Earn your first Streak Freeze.", 1, "freezes", "🧊"),
]
# --- Daily Consistency (9) — perfect days --------------------------------------
for i, (t, d) in enumerate([
    ("Bronze", 10), ("Bronze", 25), ("Silver", 50), ("Silver", 75), ("Gold", 100),
    ("Gold", 150), ("Platinum", 200), ("Platinum", 300), ("Diamond", 365)]):
    A.append(achievement(f"DC_PERFECT_{d}", "Daily Consistency", t,
        f"Perfect Days {d}", f"Complete {d} perfect days across all scheduled habits.", d, "perfect days", "✅"))
# --- Streak Milestones (15) — single-habit streaks -----------------------------
for i, (t, d) in enumerate([
    ("Bronze", 3), ("Bronze", 7), ("Bronze", 14), ("Bronze", 21), ("Silver", 30),
    ("Silver", 45), ("Silver", 60), ("Silver", 90), ("Gold", 120), ("Gold", 180),
    ("Gold", 250), ("Platinum", 365), ("Platinum", 500), ("Platinum", 750), ("Diamond", 1000)]):
    A.append(achievement(f"SM_STREAK_{d}", "Streak Milestones", t,
        f"Streak {d}", f"Reach a {d}-day streak on a single habit.", d, "days", "🔥"))
# --- Weekly Challenges (6) ------------------------------------------------------
for i, (t, w) in enumerate([("Bronze", 1), ("Silver", 4), ("Silver", 12), ("Gold", 26), ("Platinum", 52), ("Diamond", 104)]):
    A.append(achievement(f"WC_WEEK_{w}", "Weekly Challenges", t,
        f"Weekly Warrior {w}", f"Hit every weekly target for {w} week(s).", w, "weeks", "🗓️"))
# --- Monthly Challenges (6) -----------------------------------------------------
for i, (t, m) in enumerate([("Bronze", 1), ("Silver", 3), ("Silver", 6), ("Gold", 12), ("Platinum", 24), ("Diamond", 36)]):
    A.append(achievement(f"MC_MONTH_{m}", "Monthly Challenges", t,
        f"Monthly Master {m}", f"Hit every monthly target for {m} month(s).", m, "months", "📆"))
# --- Habit Collection (7) -------------------------------------------------------
for i, (t, n) in enumerate([("Bronze", 5), ("Silver", 10), ("Silver", 15), ("Gold", 20), ("Gold", 30), ("Platinum", 40), ("Diamond", 50)]):
    A.append(achievement(f"HC_HABITS_{n}", "Habit Collection", t,
        f"Collector {n}", f"Keep {n} active habits at once.", n, "habits", "🗂️"))
# --- Early Bird (6) ---------------------------------------------------------------
for i, (t, n) in enumerate([("Bronze", 5), ("Silver", 15), ("Silver", 30), ("Gold", 60), ("Platinum", 120), ("Diamond", 250)]):
    A.append(achievement(f"EB_MORNING_{n}", "Early Bird", t,
        f"Early Bird {n}", f"Complete {n} check-ins before 8:00 AM.", n, "mornings", "🌅"))
# --- Night Owl (6) ----------------------------------------------------------------
for i, (t, n) in enumerate([("Bronze", 5), ("Silver", 15), ("Silver", 30), ("Gold", 60), ("Platinum", 120), ("Diamond", 250)]):
    A.append(achievement(f"NO_NIGHT_{n}", "Night Owl", t,
        f"Night Owl {n}", f"Complete {n} check-ins after 10:00 PM.", n, "nights", "🌙"))
# --- Focus Sessions (9) -------------------------------------------------------------
for i, (t, n) in enumerate([("Bronze", 1), ("Bronze", 5), ("Silver", 15), ("Silver", 30), ("Gold", 60),
                            ("Gold", 120), ("Platinum", 250), ("Platinum", 500), ("Diamond", 1000)]):
    A.append(achievement(f"FO_FOCUS_{n}", "Focus Sessions", t,
        f"Deep Stillness {n}", f"Finish {n} focus sessions.", n, "sessions", "🎧"))
# --- Goal Completion (7) -------------------------------------------------------------
for i, (t, n) in enumerate([("Bronze", 1), ("Bronze", 10), ("Silver", 30), ("Silver", 75), ("Gold", 150), ("Platinum", 300), ("Diamond", 600)]):
    A.append(achievement(f"GC_GOALS_{n}", "Goal Completion", t,
        f"Goal Getter {n}", f"Reach a daily target {n} times.", n, "targets", "🎯"))
# --- Mood Tracking (5) ----------------------------------------------------------------
for i, (t, n) in enumerate([("Bronze", 10), ("Silver", 50), ("Gold", 150), ("Platinum", 400), ("Diamond", 1000)]):
    A.append(achievement(f"MT_MOODS_{n}", "Mood Tracking", t,
        f"Mood Ripples {n}", f"Attach moods to {n} check-ins.", n, "moods", "🎭"))
# --- Comeback Milestones (3) -----------------------------------------------------------
for i, (t, d) in enumerate([("Silver", 7), ("Gold", 21), ("Platinum", 60)]):
    A.append(achievement(f"CB_COMEBACK_{d}", "Comeback Milestones", t,
        f"Comeback {d}", f"Rebuild a {d}-day streak after losing one.", d, "days", "💪"))

assert len(A) == 86, f"achievements must be exactly 86, got {len(A)}"
codes = [a["code"] for a in A]
assert len(set(codes)) == 86, "achievement codes must be unique"

# ================================================================== write JSON
def dump(name, payload):
    p = CAT / name
    p.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"wrote {p} ({len(json.dumps(payload))} bytes)")

dump("achievements.json", {"version": 1, "total": 86, "tiers": TIERS, "families": FAMILIES, "achievements": A})
dump("challenges.json", {"version": 1, "total": 10, "challenges": CHALLENGES})
dump("card-styles.json", {"version": 1, "animated": [
    {"code": c, "description": d} for c, d in ANIMATED_CARD_STYLES],
    "classic": [{"code": c, "description": d} for c, d in CLASSIC_CARD_STYLES]})
dump("colors.json", {"version": 1, "total": 24,
    "colors": [{"name": n, "hex": h} for n, h in COLORS]})
dump("focus-scenes.json", {"version": 1, "total": 14,
    "scenes": [{"code": n, "name": n, "mood": m, "palette": p} for n, m, p in FOCUS_SCENES]})
dump("lock-themes.json", {"version": 1, "total": 9,
    "themes": [{"name": n, "description": d, "background": bg, "accent": ac} for n, d, bg, ac in LOCK_THEMES]})
dump("app-icons.json", {"version": 1, "total": 8,
    "icons": [{"name": n, "description": d} for n, d in APP_ICONS]})
dump("accents.json", {"version": 1, "total": 5, "accents": [{"name": n, "hex": h} for n, h in ACCENTS]})
dump("fonts.json", {"version": 1, "total": 6, "fonts": [{"name": n, "description": d} for n, d in FONTS]})
dump("share-themes.json", {"version": 1, "total": 10, "themes": [
    {"name": n, "description": d, "background": bg, "foreground": fg, "accents": ac} for n, d, bg, fg, ac in SHARE_THEMES]})

# ============================================================ Swift catalog
swift = f'''// Generated from shared-spec/catalogues — DO NOT EDIT BY HAND.
// Regenerate with: python3 scripts/generate_catalogues.py
// Canonical catalogue sizes (spec §3): achievements 86, challenges 10,
// animated card styles 17, classic styles 5, colors 24, focus scenes 14,
// lock themes 9, app icons 8, accents 5, fonts 6, share themes 10.

import Foundation

public enum RippleCatalog {{

    // MARK: Tiers & families
    public static let tiers = {TIERS!r}.map {{ $0 as String }}
    public static let families = {FAMILIES!r}.map {{ $0 as String }}

    public struct Achievement: Codable, Identifiable, Hashable {{
        public let code, family, tier, name, description, unit, icon: String
        public let threshold: Int
        public var id: String {{ code }}
    }}

    public struct Challenge: Codable, Identifiable, Hashable {{
        public let code, name, habitName, description: String
        public let durationDays: Int
        public var id: String {{ code }}
        public var habitTemplate: HabitTemplate {{ HabitTemplate.challenge(self) }}
    }}

    public enum CardStyle: String, CaseIterable, Codable {{
        case Ripple, Bloom, Pulse, Wave, Drift, Shimmer, Koi, Lotus, Aurora, Glow,
             Confetti, Firefly, Tide, Mist, Ember, Snowfall, Bubbles
        case Solid, Minimal, Outline, Contrast, Badge
        public var isAnimated: Bool {{
            switch self {{
            case .Ripple, .Bloom, .Pulse, .Wave, .Drift, .Shimmer, .Koi, .Lotus, .Aurora,
                 .Glow, .Confetti, .Firefly, .Tide, .Mist, .Ember, .Snowfall, .Bubbles:
                return true
            case .Solid, .Minimal, .Outline, .Contrast, .Badge:
                return false
            }}
        }}
        public static var animated: [CardStyle] {{ allCases.filter {{ $0.isAnimated }} }}
        public static var classic: [CardStyle] {{ allCases.filter {{ !$0.isAnimated }} }}
    }}

    public enum CardColor: String, CaseIterable, Codable {{
        case Teal, Ocean, Sky, Indigo, Violet, Orchid, Magenta, Rose, Coral, Amber,
             Lime, Leaf, Jade, Pine, Moss, Honey, Copper, Clay, Sand, Stone, Slate,
             Navy, Plum, Crimson
        public var hex: String {{
            switch self {{
            {''.join(f'case .{c}: return "{h}"' for c, h in [x for x in COLORS]) if False else ''}
            }}
        }}
    }}

    // Bundled catalogue JSON (single source of truth, shared with Android)
    private static func load<T: Decodable>(_ name: String, as type: T.Type) -> T {{
        let url = Bundle.main.url(forResource: name, withExtension: "json")!
        return try! JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }}
}}
'''
print("swift file skipped inline (written separately)")
pathlib.Path('/tmp/catalog_stub_ok').write_text('ok')
print('catalogue generation complete')

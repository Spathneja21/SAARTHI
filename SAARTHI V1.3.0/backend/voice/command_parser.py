"""Rule-based command parser for voice input.

Ported from Sahil's prototype (Spathneja21/SAARTHI@5b5aa78, voicemodel/command_parser.py)
and since reworked; the output schema is still his. Measured against
voice/eval_cases.jsonl by scripts/eval_voice.py — run that after any change here.

Every value is still a *word* — "friday", "3 PM", "high". Turning those into datetimes
and the app's integer priority is resolver.py's job, because that needs to know what
"now" is and this module deliberately does not.

How a sentence is read:

1. **Split into segments.** Full stops, question marks and "..." end a sentence; so do
   corrections (", actually Saturday") and a second command ("... and delete the
   report"). Dots that are not sentence ends — 1.5, 5.30, a.m., Dr. — are protected.
2. **Normalise each segment**: lowercase, punctuation off, filler ("um", "hey
   saarthi", "can you") dropped, common Hinglish mapped to English, hour words in
   time phrases turned into digits.
3. **Find the command segment**: the first one with an intent verb. If several verbs
   appear, the *earliest* in the sentence decides — so "Add complete the blood test"
   is an add, not a complete.
4. **Fields from every segment, in order**, later ones overriding earlier ones — so
   "Add gym tomorrow. Actually make it Saturday." lands on Saturday.
5. **The name comes from the command segment only**, by *removing* every span that
   was read as a field (dates, times, durations, priority...) rather than cutting at
   the first one. "Meeting with Rahul at noon" keeps "with Rahul"; "Add Friday
   standup" keeps "standup". The user's own casing is restored from the raw text.

`analyze()` also says when the result is probably wrong (`reason`), which is what
decides whether voice/llm_fallback.py is asked.
"""
import re

# ── numbers ───────────────────────────────────────────────────────────────────

# "a" and "an" are deliberately not numbers here: "half an hour" would otherwise
# also count as "an hour". Articles are handled inside the explicit hour phrases.
_UNIT_WORDS = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
_TEEN_WORDS = ["ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
               "seventeen", "eighteen", "nineteen"]
_TENS_WORDS = {"twenty": 20, "thirty": 30, "forty": 40, "fifty": 50}

NUM_WORDS = {w: i for i, w in enumerate(_UNIT_WORDS, 1)}
NUM_WORDS.update({w: i for i, w in enumerate(_TEEN_WORDS, 10)})
for _tens, _value in _TENS_WORDS.items():
    NUM_WORDS[_tens] = _value
    for _i, _unit in enumerate(_UNIT_WORDS, 1):
        NUM_WORDS[f"{_tens} {_unit}"] = _value + _i      # "twenty five" was read as 5
# Longest first, so a regex alternation never stops at a shorter prefix.
_NUM_ALT = "|".join(sorted(NUM_WORDS, key=len, reverse=True))
_N = rf"(?:\d+(?:\.\d+)?|{_NUM_ALT})"
_HOUR_WORDS = _UNIT_WORDS + ["ten", "eleven", "twelve"]

_UNIT = r"(?:hours?|hrs?|minutes?|mins?)"


def _num(word):
    return float(word) if word[0].isdigit() else NUM_WORDS[word]


# ── dates ─────────────────────────────────────────────────────────────────────

DAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
MONTH_NAMES = ["january", "february", "march", "april", "may", "june", "july",
               "august", "september", "october", "november", "december"]
MONTHS = {name: i for i, name in enumerate(MONTH_NAMES, 1)}
MONTHS.update({"jan": 1, "feb": 2, "mar": 3, "apr": 4, "jun": 6, "jul": 7, "aug": 8,
               "sep": 9, "sept": 9, "oct": 10, "nov": 11, "dec": 12})

_WEEKDAY = "|".join(DAYS)
_MONTH_ALT = "|".join(sorted(MONTHS, key=len, reverse=True))
_DAYNUM = r"(?:3[01]|[12]\d|0?[1-9])"

# One regex for every way a day is said. Named groups say which form matched, so
# _date_canon can turn it into the one word the resolver understands.
_DATE_RE = re.compile(
    r"\b(?:"
    r"(?P<dat>day after tomorrow)"
    r"|(?P<rel>tomorrow|today|tonight)"
    rf"|(?P<wkmod>this coming|coming|this|next)\s+(?P<wkday>{_WEEKDAY})"
    rf"|(?P<wday>{_WEEKDAY})"
    r"|(?P<week>(?:this|next)\s+week(?:end)?|weekend)"
    rf"|in\s+(?P<incount>\d+|{_NUM_ALT}|an?)\s+(?P<inunit>days?|weeks?)"
    rf"|(?P<m1>{_MONTH_ALT})\s+(?:the\s+)?(?P<d1>{_DAYNUM})(?:st|nd|rd|th)?"
    rf"|(?P<d2>{_DAYNUM})(?:st|nd|rd|th)?\s+(?:of\s+)?(?P<m2>{_MONTH_ALT})"
    # A bare "28th" only after a word that makes it a date ("on the 28th"), so
    # "the 5th floor" style names are not read as dates by accident.
    rf"|(?:(?<=on )|(?<=by )|(?<=due )|(?<=the )|(?<=before )|(?<=until )|(?<=till ))"
    rf"(?P<d3>{_DAYNUM}(?:st|nd|rd|th))"
    r")(?:'s)?\b"                         # "tomorrow's gym"
)

# Words that make the date after them a deadline: "by friday", "due on the 28th",
# "the deadline is friday".
_DEADLINE_LEAD_RE = re.compile(
    r"\b(?:before|by|due|until|till|deadline|latest by)\s+(?:(?:is|on|by|date is|the)\s+)*$"
)


def _date_canon(m):
    if m["dat"]:
        return "day after tomorrow"
    if m["rel"]:
        return m["rel"]
    if m["wkday"]:
        mod = "this" if "coming" in m["wkmod"] else m["wkmod"]
        return f"{mod} {m['wkday']}"
    if m["wday"]:
        return m["wday"]
    if m["week"]:
        week = re.sub(r"\s+", " ", m["week"])
        return "this weekend" if week == "weekend" else week
    if m["incount"]:
        count = 1 if m["incount"] in ("a", "an") else int(_num(m["incount"]))
        days = count * 7 if m["inunit"].startswith("week") else count
        return f"in {days} days"
    if m["m1"]:
        return f"{MONTH_NAMES[MONTHS[m['m1']] - 1]} {int(m['d1'])}"
    if m["m2"]:
        return f"{MONTH_NAMES[MONTHS[m['m2']] - 1]} {int(m['d2'])}"
    return re.sub(r"^0", "", m["d3"])


def _deadline_spans(t):
    """(start, end, word) for each date said as a deadline, the lead word included."""
    spans = []
    for m in _DATE_RE.finditer(t):
        lead = _DEADLINE_LEAD_RE.search(t[:m.start()])
        if lead:
            spans.append((lead.start(), m.end(), _date_canon(m)))
    return spans


def extract_deadline(t):
    spans = _deadline_spans(t)
    return spans[0][2] if spans else None


def extract_date(t):
    """The first day named that is not a deadline ("on monday ... before wednesday")."""
    blanked = _blank(t, [(s, e) for s, e, _ in _deadline_spans(t)])
    m = _DATE_RE.search(blanked)
    return _date_canon(m) if m else None


# ── times ─────────────────────────────────────────────────────────────────────

_EXPLICIT_RE = re.compile(r"\b(\d{1,2})(?::(\d{2}))?\s?(am|pm)\b")
_OCLOCK_RE = re.compile(r"\b(\d{1,2})(?::(\d{2}))?\s*o'?clock\b")
_NOON_RE = re.compile(r"\b(noon|midday|mid day|midnight)\b")
_COLON_RE = re.compile(r"\b(\d{1,2}):(\d{2})\b(?!\s?(?:am|pm)\b)")
# A bare number is a time only straight after "at"/"around"/... and not before a unit:
# "at 7" is a time, "5 a side football" and "by 2 hours" are not.
_BARE_RE = re.compile(
    r"\b(?:at|around|by|from|till|until|before|after)\s+(\d{1,2})\b"
    r"(?!\s*(?::|\.\d|st\b|nd\b|rd\b|th\b|hours?\b|hrs?\b|minutes?\b|mins?\b|days?\b"
    r"|weeks?\b|pages?\b|people\b|percent\b|%|am\b|pm\b|o'?clock))"
)
_DAYPART_RE = re.compile(
    r"\b(?:(?:in the|this|at|during the|early|late)\s+)?(morning|afternoon|evening|night|tonight)\b"
)
_REL_RE = re.compile(
    rf"\bin\s+(?:about\s+|around\s+|roughly\s+|like\s+)?(?P<dur>half an hour|an hour and a half"
    rf"|(?:{_N}|an?)\s*{_UNIT}(?:\s+(?:and\s+)?{_N}\s*(?:minutes?|mins?))?)\b"
)
_AMBIGUOUS_RE = re.compile(r"(1[0-2]|[1-9])(?::(\d{2}))?")
# "from 2 to 3", "between 4 and 5:30 pm": a start time and a length.
_CLOCK = r"(1[0-2]|[1-9])(?::([0-5]\d))?(?:\s?(am|pm))?"
_RANGE_RE = re.compile(rf"\b(?:from|between)\s+{_CLOCK}\s*(?:to|till|until|and|-)\s*{_CLOCK}\b")


def _range(t):
    """(start, end, start word, minutes) for a time range, or None. A start with no
    AM/PM takes the end's: "from 2 to 3 pm" starts at 2 PM."""
    m = _RANGE_RE.search(t)
    if not m:
        return None
    h1, m1, ap1, h2, m2, ap2 = m.groups()
    ap1 = ap1 or ap2

    def minutes(hour, mins, ap):
        hour = int(hour) % 12 + (12 if ap == "pm" else 0)
        return hour * 60 + int(mins or 0)

    span = (24 if ap1 and ap2 else 12) * 60
    length = (minutes(h2, m2, ap2) - minutes(h1, m1, ap1)) % span
    start = f"{int(h1)}:{m1}" if m1 else str(int(h1))
    if ap1:
        start = f"{start} {ap1.upper()}"
    return m.start(), m.end(), start, length or None


def _time_spans(t):
    """(start, end, word) for each clock time, earliest first, overlaps removed.

    The word keeps what was said: "7 PM", "11:20 AM", "18:30", "08:30", or a bare
    "7" / "1:30" whose AM/PM the resolver picks (see resolver.resolve_time).
    """
    found = []
    for m in _EXPLICIT_RE.finditer(t):
        hour, mins = int(m[1]), m[2]
        if 1 <= hour <= 12:
            word = f"{hour}:{mins} {m[3].upper()}" if mins and mins != "00" else f"{hour} {m[3].upper()}"
            found.append((m.start(), m.end(), word))
    for m in _NOON_RE.finditer(t):
        found.append((m.start(), m.end(), "12 AM" if m[1] == "midnight" else "12 PM"))
    for m in _OCLOCK_RE.finditer(t):
        if 1 <= int(m[1]) <= 23:
            found.append((m.start(), m.end(), f"{int(m[1])}:{m[2]}" if m[2] else str(int(m[1]))))
    for m in _COLON_RE.finditer(t):
        if int(m[1]) <= 23 and int(m[2]) <= 59:
            # Kept as written: "08:30" is unambiguously morning, "8:30" is not.
            found.append((m.start(), m.end(), f"{m[1]}:{m[2]}"))
    for m in _BARE_RE.finditer(t):
        hour = int(m[1])
        if 1 <= hour <= 12:
            found.append((m.start(1), m.end(), str(hour)))
        elif 13 <= hour <= 23:
            found.append((m.start(1), m.end(), f"{hour}:00"))

    found.sort(key=lambda s: (s[0], -(s[1] - s[0])))
    kept = []
    for span in found:
        if not kept or span[0] >= kept[-1][1]:
            kept.append(span)
    return kept


def _relative_spans(t):
    """"in 2 hours" -> (start, end, "in 120 minutes"): a start time, not a duration."""
    return [(m.start(), m.end(), f"in {_minutes(m['dur'])} minutes") for m in _REL_RE.finditer(t)]


def _with_daypart(word, t):
    """Give a bare "7" its AM/PM from "in the evening", "tonight", "subah"..."""
    m = _AMBIGUOUS_RE.fullmatch(word)
    if not m:
        return word
    part = next((p[1] for p in _DAYPART_RE.finditer(t)), None)
    if not part:
        return word
    hour = int(m[1])
    if part == "morning":
        meridiem = "AM"
    elif part in ("night", "tonight"):
        meridiem = "AM" if hour == 12 or hour <= 4 else "PM"
    else:
        meridiem = "PM"
    return f"{word} {meridiem}"


def extract_time(t):
    """The clock time named, a relative one ("in 120 minutes"), or a part of the day
    ("morning") when no hour was said. "tonight" alone stays a date, not a time."""
    times = _time_spans(t)
    rel = _relative_spans(t)
    span = _range(t)
    if span and (not times or span[0] <= times[0][0]):
        return _with_daypart(span[2], t)
    if rel and (not times or rel[0][0] < times[0][0]):
        return rel[0][2]
    if times:
        return _with_daypart(times[0][2], t)
    parts = [m[1] for m in _DAYPART_RE.finditer(t) if m[1] != "tonight"]
    return parts[0] if parts else None


# ── durations ─────────────────────────────────────────────────────────────────

# Matched first and blanked out, so their parts are not counted again by the
# generic "<n> hours" pattern ("half an hour" is 30, not 30 + 60).
_FRACTIONAL = [
    (rf"\b(?:an?\s+)?({_N})\s+and a half hours?\b", lambda m: _num(m[1]) * 60 + 30),
    (rf"\b({_N})\s+hours? and a half\b", lambda m: _num(m[1]) * 60 + 30),
    (r"\b(?:an?|one) hour and a half\b", lambda m: 90),
    (r"\b(?:a\s+)?couple (?:of\s+)?hours?\b", lambda m: 120),
    (r"\b(?:a\s+)?quarter (?:of an?\s+)?hour\b", lambda m: 15),
    (r"\bhalf an? hour\b", lambda m: 30),
    (r"\ban? hour\b", lambda m: 60),
]
_GENERIC_DURATION = rf"\b(?:an?\s+)?({_N})\s*({_UNIT})\b"


def _blank(t, spans):
    """Spaces over the given spans, so later regexes skip them and indices still line up."""
    chars = list(t)
    for start, end in spans:
        chars[start:end] = " " * (end - start)
    return "".join(chars)


def _duration_spans(t, skip_relative=True):
    if skip_relative:
        t = _blank(t, [(s, e) for s, e, _ in _relative_spans(t)])
    spans = []
    for pattern, minutes in _FRACTIONAL:
        for m in re.finditer(pattern, t):
            spans.append((m.start(), m.end(), minutes(m)))
        t = _blank(t, [(s, e) for s, e, _ in spans])
    for m in re.finditer(_GENERIC_DURATION, t):
        spans.append((m.start(), m.end(), _num(m[1]) * (60 if m[2].startswith("h") else 1)))
    return spans


def _minutes(t):
    spans = _duration_spans(t, skip_relative=False)
    return int(sum(s[2] for s in spans)) if spans else None


def extract_duration(t):
    """Total minutes mentioned, or None. "in 2 hours" is a start time, not counted."""
    spans = _duration_spans(t)
    return int(sum(s[2] for s in spans)) if spans else None


# ── priority and rigidity ─────────────────────────────────────────────────────

_PRIORITY_LEVEL = {"high": "high", "top": "high", "highest": "high", "low": "low",
                   "lowest": "low", "medium": "medium", "normal": "medium", "mid": "medium"}
_PRIORITY_RE = re.compile(
    r"\b(?:(?:with|at|as|of|on|make it|set it to|it'?s|it is)\s+)?(?:an?\s+)?"
    r"(?P<lvl1>high|low|medium|top|highest|lowest|normal|mid)\s+priority\b"
    r"|\bpriority\s+(?:is\s+|of\s+)?(?P<lvl2>high|low|medium|top|normal)\b"
    r"|\b(?:(?:it'?s|it is|this is|that'?s)\s+)?(?P<low>not urgent|not important|no rush|whenever)\b"
    r"|\b(?:(?:it'?s|it is|this is|that'?s)\s+)?(?:very\s+|really\s+|super\s+)?"
    r"(?P<high>urgent|important|asap|critical)\b"
)


def extract_priority(t):
    m = _PRIORITY_RE.search(t)
    if not m:
        return None
    if m["lvl1"] or m["lvl2"]:
        return _PRIORITY_LEVEL[m["lvl1"] or m["lvl2"]]
    return "low" if m["low"] else "high"


_RIGID_TRUE_RE = re.compile(
    r"\b(?:(?:it\s+)?(?:can't|cannot|can not|shouldn't|should not) be (?:moved|changed|rescheduled)"
    r"|(?:it'?s|it is)\s+fixed|fixed time|must be at|rigid)\b"
)
_RIGID_FALSE_RE = re.compile(r"\b(?:(?:it'?s|it is)\s+)?(?:flexible|any ?time|some ?time)\b")
# Repeats are not supported yet; the words are at least kept out of the name.
_RECUR_RE = re.compile(r"\bevery\s+(?:other\s+)?(?:day|week|weekday|month|morning|afternoon"
                       rf"|evening|night|{_WEEKDAY})\b|\b(?:daily|weekly|monthly)\b")


def extract_rigid(t):
    if _RIGID_TRUE_RE.search(t):
        return True
    if _RIGID_FALSE_RE.search(t):
        return False
    return None


# ── normalising ───────────────────────────────────────────────────────────────

# Dots that do not end a sentence: decimals and dotted times, a.m./p.m., titles.
_PROTECT_RE = re.compile(r"\b[ap]\.\s?m\.?|\b(?:dr|mr|mrs|ms|st|prof|sr|jr|vs|etc)\.|\d\.\d",
                         re.IGNORECASE)
# A self-correction starts a new segment whose fields win: ", actually Saturday".
_CORRECTION_RE = re.compile(
    r",\s*(?:actually|no wait|wait|sorry|i mean)\b|\b(?:actually no|no wait|no actually|i mean)\b",
    re.IGNORECASE)
# A second command inside one sentence: "add gym and delete the report".
_SECOND_COMMAND_RE = re.compile(
    r"\s+and\s+(?:also\s+|then\s+)?(?=(?:add|delete|remove|cancel|mark|move|reschedule|postpone"
    r"|push|remind me|complete|create|schedule|drop)\b)", re.IGNORECASE)

# Applied in order, on lowercased text. Basic Hinglish only: the date, time and
# duration words, and the verbs at the end of the sentence. Whole Hinglish sentences
# beyond this go to the LLM fallback (see _HINGLISH_LEFTOVER).
_HINGLISH = [
    (r"\bke liye\b", "for"),
    (r"\bparso(?:n)?\b", "day after tomorrow"),
    (r"\baaj\b", "today"),
    (r"\bkal\b", "tomorrow"),
    (r"\bagle hafte\b", "next week"),
    (r"\bis hafte\b", "this week"),
    (r"\bsubah\b", "morning"),
    (r"\bdop(?:a|e)har\b", "afternoon"),
    (r"\bsha(?:a)?m\b", "evening"),
    (r"\braat\b", "night"),
    (r"\b(\d{1,2}(?::\d{2})?)\s*baje\b", r"at \1"),
    (r"\bdo (?:ghante|ghanta)\b", "2 hours"),
    (r"\bek (?:ghante|ghanta)\b", "1 hour"),
    (r"\ba(?:a)?dha (?:ghante|ghanta)\b", "half an hour"),
    (r"\bdedh (?:ghante|ghanta)\b", "90 minutes"),
    (r"\bdhai (?:ghante|ghanta)\b", "150 minutes"),
    (r"\b(\d+) (?:ghante|ghanta)\b", r"\1 hours"),
    (r"\bsomvar\b", "monday"), (r"\bmangalvar\b", "tuesday"), (r"\bbudhvar\b", "wednesday"),
    (r"\b(?:guruvar|veervar)\b", "thursday"), (r"\bshukravar\b", "friday"),
    (r"\bshanivar\b", "saturday"), (r"\b(?:ravivar|itvaar)\b", "sunday"),
    (r"\b(?:zaroori|jaruri|zaruri)\b", "urgent"),
    (r"\b(?:add|daal|dal|likh|jod)\s*(?:karo|kar do|kardo|kar dena|do|dena|lo|o)\b", "add"),
    (r"\b(?:delete|remove|cancel|hata|mita)\s*(?:karo|kar do|kardo|kar dena|do|dena)\b", "delete"),
    (r"\bhatao\b", "delete"),
    (r"\b(?:ho gaya|ho gya|ho gayi|kar liya|kar li|kar diya|khatam)\b", "done"),
    (r"\b(?:dikhao|dikha do|batao|bata do)\b", "show"),
    (r"\b(?:shift|postpone|move|reschedule|aage)\s*(?:karo|kar do|kardo|kar dena)\b", "shift"),
    (r"\b(?:ko|ke|ka|ki)\b", " "),
]
_HINGLISH_LEFTOVER = re.compile(
    r"\b(?:karna|karni|krna|hai|hain|mujhe|mera|meri|mere|wala|wali|aur|se|mein|liye|tha"
    r"|thi|chahiye|lena|dena|jana|kya|kab|kuch)\b")

_FILLER_LEAD_RE = re.compile(
    r"^(?:(?:hey|hi|hello|ok|okay)\s+saarthi|saarthi|hey|hi|okay|ok|so|um+|uh+|hmm+|er+|erm"
    r"|well|alright|right|please|can you|could you|would you|will you|can u"
    r"|i want you to|i'd like you to)\b\s*")
_FILLER_ANY_RE = re.compile(r"\b(?:um+|uh+|hmm+|erm|please)\b")
_FILLER_TAIL_RE = re.compile(r"\s+(?:for me|thanks|thank you)$")


def _hour_words(t):
    """'at seven thirty pm' -> 'at 7:30 pm'. Only in time phrases, so a name like
    'read chapter four' keeps its words."""
    hours = "|".join(_HOUR_WORDS)
    minutes = {"fifteen": "15", "thirty": "30", "forty five": "45"}

    def clock(hour, mins):
        h = str(NUM_WORDS[hour])
        return f"{h}:{minutes[mins]}" if mins else h

    def hour_of(word):
        return int(word) if word.isdigit() else NUM_WORDS[word]

    # "half past three" -> "3:30", "quarter past 3" -> "3:15", "quarter to seven" -> "6:45"
    clock_word = rf"(\d{{1,2}}|{hours})"
    t = re.sub(rf"\bhalf past {clock_word}\b", lambda m: f"{hour_of(m[1])}:30", t)
    t = re.sub(rf"\b(?:a )?quarter past {clock_word}\b", lambda m: f"{hour_of(m[1])}:15", t)
    t = re.sub(rf"\b(?:a )?quarter to {clock_word}\b",
               lambda m: f"{(hour_of(m[1]) - 2) % 12 + 1}:45", t)

    t = re.sub(rf"\b(at|around|by|from|till|until|before|after)\s+({hours})"
               rf"(?:\s+(fifteen|thirty|forty five))?\b",
               lambda m: f"{m[1]} {clock(m[2], m[3])}", t)
    return re.sub(rf"\b({hours})(?:\s+(fifteen|thirty|forty five))?\s*(am|pm|o'?clock)\b",
                  lambda m: f"{clock(m[1], m[2])} {m[3]}", t)


def normalize(text):
    t = text.strip().lower().replace("’", "'")
    t = re.sub(r"\b([ap])\.\s?m\.?", r"\1m", t)                       # "6 p.m." -> "6pm"
    t = re.sub(r"\b(\d{1,2})[. ](\d{2})\s?(am|pm)\b", r"\1:\2 \3", t)  # "11.20 am" -> "11:20 am"
    t = re.sub(rf"\b(\d{{1,2}})\.([0-5]\d)\b(?!\s*{_UNIT})", r"\1:\2", t)  # "at 5.30" -> "at 5:30"
    t = re.sub(r"(?<=[a-z0-9])-(?=[a-z0-9])", " ", t)                 # "forty-five", "30-minute"
    t = re.sub(r"[\"“”()]", " ", t)
    t = re.sub(r"(?<!\d)[.,!?;:…]|[.,!?;:…](?!\d)", " ", t)           # keep 1.5 and 5:30
    t = re.sub(r"\s+", " ", t).strip()
    for pattern, replacement in _HINGLISH:
        t = re.sub(pattern, replacement, t)
    t = re.sub(r"\s+", " ", t).strip()
    previous = None
    while previous != t:
        previous = t
        t = _FILLER_LEAD_RE.sub("", t)
    t = _FILLER_ANY_RE.sub(" ", t)
    t = _FILLER_TAIL_RE.sub("", t)
    t = _hour_words(t)
    return re.sub(r"\s+", " ", t).strip()


def _segments(text):
    """The text as normalised segments, in order (see the module docstring, step 1)."""
    protected = _PROTECT_RE.sub(lambda m: m.group(0).replace(".", "\x00"), text)
    pieces = []
    for sentence in re.split(r"[.!?…]+", protected):
        sentence = sentence.replace("\x00", ".")
        for part in _CORRECTION_RE.split(sentence):
            pieces.extend(_SECOND_COMMAND_RE.split(part))
    segments = []
    for piece in pieces:
        seg = normalize(piece)
        if not seg or _PLEASANTRY_RE.fullmatch(seg):
            continue
        # "Mark gym. As done." — the second half belongs to the first.
        if segments and re.fullmatch(r"(?:as\s+)?(?:done|complete|completed|finished)", seg):
            segments[-1] += " " + seg
            continue
        segments.append(seg)
    return segments


_PLEASANTRY_RE = re.compile(
    r"thanks|thank you|that'?s it|that is it|that'?s all|that is all|cool|great|ok|okay|bye"
    r"|no|yes|yeah|sure")


# ── intents ───────────────────────────────────────────────────────────────────

# (intent, pattern, strip_leading_verb). The pattern that matches *earliest* in the
# segment wins; for a tie, the one listed first. A capture group, when there is one,
# is the text the task name is taken from.
_INTENTS = [(intent, re.compile(pattern), strip) for intent, pattern, strip in [
    ("show_tasks", r"\b(?:show|list|display|tell|give|read)\b(?:\s+me)?\b.*\b(?:tasks?|schedule"
                   r"|plans?|agenda|calendar|day|to ?dos?|reminders)\b", False),
    ("show_tasks", r"\bwhat(?:'s|s| is| are)?\s+(?:on|my|planned|scheduled|lined up|coming up"
                   r"|happening)\b", False),
    ("show_tasks", r"\bwhat do i have\b|\bwhat(?:'ve| have)? i got\b", False),
    ("show_tasks", r"\bdo i have (?:anything|any tasks?|something|stuff|plans)\b", False),
    ("show_tasks", r"^(?:anything|any (?:tasks?|plans?|meetings?|reminders?))\b", False),
    ("show_tasks", r"\b(?:tasks?|schedule|plan)\b.*\bshow$", False),

    ("delete_task", r"\b(?:delete|remove|cancel|drop|erase|scrap|get rid of|trash)\s+(.+)", False),
    ("delete_task", r"^(.+?)\s+(?:delete|remove|cancel)$", False),

    ("complete_task", r"\b(?:mark|tick|check)(?:\s+off)?\s+(.+?)\s+(?:as\s+)?"
                      r"(?:done|complete|completed|finished)\b", False),
    ("complete_task", r"\b(?:i(?:'ve| have|'m| am)?\s+)?(?:completed|finished|done|complete)"
                      r"(?:\s+with)?\s+(.+)", False),
    ("complete_task", r"^(.+?)\s+(?:is\s+|are\s+|has been\s+)?(?:done|completed|finished|complete)$",
     False),

    ("reschedule_task", r"\b(?:move|reschedule|shift|postpone|push|bump|delay|change|rearrange"
                        r"|prepone)\s+(.+)", False),
    ("reschedule_task", r"^(.+?)\s+(?:shift|postpone|move|reschedule)$", False),

    ("add_task", r"\b(?:add|create|make|schedule|set up|setup|set|book|plan|put|note down|note"
                 r"|jot down|log)\s+(?:(?:a|an|the)\s+)?(?:new\s+)?(?:task|reminder|todo|to do)\b\s*"
                 r"(?:(?:called|named|for|to|that says|saying|about)\s+)?(.+)", True),
    ("add_task", r"\b(?:add|create|schedule|set up|setup|book|put|note down|jot down)\s+(.+)", False),
    # Lazy `??`: the *first* "to" starts the name — "remind me to show the deck to Priya".
    ("add_task", r"\bremind me\s+(?:.*?\s)??to\s+(.+)", True),
    ("add_task", r"\bremind me (?:about|of)\s+(.+)", False),
    ("add_task", r"\bi(?:'d| would)? (?:need|have|want|should|must|gotta|got|like|wanna|plan)\s+to\s+(.+)",
     True),
    ("add_task", r"\bi(?:'ve| have) got to\s+(.+)", True),
    ("add_task", r"\bi (?:should|must|need|gotta|wanna)\s+(.+)", True),
    ("add_task", r"\bi have (?:a |an |my )?(.+)", False),
    ("add_task", r"^(.+?)\s+add$", False),
]]


def _intent(seg):
    """(intent, name text, strip_leading_verb) for the earliest-matching pattern, or None."""
    best = None
    for order, (intent, pattern, strip) in enumerate(_INTENTS):
        m = pattern.search(seg)
        if m and (best is None or m.start() < best[0]):
            best = (m.start(), order, intent, m.group(1) if m.groups() else None, strip)
    return None if best is None else best[2:]


# ── names ─────────────────────────────────────────────────────────────────────

_LIST_RE = re.compile(r"\b(?:on|to|in|into|onto)\s+(?:my|the)\s+(?:calendar|schedule|list|tasks?"
                      r"|to ?do(?: list)?|planner|agenda|reminders?)\b")
# Words that belong to the field after them: "*for* 2 hours", "*at* 5 pm", "*due* friday".
_LEAD_WORDS = {"on", "for", "by", "before", "due", "until", "till", "at", "around", "from",
               "after", "the", "about", "roughly", "approximately", "and", "is", "will",
               "it'll", "take", "takes", "lasting", "of", "deadline", "date", "like", "with",
               "should", "would", "might", "can", "that", "which", "its", "it's", "also",
               "then", "be"}
_IT_FOLLOW = {"will", "would", "should", "might", "takes", "take", "is"}
_LEADING_JUNK_RE = re.compile(
    r"^(?:(?:the|my|a|an|our|to|for|and|also|then|some|that|is|of)\s+)+"
    # "delete the reminder about the electricity bill" names the bill, not the reminder
    r"|^(?:reminder|task|event|note)\s+(?:about|for|to|called|named|on)\s+")
_TRAILING_JUNK_RE = re.compile(
    r"(?:\s+(?:and|on|at|for|in|by|to|with|the|also|then|which|is|should|will|would|take|takes"
    r"|around|about|due|before|until|till|from|of|a|an|my|that|be|so|no|actually|ok|okay"
    r"|karna|karni|krna|jana|jaana|hai|hain|hoga|hogi|karo|kar do|kar|lena|dena"
    r"|task|tasks|reminder|todo))+$")
_VAGUE_NAMES = {"it", "that", "this", "something", "anything", "one", "them"}
_SUSPICIOUS_NAME_RE = re.compile(
    rf"\b(?:{'|'.join(MONTH_NAMES)}|week|weekend|noon|midnight|morning|evening|afternoon|tonight"
    r"|today|tomorrow|yesterday|o'?clock|am|pm|hours?|minutes?|priority|deadline|due|actually"
    r"|baje|kal|aaj|past|quarter|half|reminder|tasks?|schedule|calendar)\b|\b\d+(?:st|nd|rd|th)\b")
# A question is almost never an "add": "Any tasks for today?" read as one means a
# show query the rules did not recognise.
_QUESTION_RE = re.compile(r"\?\s*$|^\s*(?:what|any|anything|do|does|is|are|when|how|which|who)\b",
                          re.IGNORECASE)


def _extend_left(t, start):
    """Move a span's start left over the lead words that belong to it."""
    absorbed = None
    while True:
        m = re.search(r"(\S+)\s*$", t[:start])
        if not m:
            return start
        word = m[1]
        if word in _LEAD_WORDS or (word == "it" and absorbed in _IT_FOLLOW):
            absorbed, start = word, m.start(1)
        else:
            return start


def _field_spans(t):
    spans = [(s, e) for s, e, _ in _deadline_spans(t)]
    spans += [(m.start(), m.end()) for m in _DATE_RE.finditer(t)]
    spans += [(s, e) for s, e, _ in _time_spans(t)]
    spans += [(s, e) for s, e, _ in _relative_spans(t)]
    spans += [(s, e) for s, e, _ in _duration_spans(t)]
    span = _range(t)
    if span:
        spans.append(span[:2])
    for regex in (_DAYPART_RE, _PRIORITY_RE, _RIGID_TRUE_RE, _RIGID_FALSE_RE, _LIST_RE, _RECUR_RE):
        spans += [(m.start(), m.end()) for m in regex.finditer(t)]
    return spans


def _strip_fields(t):
    """The text with every field span (and its lead words) removed."""
    return re.sub(r"\s+", " ", _blank(t, [(_extend_left(t, s), e) for s, e in _field_spans(t)])).strip()


def clean_task_name(s, strip_leading_verb=False):
    s = _strip_fields(s)
    previous = None
    while previous != s:
        previous = s
        s = _LEADING_JUNK_RE.sub("", s)
        s = _TRAILING_JUNK_RE.sub("", s).strip()
    if strip_leading_verb:
        # "I need to finish my report" names the task "report".
        stripped = re.sub(r"^(?:finish|do|work on|complete)\s+(?:(?:the|my)\s+)?", "", s)
        s = stripped or s
    return s or None


def _restore_case(name, raw):
    """Put back the user's capitals ("Rahul", "French", "DBMS") and capitalise the first
    letter. A capital at the start of a sentence says nothing, so it is ignored."""
    cased = {}
    for m in re.finditer(r"[A-Za-z0-9][A-Za-z0-9']*", raw):
        word = m.group(0)
        before = raw[:m.start()].rstrip()
        # "Dr. Mehta": the dot after a title or a.m./p.m. does not start a sentence.
        sentence_start = not before or (before[-1] in ".!?" and not re.search(
            r"\b(?:dr|mr|mrs|ms|st|prof|sr|jr|[ap]\.\s?m)\.$", before, re.IGNORECASE))
        if word != word.lower() and (not sentence_start or (word.isupper() and len(word) > 1)):
            cased.setdefault(word.lower(), word)
    words = [cased.get(w, "I" if w == "i" else w) for w in name.split()]
    out = " ".join(words)
    return out[:1].upper() + out[1:]


# ── putting it together ───────────────────────────────────────────────────────

def _empty(raw) -> dict:
    return {"intent": "unknown", "task_name": None, "date": None, "time": None,
            "deadline": None, "duration_minutes": None, "priority": None,
            "rigid": None, "multiple": None, "raw_text": raw}


def _fields(seg, intent=None):
    """Field words found in one segment. A move's new time is the part after "to"."""
    if intent in ("delete_task", "complete_task"):
        # "Delete my 5 pm meeting": the time only helps say which task; it is not a
        # new deadline. The name and the matcher do the identifying.
        return {}
    where = seg
    if intent == "reschedule_task" and " to " in f" {seg} ":
        where = f" {seg} ".rsplit(" to ", 1)[-1].strip()
        if where[:1].isdigit():
            where = f"at {where}"         # "push my meeting to 4" -> a time
    fields = {"date": extract_date(where), "time": extract_time(where),
              "deadline": extract_deadline(where)}
    if intent != "show_tasks":
        span = _range(seg)
        fields.update(duration_minutes=extract_duration(seg) or (span[3] if span else None),
                      priority=extract_priority(seg), rigid=extract_rigid(seg))
    return fields


_DETAIL_WORDS_RE = re.compile(
    r"\b(?:actually|no|make|it|change|to|instead|the|deadline|is|its|it's|due|for|and|also|then"
    r"|set|let's|lets|say|at|on|by|should|be|will|take|it'll|about|around|of|as|done|wait|sorry"
    r"|mean|i)\b")


def analyze(text):
    """(parsed, reason). `reason` is None when the rules are confident, else why not:
    the LLM fallback is asked only then."""
    out = _empty(text)
    segments = _segments(text)
    if not segments:
        return out, None

    intents = [_intent(seg) for seg in segments]
    commands = [i for i, found in enumerate(intents) if found]

    found = intents[commands[0]] if commands else None
    reason = None
    if found:
        index = commands[0]
        intent, name_text, strip_verb = found
    else:
        # No verb, but a day or time and something else: "Gym tomorrow at 5 pm",
        # "kal 5 baje meeting". In a task app that is an add; the user confirms it.
        index = next((i for i, seg in enumerate(segments)
                      if (extract_date(seg) or extract_time(seg) or extract_deadline(seg))
                      and _strip_fields(seg)), None)
        if index is None:
            return out, "unknown_intent"
        intent, name_text, strip_verb = "add_task", segments[index], False
        reason = "no_verb"                # likely right, but worth a second opinion

    out["intent"] = intent
    if intent == "reschedule_task" and name_text:
        name_text = re.split(r"\s(?:to|from|until|till|by)\s", f"{name_text} ", maxsplit=1)[0]
    if intent != "show_tasks" and name_text:
        name = clean_task_name(name_text, strip_verb)
        out["task_name"] = _restore_case(name, text) if name else None

    # Fields from every segment, in the order spoken; a later value wins.
    for i, seg in enumerate(segments):
        if i != index and intents[i]:
            continue                      # another command; see "multiple" below
        for key, value in _fields(seg, intent if i == index else None).items():
            if value is not None:
                out[key] = value
        if i != index and not intents[i]:
            leftover = _DETAIL_WORDS_RE.sub(" ", _strip_fields(seg)).strip()
            if leftover and re.match(r"(?:and|also|plus)\b", seg):
                out["multiple"] = True    # "Delete gym. And also the report."
            elif leftover:
                reason = reason or "unparsed_sentence"

    if len(commands) > 1:
        out["multiple"] = True

    name = (out["task_name"] or "").lower()
    if out["multiple"]:
        reason = "multiple_commands"
    elif intent != "show_tasks" and not name:
        reason = "no_task_name"
    elif name in _VAGUE_NAMES:
        reason = "vague_task_name"
    elif _SUSPICIOUS_NAME_RE.search(name):
        reason = "leftover_words_in_name"
    elif any(_HINGLISH_LEFTOVER.search(seg) for seg in segments):
        reason = "hinglish_leftovers"
    elif intent == "add_task" and (text.rstrip().endswith("?") or _QUESTION_RE.search(segments[0])):
        # Checked on the normalised text: in "do ghante padhai add karo", "do" is "two".
        reason = "question_read_as_add"
    return out, reason


def parse_command(text):
    return analyze(text)[0]


def needs_fallback(text):
    """Why the rules are unsure of `text`, or None when they are confident."""
    return analyze(text)[1]

"""Pins what the voice parser makes of real sentences.

The first group are the few-shot examples and tasks.csv rows from Sahil's prototype;
the second group are the sentences that broke it before it was ported — each was
wrong in the original and is fixed in voice/command_parser.py.
"""
import pytest

from voice.command_parser import analyze, extract_duration, parse_command


def parsed(text):
    """The parse with empty fields dropped, so each case lists only what matters."""
    out = parse_command(text)
    out.pop("raw_text")
    return {k: v for k, v in out.items() if v is not None}


# ── Sahil's examples ──────────────────────────────────────────────────────────

@pytest.mark.parametrize("text, expected", [
    ("Add my database assignment tomorrow at 3 PM with high priority",
     {"intent": "add_task", "task_name": "Database assignment", "date": "tomorrow",
      "time": "3 PM", "priority": "high"}),
    ("Move my gym session to Saturday at 7 PM.",
     {"intent": "reschedule_task", "task_name": "Gym session", "date": "saturday", "time": "7 PM"}),
    ("Schedule capstone meeting tomorrow at 11.20 a.m. for one hour, high priority, due Friday",
     {"intent": "add_task", "task_name": "Capstone meeting", "date": "tomorrow", "time": "11:20 AM",
      "deadline": "friday", "duration_minutes": 60, "priority": "high"}),
    ("Add gym session on saturday at 7 PM for an hour and a half, low priority",
     {"intent": "add_task", "task_name": "Gym session", "date": "saturday", "time": "7 PM",
      "duration_minutes": 90, "priority": "low"}),
    ("Mark database assignment as done",
     {"intent": "complete_task", "task_name": "Database assignment"}),
    ("Delete the gym session",
     {"intent": "delete_task", "task_name": "Gym session"}),
])
def test_prototype_examples(text, expected):
    assert parsed(text) == expected


# ── Sentences the prototype got wrong ─────────────────────────────────────────

def test_show_tasks_keeps_its_date():
    assert parsed("Show me all my tasks for tomorrow.") == {"intent": "show_tasks", "date": "tomorrow"}


def test_show_tasks_without_a_date_means_today_later():
    assert parsed("show my schedule") == {"intent": "show_tasks"}


@pytest.mark.parametrize("text, minutes", [
    ("it will take half an hour", 30),             # was 90: "an hour" + "half an hour"
    ("for an hour and a half", 90),                # was 60
    ("for one hour and a half", 90),
    ("for two and a half hours", 150),
    ("for 2 hours and a half", 150),
    ("for an hour", 60),
    ("for 1 hour 30 minutes", 90),
    ("for forty five minutes", 45),
    ("for 2 hours", 120),
    ("no duration here", None),
])
def test_durations(text, minutes):
    assert extract_duration(text) == minutes


def test_number_words_do_not_stay_in_the_task_name():
    assert parsed("Add a task called read chapter four for an hour and a half") == {
        "intent": "add_task", "task_name": "Read chapter four", "duration_minutes": 90}


def test_for_without_a_duration_stays_in_the_task_name():
    assert parsed("add go for a walk at 6 pm")["task_name"] == "Go for a walk"


def test_next_weekday_keeps_next_and_leaves_the_name_alone():
    assert parsed("Add gym next friday at 6 pm") == {
        "intent": "add_task", "task_name": "Gym", "date": "next friday", "time": "6 PM"}


def test_leading_verbs_are_not_part_of_the_name():
    assert parsed("I need to finish my database assignment before Friday and it will take about two hours.") == {
        "intent": "add_task", "task_name": "Database assignment", "deadline": "friday",
        "duration_minutes": 120}


def test_start_and_deadline_are_kept_apart():
    assert parsed("Remind me to do physics revision on Monday at 5 PM for 2 hours before Wednesday") == {
        "intent": "add_task", "task_name": "Physics revision", "date": "monday", "time": "5 PM",
        "deadline": "wednesday", "duration_minutes": 120}


def test_deadline_with_next():
    assert parsed("add report due next monday")["deadline"] == "next monday"


def test_midnight_is_reported_as_said():
    # Converting 12 AM to 00:00 is the resolver's job; see test_voice_resolver.py.
    assert parsed("Add study session at 12 am")["time"] == "12 AM"


def test_nonsense_is_unknown():
    assert parsed("the weather is nice") == {"intent": "unknown"}


def test_empty_text_is_unknown():
    assert parsed("   ") == {"intent": "unknown"}


# ── Sentences: a full stop ends a sentence, it does not end the command ──────
# The prototype stopped reading at the first full stop; the first port joined every
# sentence into one, so the next sentence leaked into the task name.

@pytest.mark.parametrize("text, expected", [
    ("Add report. It's due on Friday.",
     {"intent": "add_task", "task_name": "Report", "deadline": "friday"}),
    ("Add report. The deadline is Friday.",
     {"intent": "add_task", "task_name": "Report", "deadline": "friday"}),
    ("Mark gym as done. Thanks.", {"intent": "complete_task", "task_name": "Gym"}),
    ("Mark gym. As done.", {"intent": "complete_task", "task_name": "Gym"}),
    ("Add gym. 2 hours.", {"intent": "add_task", "task_name": "Gym", "duration_minutes": 120}),
    ("Add gym.Tomorrow at 5pm",
     {"intent": "add_task", "task_name": "Gym", "date": "tomorrow", "time": "5 PM"}),
    ("Add gym...tomorrow", {"intent": "add_task", "task_name": "Gym", "date": "tomorrow"}),
    ("Move gym. To Saturday at 7 PM.",
     {"intent": "reschedule_task", "task_name": "Gym", "date": "saturday", "time": "7 PM"}),
    ("Show my tasks. For tomorrow.", {"intent": "show_tasks", "date": "tomorrow"}),
])
def test_sentences_after_a_full_stop_are_read(text, expected):
    assert parsed(text) == expected


def test_a_later_sentence_corrects_an_earlier_one():
    assert parsed("Add gym tomorrow. Actually make it Saturday.")["date"] == "saturday"
    assert parsed("Add gym tomorrow, actually no, Saturday")["date"] == "saturday"


def test_dots_that_are_not_sentence_ends():
    assert parsed("Add gym for 1.5 hours.")["duration_minutes"] == 90
    assert parsed("Add gym at 5.30.")["time"] == "5:30"
    assert parsed("Add Dr. Mehta appointment on Friday")["task_name"] == "Dr Mehta appointment"


def test_two_commands_are_flagged_not_merged():
    out, reason = analyze("Add gym tomorrow and delete the report")
    assert (out["intent"], out["task_name"], out["multiple"]) == ("add_task", "Gym", True)
    assert reason == "multiple_commands"


# ── Names ─────────────────────────────────────────────────────────────────────

@pytest.mark.parametrize("text, name", [
    ("Add meeting with Rahul at noon", "Meeting with Rahul"),       # field removed mid-name
    ("add learn French", "Learn French"),                            # the user's capitals kept
    ("Add DBMS assignment due Thursday", "DBMS assignment"),
    ("Add a 30 minute walk", "Walk"),                                # duration out of the name
    ("Add complete the blood test", "Complete the blood test"),      # earliest verb wins
    ("Remind me to show the deck to Priya on Friday", "Show the deck to Priya"),
    ("Cancel tomorrow's gym", "Gym"),
    ("Add learn guitar for 30 mins every day", "Learn guitar"),
    ("Delete the reminder about the electricity bill", "Electricity bill"),
    ("Add 5 a side football on Sunday", "5 a side football"),        # a bare number is no time
])
def test_task_names(text, name):
    assert parse_command(text)["task_name"] == name


# ── Wording the first port did not know ───────────────────────────────────────

@pytest.mark.parametrize("text, intent", [
    ("What do I have tomorrow", "show_tasks"),         # was an add with no name
    ("Do I have anything on Monday", "show_tasks"),
    ("What's coming up tomorrow", "show_tasks"),
    ("I finished the gym session", "complete_task"),
    ("Gym done", "complete_task"),
    ("Push gym to tomorrow", "reschedule_task"),
    ("Change gym to 8 PM", "reschedule_task"),
    ("Get rid of the gym task", "delete_task"),
    ("Put gym on my calendar for Friday", "add_task"),
    ("Gym tomorrow at 5 pm", "add_task"),               # no verb, but a day and a time
])
def test_intents(text, intent):
    assert parse_command(text)["intent"] == intent


@pytest.mark.parametrize("text, field, value", [
    ("Add reading for twenty five minutes", "duration_minutes", 25),     # was 5
    ("Remind me to call mom in 2 hours", "time", "in 120 minutes"),      # a start, not a length
    ("Remind me to call mom in 2 hours", "duration_minutes", None),
    ("Add meeting with Rahul at noon", "time", "12 PM"),
    ("Add gym at 7 in the evening", "time", "7 PM"),
    ("add gym tomorrow morning", "time", "morning"),
    ("Add workout at quarter to seven", "time", "6:45"),
    ("Add report due December 3rd", "deadline", "december 3"),
    ("Add project review on 3rd December", "date", "december 3"),
    ("Add report due on the 28th", "deadline", "28th"),
    ("Add assignment due in 3 days", "deadline", "in 3 days"),
    ("Add submit form in a week", "date", "in 7 days"),
    ("Add revision next week", "date", "next week"),
    ("Add meeting on Friday from 2 to 3", "duration_minutes", 60),
    ("Add tax filing, it's urgent", "priority", "high"),
    ("Add cleanup, not urgent", "priority", "low"),
])
def test_fields(text, field, value):
    assert parse_command(text)[field] == value


@pytest.mark.parametrize("text, expected", [
    ("kal gym add karo", {"intent": "add_task", "task_name": "Gym", "date": "tomorrow"}),
    ("Add gym kal shaam 7 baje",
     {"intent": "add_task", "task_name": "Gym", "date": "tomorrow", "time": "7 PM"}),
    ("gym ho gaya", {"intent": "complete_task", "task_name": "Gym"}),
    ("report delete kar do", {"intent": "delete_task", "task_name": "Report"}),
    ("aaj ke tasks dikhao", {"intent": "show_tasks", "date": "today"}),
    ("do ghante padhai add karo",
     {"intent": "add_task", "task_name": "Padhai", "duration_minutes": 120}),
])
def test_basic_hinglish(text, expected):
    assert parsed(text) == expected


# ── When the rules ask for a second opinion ───────────────────────────────────

@pytest.mark.parametrize("text, reason", [
    ("Add gym tomorrow at 7 PM", None),
    ("Mark gym as done", None),
    ("the weather is nice", "unknown_intent"),
    ("parso report submit karna hai", "hinglish_leftovers"),
    ("Gym tomorrow at 5 pm", "no_verb"),
    ("Do I need to add gym?", "question_read_as_add"),
    ("Add it", "vague_task_name"),
    ("Delete gym. And also the report.", "multiple_commands"),
])
def test_fallback_reasons(text, reason):
    assert analyze(text)[1] == reason

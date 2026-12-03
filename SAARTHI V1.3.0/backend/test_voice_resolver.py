"""Pins how spoken dates, times and priorities become task fields, and the read-back.

Every test runs against one fixed instant — Friday 23 October 2026, 14:30 IST — so
"friday" and "tomorrow" mean the same thing whatever day the suite runs.
"""
from datetime import date, datetime, time

import pytest

from core.tz import IST
from voice.command_parser import parse_command
from voice.replies import build_reply
from voice.resolver import parse_time, resolve, resolve_day, resolve_time

NOW = datetime(2026, 10, 23, 14, 30, tzinfo=IST)   # a Friday


def at(day, hour, minute=0):
    return datetime(2026, 10, day, hour, minute, tzinfo=IST)


def resolved(text):
    return resolve(parse_command(text), NOW)


# ── times ─────────────────────────────────────────────────────────────────────

@pytest.mark.parametrize("text, expected", [
    ("3 PM", time(15, 0)),
    ("11:20 AM", time(11, 20)),
    ("12 AM", time(0, 0)),       # midnight, not noon
    ("12 PM", time(12, 0)),
    ("18:30", time(18, 30)),
    ("13 PM", None),
    ("25:00", None),
    (None, None),
])
def test_parse_time(text, expected):
    assert parse_time(text) == expected


# ── days ──────────────────────────────────────────────────────────────────────

@pytest.mark.parametrize("word, expected", [
    ("today", date(2026, 10, 23)),
    ("tonight", date(2026, 10, 23)),
    ("tomorrow", date(2026, 10, 24)),
    ("day after tomorrow", date(2026, 10, 25)),
    ("monday", date(2026, 10, 26)),
    ("thursday", date(2026, 10, 29)),
    ("friday", date(2026, 10, 23)),        # today still counts with no time named
    ("this friday", date(2026, 10, 23)),
    ("next friday", date(2026, 10, 30)),   # the Friday of next week
    ("next monday", date(2026, 10, 26)),
    ("someday", None),
])
def test_resolve_day(word, expected):
    assert resolve_day(word, NOW) == expected


def test_a_weekday_whose_time_has_passed_means_next_week():
    assert resolve_day("friday", NOW, time(9, 0)) == date(2026, 10, 30)
    assert resolve_day("friday", NOW, time(18, 0)) == date(2026, 10, 23)


def test_next_weekday_is_measured_from_next_monday():
    monday = datetime(2026, 10, 26, 9, 0, tzinfo=IST)
    assert resolve_day("friday", monday) == date(2026, 10, 30)
    assert resolve_day("next friday", monday) == date(2026, 11, 6)


# ── full sentences → task fields ──────────────────────────────────────────────

def test_date_and_time_become_the_deadline():
    r = resolved("Add my database assignment tomorrow at 3 PM with high priority")
    assert r.deadline == at(24, 15)
    assert r.spoken_at is None
    assert r.priority == 5


def test_deadline_word_alone_means_end_of_that_day():
    r = resolved("I need to finish my database assignment before Friday and it will take about two hours.")
    assert r.deadline == at(23, 23, 59)


def test_time_attached_to_a_deadline():
    assert resolved("add report by friday at 5 pm").deadline == at(23, 17)


def test_named_start_is_kept_beside_a_separate_deadline():
    r = resolved("Remind me to do physics revision on Monday at 5 PM for 2 hours before Wednesday")
    assert r.deadline == at(28, 23, 59)
    assert r.spoken_at == at(26, 17)


def test_a_deadline_never_falls_before_the_start_named():
    # Said on a Friday: "friday" alone would be today, before tomorrow's start.
    r = resolved("Schedule capstone meeting tomorrow at 11.20 a.m. for one hour, due Friday")
    assert r.spoken_at == at(24, 11, 20)
    assert r.deadline == at(30, 23, 59)


def test_a_time_that_has_passed_today_means_tomorrow():
    assert resolved("Add study session at 12 am").deadline == at(24, 0)
    assert resolved("Add call at 9 am").deadline == at(24, 9)
    assert resolved("Add call at 6 pm").deadline == at(23, 18)


def test_no_date_means_no_deadline():
    r = resolved("add laundry it will take half an hour")
    assert r.deadline is None and r.spoken_at is None and r.priority is None


@pytest.mark.parametrize("word, level", [("low", 2), ("medium", 3), ("high", 5)])
def test_priority_words_map_to_the_apps_scale(word, level):
    assert resolved(f"add report {word} priority").priority == level


def test_show_tasks_resolves_its_day():
    assert resolved("show my tasks for tomorrow").day == date(2026, 10, 24)


# ── read-back ─────────────────────────────────────────────────────────────────

def reply(text, **kwargs):
    parsed = parse_command(text)
    return build_reply(parsed, resolve(parsed, NOW), NOW, **kwargs)


def test_reply_for_a_new_task():
    assert reply("Add my database assignment tomorrow at 3 PM for 2 hours with high priority") == (
        "Adding Database assignment, due tomorrow at 3 PM, for 2 hours, high priority.")


def test_reply_omits_the_time_for_an_end_of_day_deadline():
    assert reply("add report due monday") == "Adding Report, due Monday."


def test_reply_asks_before_deleting():
    assert reply("delete gym", matched_title="Gym session") == "Delete Gym session?"


def test_reply_when_nothing_matches():
    assert reply("delete gym") == "I couldn't find a task called Gym."


def test_reply_for_a_reschedule():
    assert reply("move gym to saturday at 7 pm", matched_title="Gym session") == (
        "Moving Gym session to tomorrow at 7 PM.")


def test_schedule_summary():
    items = [("physics revision", at(24, 21)), ("gym", at(24, 19))]
    assert reply("show my tasks for tomorrow", day_items=items) == (
        "You have 2 tasks tomorrow: gym at 7 PM, physics revision at 9 PM.")


def test_empty_schedule_summary():
    assert reply("what are my tasks on monday") == "You have nothing scheduled on Monday."


def test_unknown_reply():
    assert reply("the weather is nice").startswith("Sorry")


def test_show_tasks_has_no_deadline():
    r = resolved("show my tasks for tomorrow")
    assert r.deadline is None and r.spoken_at is None


# ── words added after the first port ─────────────────────────────────────────

@pytest.mark.parametrize("word, expected", [
    ("in 3 days", date(2026, 10, 26)),
    ("december 3", date(2026, 12, 3)),
    ("october 1", date(2027, 10, 1)),       # already gone this year
    ("28th", date(2026, 10, 28)),
    ("1st", date(2026, 11, 1)),             # this month's has passed
    ("31st", date(2026, 10, 31)),
    ("2026-12-03", date(2026, 12, 3)),      # how the LLM fallback writes a date
    ("this week", date(2026, 10, 25)),      # as a deadline: by the end of it
    ("next week", date(2026, 11, 1)),
    ("this weekend", date(2026, 10, 25)),
    ("next weekend", date(2026, 11, 1)),
])
def test_resolve_more_days(word, expected):
    assert resolve_day(word, NOW) == expected


def test_a_week_word_starts_on_its_first_day_when_asked():
    assert resolve_day("next week", NOW, first=True) == date(2026, 10, 26)
    assert resolve_day("this weekend", NOW, first=True) == date(2026, 10, 24)
    assert resolve_day("this week", NOW, first=True) == date(2026, 10, 23)   # today, not Monday


@pytest.mark.parametrize("word, day, expected", [
    ("7", None, time(19, 0)),                    # 14:30 now: 7 PM is the next 7
    ("11", None, time(23, 0)),                   # 11 AM has gone
    ("3", None, time(15, 0)),
    ("2", None, time(14, 0)),                    # never 2 AM; resolve() rolls it to tomorrow
    ("12", None, time(12, 0)),                   # noon, never midnight
    ("7", date(2026, 10, 24), time(7, 0)),       # on a later day: 6-11 are mornings
    ("3", date(2026, 10, 24), time(15, 0)),      # ...and 12-5 afternoons
    ("08:30", None, time(8, 30)),                # a leading zero is the 24-hour clock
    ("18:30", None, time(18, 30)),
    ("morning", None, time(9, 0)),
    ("evening", None, time(19, 0)),
])
def test_resolve_time(word, day, expected):
    assert resolve_time(word, NOW, day) == expected


def test_a_relative_time_counts_from_now():
    assert resolved("Remind me to call mom in 2 hours").deadline == at(23, 16, 30)


def test_a_bare_hour_that_has_passed_today_means_tomorrow():
    assert resolved("Add lunch at 1:30").deadline == at(24, 13, 30)


def test_a_part_of_the_day_sets_the_time():
    assert resolved("add gym tomorrow morning").deadline == at(24, 9)


def test_show_tasks_for_a_week_starts_at_its_first_day():
    assert resolved("show my tasks for next week").day == date(2026, 10, 26)


def test_reply_for_two_commands_at_once():
    assert reply("Delete gym. And also the report.", matched_title="Gym session") == (
        "One at a time: Delete Gym session? Then tell me the next one.")


def test_no_one_at_a_time_when_nothing_matched():
    assert reply("Delete gym. And also the report.") == "I couldn't find a task called Gym."

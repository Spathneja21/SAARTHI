"""Pins how a spoken task name is matched to the user's tasks."""
from dataclasses import dataclass

from voice.matcher import match_tasks, score


@dataclass
class Task:
    title: str


TASKS = [Task("Gym session"), Task("Database assignment"), Task("Email professor"),
         Task("Physics revision")]


def titles(spoken, tasks=TASKS):
    return [task.title for task, _ in match_tasks(spoken, tasks)]


def test_exact_name_ignoring_case_and_articles():
    assert score("the gym session", "Gym session") == 1.0


def test_short_form_of_a_title():
    assert titles("gym") == ["Gym session"]


def test_a_mishearing_still_matches():
    assert titles("jim session") == ["Gym session"]


def test_unrelated_words_do_not_match():
    assert titles("buy groceries") == []


def test_best_match_comes_first_and_results_are_capped():
    many = [Task("Gym"), Task("Gym session"), Task("Gym legs"), Task("Gym arms")]
    found = titles("gym", many)
    assert found[0] == "Gym" and len(found) == 3


def test_no_name_matches_nothing():
    assert titles(None) == [] and titles("") == []


def test_spoken_numbers_match_digits():
    # Recognisers write "three" or "3" unpredictably; both must find "Task 3".
    numbered = [Task("Task 3"), Task("Task 31"), Task("Read chapter four")]
    assert titles("three", numbered)[0] == "Task 3"
    assert titles("read chapter 4", numbered) == ["Read chapter four"]

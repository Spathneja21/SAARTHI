"""Pins when the LLM fallback is asked, and that a bad answer can never beat the rules.

No network: `_post` (the one function that does HTTP) is replaced by a fake that
returns a canned reply, raises, or fails the test if it is called at all.
"""
import asyncio
import json
from datetime import datetime

import pytest
import requests

from core.tz import IST
from voice import llm_fallback
from voice.llm_fallback import parse_voice

NOW = datetime(2026, 11, 25, 10, 0, tzinfo=IST)   # a Wednesday

UNSURE = "parso report submit karna hai"           # rules flag hinglish_leftovers
CONFIDENT = "Add gym tomorrow at 7 PM"


ALL_SETTINGS = [f"{prefix}{name}" for prefix in ("VOICE_LLM_", "VOICE_LLM_BACKUP_")
                for name in ("BASE_URL", "API_KEY", "MODEL")]


@pytest.fixture(autouse=True)
def no_real_providers(monkeypatch):
    # A machine with real keys in its environment must not leak them into a test.
    for name in ALL_SETTINGS:
        monkeypatch.delenv(name, raising=False)


@pytest.fixture
def configured(monkeypatch):
    monkeypatch.setenv("VOICE_LLM_BASE_URL", "https://llm.example/v1")
    monkeypatch.setenv("VOICE_LLM_API_KEY", "test-key")
    monkeypatch.setenv("VOICE_LLM_MODEL", "test-model")


@pytest.fixture
def backup(monkeypatch):
    monkeypatch.setenv("VOICE_LLM_BACKUP_BASE_URL", "https://backup.example/v1")
    monkeypatch.setenv("VOICE_LLM_BACKUP_API_KEY", "backup-key")
    monkeypatch.setenv("VOICE_LLM_BACKUP_MODEL", "backup-model")


def fake_reply(monkeypatch, content=None, error=None, calls=None):
    """Make the fake endpoint answer `content` (a dict is sent as JSON) or raise `error`."""
    def post(url, headers, body, timeout):
        if calls is not None:
            calls.append({"url": url, "headers": headers, "body": body})
        if error:
            raise error
        text = json.dumps(content) if isinstance(content, dict) else content
        return {"choices": [{"message": {"content": text}}]}
    monkeypatch.setattr(llm_fallback, "_post", post)


def never_called(monkeypatch):
    def post(*args, **kwargs):
        raise AssertionError("the LLM should not have been asked")
    monkeypatch.setattr(llm_fallback, "_post", post)


def run(text):
    return asyncio.run(parse_voice(text, NOW))


GOOD = {"intent": "add_task", "task_name": "submit report", "date": "day after tomorrow",
        "time": None, "deadline": None, "duration_minutes": None, "priority": None}


# ── when it is asked ──────────────────────────────────────────────────────────

def test_off_without_configuration(monkeypatch):
    never_called(monkeypatch)
    parsed, source = run(UNSURE)
    assert source == "rules" and parsed["intent"] == "add_task"


def test_not_asked_when_the_rules_are_confident(configured, monkeypatch):
    never_called(monkeypatch)
    assert run(CONFIDENT)[1] == "rules"


def test_not_asked_for_two_commands_at_once(configured, monkeypatch):
    never_called(monkeypatch)
    parsed, source = run("Delete gym. And also the report.")
    assert source == "rules" and parsed["multiple"]


def test_asked_when_the_rules_are_unsure(configured, monkeypatch):
    calls = []
    fake_reply(monkeypatch, GOOD, calls=calls)
    parsed, source = run(UNSURE)
    assert source == "llm"
    assert parsed["task_name"] == "Submit report"          # first letter capitalised
    assert parsed["date"] == "day after tomorrow"
    assert parsed["raw_text"] == UNSURE
    assert calls[0]["url"] == "https://llm.example/v1/chat/completions"
    assert calls[0]["headers"]["Authorization"] == "Bearer test-key"
    assert calls[0]["body"]["messages"][1]["content"] == UNSURE
    assert "Wednesday 25 November 2026" in calls[0]["body"]["messages"][0]["content"]


def test_no_key_sends_no_authorization_header(configured, monkeypatch):
    # Self-hosted Ollama takes no key.
    monkeypatch.delenv("VOICE_LLM_API_KEY")
    calls = []
    fake_reply(monkeypatch, GOOD, calls=calls)
    run(UNSURE)
    assert "Authorization" not in calls[0]["headers"]


# ── a bad answer never beats the rules ────────────────────────────────────────

@pytest.mark.parametrize("error", [
    requests.Timeout("slow"),
    requests.ConnectionError("down"),
    requests.HTTPError("429 Too Many Requests"),
])
def test_network_trouble_falls_back_to_the_rules(configured, monkeypatch, error):
    fake_reply(monkeypatch, error=error)
    parsed, source = run(UNSURE)
    assert source == "rules" and parsed["intent"] == "add_task"


@pytest.mark.parametrize("content", [
    "not json at all",
    "[1, 2, 3]",
    {"intent": "order_pizza", "task_name": "pizza"},            # not an intent we have
    {"intent": "add_task", "task_name": None},                  # a task with no name
    {"intent": "delete_task", "task_name": "   "},
])
def test_an_unusable_answer_falls_back_to_the_rules(configured, monkeypatch, content):
    fake_reply(monkeypatch, content)
    assert run(UNSURE)[1] == "rules"


def test_values_that_do_not_check_out_are_dropped(configured, monkeypatch):
    fake_reply(monkeypatch, {
        "intent": "add_task", "task_name": "Submit report",
        "date": "someday", "time": "25 o'clock", "deadline": "2026-02-30",
        "duration_minutes": 99999, "priority": "extreme",
    })
    parsed, source = run(UNSURE)
    assert source == "llm" and parsed["task_name"] == "Submit report"
    assert all(parsed[key] is None for key in
               ("date", "time", "deadline", "duration_minutes", "priority"))


def test_values_in_every_accepted_form(configured, monkeypatch):
    fake_reply(monkeypatch, {
        "intent": "add_task", "task_name": "Dentist", "date": "2026-12-03",
        "time": "4 pm", "deadline": "Friday", "duration_minutes": "45", "priority": "HIGH",
    })
    parsed, _ = run(UNSURE)
    assert (parsed["date"], parsed["time"], parsed["deadline"]) == ("2026-12-03", "4 PM", "friday")
    assert (parsed["duration_minutes"], parsed["priority"]) == (45, "high")


def test_a_fenced_answer_is_accepted(configured, monkeypatch):
    fake_reply(monkeypatch, "```json\n" + json.dumps(GOOD) + "\n```")
    assert run(UNSURE)[1] == "llm"


def test_show_tasks_has_no_name(configured, monkeypatch):
    fake_reply(monkeypatch, {"intent": "show_tasks", "task_name": "my stuff", "date": "tomorrow"})
    parsed, source = run(UNSURE)
    assert source == "llm" and parsed["task_name"] is None and parsed["date"] == "tomorrow"


# ── a backup provider ─────────────────────────────────────────────────────────

def route(monkeypatch, main, backup_answer, calls):
    """Answer per provider: each of `main`/`backup_answer` is a dict to return as
    JSON, a string to return as-is, or an exception to raise."""
    def post(url, headers, body, timeout):
        which = "backup" if url.startswith("https://backup.example") else "main"
        calls.append((which, headers.get("Authorization"), body["model"]))
        answer = backup_answer if which == "backup" else main
        if isinstance(answer, Exception):
            raise answer
        text = json.dumps(answer) if isinstance(answer, dict) else answer
        return {"choices": [{"message": {"content": text}}]}
    monkeypatch.setattr(llm_fallback, "_post", post)


BACKUP_GOOD = dict(GOOD, task_name="Submit the report")


def test_backup_is_not_asked_when_the_main_one_answers(configured, backup, monkeypatch):
    calls = []
    route(monkeypatch, GOOD, BACKUP_GOOD, calls)
    parsed, source = run(UNSURE)
    assert (source, parsed["task_name"]) == ("llm", "Submit report")
    assert [c[0] for c in calls] == ["main"]


@pytest.mark.parametrize("failure", [
    requests.HTTPError("429 Too Many Requests"),
    requests.Timeout("slow"),
    "not json",
    {"intent": "add_task", "task_name": None},
])
def test_backup_answers_when_the_main_one_fails(configured, backup, monkeypatch, failure):
    calls = []
    route(monkeypatch, failure, BACKUP_GOOD, calls)
    parsed, source = run(UNSURE)
    assert (source, parsed["task_name"]) == ("llm", "Submit the report")
    assert calls == [("main", "Bearer test-key", "test-model"),
                     ("backup", "Bearer backup-key", "backup-model")]


def test_rules_answer_when_both_fail(configured, backup, monkeypatch):
    calls = []
    route(monkeypatch, requests.HTTPError("429"), requests.ConnectionError("down"), calls)
    parsed, source = run(UNSURE)
    assert source == "rules" and parsed["intent"] == "add_task"
    assert [c[0] for c in calls] == ["main", "backup"]


def test_backup_alone_works(backup, monkeypatch):
    calls = []
    route(monkeypatch, AssertionError("no main is configured"), BACKUP_GOOD, calls)
    assert run(UNSURE)[1] == "llm"
    assert [c[0] for c in calls] == ["backup"]

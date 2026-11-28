"""Voice commands: spoken text -> a structured command the app can confirm and apply.

Speech-to-text happens on the phone; this package only ever sees text. The rules are
pure standard-library Python on purpose — no models to download, nothing to load at
import time — so they are instant and can be tested without the database or the API.

    command_parser  text -> {intent, task_name, date, time, deadline, ...} (words),
                    and whether the rules are unsure of it
    llm_fallback    only when they are unsure: a free hosted LLM (any OpenAI-compatible
                    API, set by VOICE_LLM_* env vars), its answer checked like the rules'
    resolver        those words -> IST datetimes and the app's 1-5 priority
    matcher         a spoken task name -> the user's existing tasks
    replies         a sentence the phone reads back to the user
"""

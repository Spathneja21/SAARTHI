"""Find which of the user's tasks a spoken name refers to.

"Delete the gym session" has to become a task id, and speech is never exact: the task
may be called "Gym session (legs)", or the recogniser may hear "jim session". So this
scores every candidate and returns the best few, and the app shows them for the user to
pick — a wrong guess here would complete or delete the wrong task.

Callers decide which tasks are candidates (e.g. leave out completed ones); this module
only needs something with a `.title`.
"""
import re
from difflib import SequenceMatcher
from typing import Iterable, Protocol, TypeVar

from .command_parser import NUM_WORDS


class _Titled(Protocol):
    title: str


T = TypeVar("T", bound=_Titled)

# Below this a "match" is mostly coincidence ("gym" vs "email" scores ~0.5).
DEFAULT_CUTOFF = 0.6


def _normalize(text: str) -> str:
    text = re.sub(r"[^a-z0-9 ]+", " ", text.lower())
    text = re.sub(r"^(?:the|my|a|an)\s+", "", text.strip())
    # Recognisers write "three" or "3" unpredictably, and so do people typing titles.
    words = [str(NUM_WORDS[w]) if w in NUM_WORDS else w for w in text.split()]
    return " ".join(words)


def score(spoken: str, title: str) -> float:
    """0-1 similarity. Every spoken word appearing in the title counts as a strong match,
    because people say the short form of what they typed ("gym" for "Gym session")."""
    a, b = _normalize(spoken), _normalize(title)
    if not a or not b:
        return 0.0
    if a == b:
        return 1.0
    ratio = SequenceMatcher(None, a, b).ratio()
    if set(a.split()) <= set(b.split()):
        ratio = max(ratio, 0.9)
    return ratio


def match_tasks(spoken: str | None, tasks: Iterable[T], *, limit: int = 3,
                cutoff: float = DEFAULT_CUTOFF) -> list[tuple[T, float]]:
    """The best `limit` tasks scoring at least `cutoff`, best first."""
    if not spoken:
        return []
    scored = [(task, score(spoken, task.title)) for task in tasks]
    scored = [pair for pair in scored if pair[1] >= cutoff]
    scored.sort(key=lambda pair: pair[1], reverse=True)
    return scored[:limit]

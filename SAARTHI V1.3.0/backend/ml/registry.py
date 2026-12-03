"""Where trained models live, and whether a prediction may use one.

Only models trained on this app's own data are ever loaded. They live in
`ml/artifacts/user/` as `<name>.pkl` plus a `<name>.meta.json` sidecar recording
how many samples they saw. `ml/artifacts/pretrained/` holds the original
standalone build's models for reference only — see its README for why they are
not used.

A model is served only once it was trained on at least MIN_SAMPLES resolved
tasks. Below that, callers fall back to their transparent defaults rather than
trusting a model fitted to a handful of rows.

Models are cached per process and reloaded when the file's mtime changes, so a
retrain in the Celery worker reaches a running API without a restart.
"""
import json
import logging
import os
import pickle
import tempfile
import warnings

logger = logging.getLogger(__name__)

ARTIFACTS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "artifacts")
USER_DIR      = os.path.join(ARTIFACTS_DIR, "user")

MIN_SAMPLES = int(os.getenv("ML_MIN_SAMPLES", "50"))

COMPLETION      = "xgb_completion"
PROCRASTINATION = "lgbm_procrastination"

_cache: dict[str, tuple[float, object]] = {}   # name → (mtime, model)


def _paths(name: str) -> tuple[str, str]:
    return (
        os.path.join(USER_DIR, f"{name}.pkl"),
        os.path.join(USER_DIR, f"{name}.meta.json"),
    )


def _atomic_write(path: str, data: bytes) -> None:
    # Write-then-rename, so a process loading the model mid-retrain sees either
    # the old file or the new one, never a half-written pickle.
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def save_model(name: str, model, meta: dict) -> None:
    """Persist an app-trained model and its metadata."""
    os.makedirs(USER_DIR, exist_ok=True)
    pkl_path, meta_path = _paths(name)
    # Metadata first: the loader keys its cache on the pickle's mtime, so the
    # pickle landing last guarantees the metadata it reads is at least as new.
    _atomic_write(meta_path, json.dumps(meta, indent=2).encode())
    _atomic_write(pkl_path, pickle.dumps(model))


def read_meta(name: str) -> dict | None:
    _, meta_path = _paths(name)
    try:
        with open(meta_path) as f:
            return json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        return None


def load_model(name: str):
    """The app-trained model, or None when there is none worth using."""
    pkl_path, _ = _paths(name)
    try:
        mtime = os.path.getmtime(pkl_path)
    except FileNotFoundError:
        return None

    meta = read_meta(name)
    if not meta or meta.get("samples", 0) < MIN_SAMPLES:
        return None

    cached = _cache.get(name)
    if cached and cached[0] == mtime:
        return cached[1]

    with warnings.catch_warnings():
        # Version-drift warnings from sklearn/xgboost are noise here; a genuinely
        # incompatible pickle still raises and surfaces as an error.
        warnings.filterwarnings("ignore", category=UserWarning)
        with open(pkl_path, "rb") as f:
            model = pickle.load(f)

    _cache[name] = (mtime, model)
    logger.info("Loaded %s (samples=%s, auc=%s)", name, meta.get("samples"), meta.get("auc"))
    return model


def model_source(name: str) -> str:
    """"personal" when an app-trained model is serving, else "fallback"."""
    return "personal" if load_model(name) is not None else "fallback"

import pandas as pd
from xgboost import XGBClassifier
from sklearn.model_selection import train_test_split
from sklearn.metrics import classification_report, roc_auc_score

from core.tz import now as ist_now
from ml import registry
from ml.ml_features import FEATURES, fill_defaults


def check_trainable(df: pd.DataFrame) -> None:
    """Raise ValueError when there is too little data to fit anything meaningful."""
    if len(df) < registry.MIN_SAMPLES:
        raise ValueError(
            f"Not enough data to train — need at least {registry.MIN_SAMPLES} "
            f"resolved tasks, got {len(df)}."
        )
    # Both outcomes, at least twice each: the stratified train/test split needs
    # one of each on both sides.
    counts = df["label"].value_counts()
    if len(counts) < 2 or counts.min() < 2:
        raise ValueError(
            "Not enough variety to train — resolved tasks must include at least "
            "two completed and two not-completed outcomes."
        )


def train(df: pd.DataFrame) -> dict:
    """Train XGBoost on task feature DataFrame."""
    check_trainable(df)

    X = df[FEATURES]
    y = df["label"]

    X_train, X_test, y_train, y_test = train_test_split(
        X, y, test_size=0.2, random_state=42, stratify=y,
    )

    model = XGBClassifier(
        n_estimators  = 100,
        max_depth      = 4,
        learning_rate  = 0.1,
        eval_metric    = "logloss",
        random_state   = 42,
    )
    model.fit(X_train, y_train)

    y_pred  = model.predict(X_test)
    y_proba = model.predict_proba(X_test)[:, 1]
    auc     = roc_auc_score(y_test, y_proba) if len(set(y_test)) > 1 else 0.0

    registry.save_model(registry.COMPLETION, model, {
        "samples"   : len(df),
        "auc"       : round(auc, 4),
        "trained_at": ist_now().isoformat(),
    })

    print(classification_report(y_test, y_pred))
    print(f"AUC: {auc:.4f}")

    return {
        "samples_trained": len(X_train),
        "samples_tested"  : len(X_test),
        "auc"             : round(auc, 4),
    }


def predict_completion(task_features: dict) -> float:
    """
    Predict probability that a task will be completed.
    Returns float 0-1. Returns 0.5 until an app-trained model is available.
    """
    return predict_completion_many([task_features])[0]


def predict_completion_many(rows: list[dict]) -> list[float]:
    """Batch form of predict_completion: one model call for many feature rows."""
    model = registry.load_model(registry.COMPLETION)
    if model is None:
        return [0.5] * len(rows)

    frame = pd.DataFrame([fill_defaults(r) for r in rows], columns=FEATURES)
    return [round(float(p), 4) for p in model.predict_proba(frame)[:, 1]]


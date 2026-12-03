import pandas as pd
from lightgbm import LGBMClassifier
from sklearn.model_selection import train_test_split
from sklearn.metrics import classification_report, roc_auc_score

from core.tz import now as ist_now
from ml import registry
from ml.ml_features import FEATURES, fill_defaults
from ml.ml_train import check_trainable


def train_procrastination(df: pd.DataFrame) -> dict:
    """
    Train LightGBM to predict procrastination risk.
    Label = 1 if task was skipped/abandoned/partially done
    Label = 0 if task was completed
    """
    # The procrastination label is the completion label flipped, so one check
    # on either covers both.
    check_trainable(df)

    df = df.copy()
    # Flip the label — now 1 = procrastinated, 0 = completed
    df["proc_label"] = (df["label"] == 0).astype(int)

    X = df[FEATURES]
    y = df["proc_label"]

    X_train, X_test, y_train, y_test = train_test_split(
        X, y, test_size=0.2, random_state=42, stratify=y,
    )

    model = LGBMClassifier(
        n_estimators   = 200,
        max_depth      = 5,
        learning_rate  = 0.05,
        num_leaves     = 31,
        # LightGBM's default of 20 rows per leaf assumes big data. With the
        # tens-to-hundreds of resolved tasks one app accumulates, it cannot make
        # a single split and predicts a flat base rate for every task.
        min_child_samples = 5,
        random_state   = 42,
        verbose        = -1,
    )
    model.fit(
        X_train, y_train,
        eval_set=[(X_test, y_test)],
        callbacks=[],
    )

    y_pred  = model.predict(X_test)
    y_proba = model.predict_proba(X_test)[:, 1]
    auc     = roc_auc_score(y_test, y_proba) if len(set(y_test)) > 1 else 0.0

    # Feature importance
    importance = dict(zip(FEATURES, model.feature_importances_.tolist()))
    top5 = sorted(importance.items(), key=lambda x: x[1], reverse=True)[:5]

    registry.save_model(registry.PROCRASTINATION, model, {
        "samples"   : len(df),
        "auc"       : round(auc, 4),
        "trained_at": ist_now().isoformat(),
    })

    print(classification_report(y_test, y_pred))
    print(f"AUC: {auc:.4f}")
    print(f"Top 5 features: {top5}")

    return {
        "samples_trained" : len(X_train),
        "samples_tested"  : len(X_test),
        "auc"             : round(auc, 4),
        "top_features"    : top5,
    }


def predict_procrastination_risk(task_features: dict) -> float:
    """
    Predict probability that a task will be procrastinated.
    Returns float 0-1. Higher = more likely to procrastinate.
    Uses a count-based heuristic until an app-trained model is available.
    """
    return predict_procrastination_risk_many([task_features])[0]


def predict_procrastination_risk_many(rows: list[dict]) -> list[float]:
    """Batch form of predict_procrastination_risk: one model call for many feature rows."""
    model = registry.load_model(registry.PROCRASTINATION)
    if model is None:
        return [_heuristic_risk(r) for r in rows]

    frame = pd.DataFrame([fill_defaults(r) for r in rows], columns=FEATURES)
    return [round(float(p), 4) for p in model.predict_proba(frame)[:, 1]]


def _heuristic_risk(task_features: dict) -> float:
    risk  = 0.0
    risk += min(task_features.get("procrastination_count", 0) * 0.15, 0.45)
    risk += min(task_features.get("skip_count", 0) * 0.10, 0.30)
    risk += min(task_features.get("reschedule_count", 0) * 0.05, 0.25)
    return round(min(risk, 1.0), 4)

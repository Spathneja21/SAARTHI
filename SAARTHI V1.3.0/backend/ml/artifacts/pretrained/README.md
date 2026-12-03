# Pretrained reference models (not used for predictions)

These two files come from the original standalone AURA build
(`/Users/wordo/Coding/Aura/ml/artifacts/`, SHA-1 below). They were lost during integration
because `*.pkl` is gitignored, and have been restored here **for reference only**.
`ml/registry.py` never loads them.

| File | SHA-1 |
|---|---|
| `xgb_completion.pkl` | `61d72afbe64cdf2133fd7b3a1542fd3d63e99857` |
| `lgbm_procrastination.pkl` | `81cae2bbbdf34e85ab03fe087a96150f975a27d7` |

## Why they are not used

The README says they were trained on the Gryzzly dataset. The training notebook and data are
not in either repository. Loaded in the API image (sklearn 1.9.0, xgboost 3.2.0,
lightgbm 4.6.0; the LightGBM pickle was saved with sklearn 1.6.1), they showed three problems:

- **They only use 3 of the 9 features.**
  - Both models read only `estimated_duration`, `hour_of_day` and `day_of_week`.
  - In LightGBM's `feature_infos`, priority, category, energy and all three counts are
    marked `none`, meaning they were constant in the training data.
  - XGBoost's booster reports the same three features.
- **Duration is in seconds.** Training values span 0–792000 (about 220 h). The app stores
  minutes.
- **Their output is almost constant.** With realistic durations (1800–7200 s), XGBoost
  predicts about 0.97–1.0 completion at nearly every hour and weekday, and LightGBM predicts
  about 0.00–0.01 risk. The one exception is an isolated dip near 14:00 on some weekdays,
  which would push tasks away from that hour for no real-world reason.

As a cold-start prior they would contribute almost no signal while skewing placement
slightly. Until an app-trained model exists (see `ml/registry.py`, `MIN_SAMPLES`), predictions
instead use the transparent fallbacks: 0.5 completion, and a count-based procrastination
heuristic.

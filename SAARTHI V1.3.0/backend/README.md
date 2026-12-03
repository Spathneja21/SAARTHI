# AURA Backend

AI-powered productivity backend — FastAPI + PostgreSQL + XGBoost + LightGBM

## Stack
- FastAPI — REST API
- PostgreSQL — database (Docker locally, RDS on AWS)
- SQLAlchemy async — ORM
- XGBoost — task completion predictor
- LightGBM — procrastination risk scorer
- Redis + Celery — background workers
- JWT — authentication

## Setup

### 1. Start database
docker compose up -d

### 2. Install dependencies
pip install -r requirements-core.txt

### 3. Run server
uvicorn main:app --reload

### 4. Open docs
http://localhost:8000/docs

## ML Models
Both models train on this app's own resolved tasks (completed, skipped, abandoned,
partially done), weekly via Celery or on demand via `POST /ml/train`.
- XGBoost: task completion predictor
- LightGBM: procrastination risk scorer
- App-trained models are stored in `ml/artifacts/user/` and used once trained on at
  least `ML_MIN_SAMPLES` (default 50) tasks; until then predictions fall back to 0.5
  completion and a count-based risk estimate. `GET /ml/status` reports which is live.
- `ml/artifacts/pretrained/` holds the original build's Gryzzly-trained models for
  reference only — see its README for why they are not used.

## API Endpoints
- POST /register
- POST /login
- POST /tasks
- GET  /tasks
- PATCH /tasks/{id}/transition
- GET  /tasks/{id}/history
- POST /nudge/evaluate
- POST /ml/predict
- POST /ml/predict/procrastination
- POST /analytics/profile/build
- GET  /analytics/profile
- POST /ml/retrain
- GET  /ml/status
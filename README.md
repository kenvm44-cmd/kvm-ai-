# KVM AI

A polished AI chat interface built with FastAPI and vanilla HTML, CSS, and JavaScript.

## Run locally

```bash
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python -m uvicorn main:app --reload
```

Open http://127.0.0.1:8000.

## Configure the AI provider

Set `AI_API_KEY` in `.env`. Optionally change `AI_MODEL` (default: `gpt-4o-mini`).
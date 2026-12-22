#!/usr/bin/env bash
set -Eeuo pipefail

echo "======================================"
echo "       KVM AI INSTALL & TEST"
echo "======================================"

# Confirm repository location
if [[ ! -f main.py || ! -f requirements.txt ]]; then
    echo "ERROR: Open the kvm-ai repository folder first."
    exit 1
fi

# 1. Create virtual environment
echo "[1/8] Preparing Python environment..."
python -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip

# 2. Install application and test dependencies
echo "[2/8] Installing dependencies..."
grep -q '^pytest==' requirements.txt || \
    printf '\npytest==8.3.5\n' >> requirements.txt
grep -q '^httpx==' requirements.txt || \
    printf 'httpx==0.28.1\n' >> requirements.txt

pip install -r requirements.txt

# 3. Protect environment variables
echo "[3/8] Protecting API configuration..."

cat > .env.example <<'EOF'
AI_PROVIDER=openai
AI_API_KEY=
AI_MODEL=gpt-4o-mini
CORS_ORIGINS=
EOF

touch .gitignore
grep -qxF '.env' .gitignore || echo '.env' >> .gitignore
grep -qxF '.venv/' .gitignore || echo '.venv/' >> .gitignore
grep -qxF '__pycache__/' .gitignore || echo '__pycache__/' >> .gitignore
grep -qxF '.pytest_cache/' .gitignore || echo '.pytest_cache/' >> .gitignore

# Preserve local .env but stop tracking it in Git.
if git ls-files --error-unmatch .env >/dev/null 2>&1; then
    git rm --cached .env
fi

if [[ ! -f .env ]]; then
    cp .env.example .env
    echo "Created local .env. Add your API key there."
fi

# 4. Create automated API tests
echo "[4/8] Creating automated tests..."

mkdir -p tests

cat > tests/test_api.py <<'PYTEST'
import pytest
from fastapi.testclient import TestClient

import main


@pytest.fixture
def client():
    with TestClient(main.app) as test_client:
        yield test_client


def test_health_endpoint(client):
    response = client.get("/api/health")

    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_status_endpoint(client, monkeypatch):
    monkeypatch.setattr(main, "ai_is_configured", lambda: False)

    response = client.get("/api/status")

    assert response.status_code == 200
    data = response.json()

    assert data["backend"] == "online"
    assert data["ai_configured"] is False


def test_chat_requires_api_key(client, monkeypatch):
    monkeypatch.setattr(main, "ai_is_configured", lambda: False)

    response = client.post(
        "/api/chat",
        json={"message": "Hello KVM AI"}
    )

    assert response.status_code == 503
    assert "AI_API_KEY" in response.json()["detail"]


def test_chat_success(client, monkeypatch):
    async def fake_reply(message):
        return "KVM AI test successful"

    monkeypatch.setattr(main, "ai_is_configured", lambda: True)
    monkeypatch.setattr(main, "generate_reply", fake_reply)

    response = client.post(
        "/api/chat",
        json={"message": "Hello KVM AI"}
    )

    assert response.status_code == 200
    assert response.json()["success"] is True
    assert response.json()["reply"] == "KVM AI test successful"


def test_chat_rejects_empty_message(client):
    response = client.post(
        "/api/chat",
        json={"message": "   "}
    )

    assert response.status_code == 422


def test_chat_rejects_oversized_message(client):
    response = client.post(
        "/api/chat",
        json={"message": "x" * 4001}
    )

    assert response.status_code == 422
PYTEST

# 5. Run automated tests
echo "[5/8] Running automated tests..."
python -m pytest -q

# 6. Start the real FastAPI application
echo "[6/8] Starting KVM AI backend..."

PORT="${PORT:-8000}"
LOG_FILE="/tmp/kvm-ai-uvicorn.log"

python -m uvicorn main:app \
    --host 127.0.0.1 \
    --port "$PORT" > "$LOG_FILE" 2>&1 &

SERVER_PID=$!

cleanup() {
    kill "$SERVER_PID" 2>/dev/null || true
}
trap cleanup EXIT

# Wait for the backend to respond.
READY=0
for attempt in $(seq 1 30); do
    if python -c "
import urllib.request
urllib.request.urlopen('http://127.0.0.1:$PORT/api/health', timeout=2)
" >/dev/null 2>&1; then
        READY=1
        break
    fi
    sleep 1
done

if [[ "$READY" != "1" ]]; then
    echo "ERROR: Backend failed to start."
    cat "$LOG_FILE"
    exit 1
fi

# 7. Test frontend, status, and actual chat behavior
echo "[7/8] Testing live endpoints..."

python - "$PORT" <<'PYTHON'
import json
import os
import sys
import urllib.request
import urllib.error
from dotenv import dotenv_values

port = sys.argv[1]
base = f"http://127.0.0.1:{port}"

def get(path):
    with urllib.request.urlopen(base + path, timeout=10) as response:
        return response.status, response.read().decode()

def post(path, payload):
    request = urllib.request.Request(
        base + path,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return response.status, json.loads(response.read())
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read())

# Frontend
code, html = get("/")
assert code == 200 and "KVM AI" in html
print("PASS: Frontend loads")

# Health
code, health = get("/api/health")
assert code == 200
assert json.loads(health)["status"] == "ok"
print("PASS: Backend health")

# Status
code, status = get("/api/status")
status = json.loads(status)
assert code == 200
assert status["backend"] == "online"
print("PASS: API status")

# Determine whether a real AI test is possible.
key = os.getenv("AI_API_KEY") or dotenv_values(".env").get("AI_API_KEY")

if key and str(key).strip():
    code, result = post(
        "/api/chat",
        {"message": "Reply with exactly: KVM AI LIVE TEST PASSED"}
    )
    assert code == 200, f"AI request failed: HTTP {code}: {result}"
    assert result.get("success") is True
    assert result.get("reply", "").strip()
    print("PASS: Live OpenAI authentication and AI response")
else:
    code, result = post(
        "/api/chat",
        {"message": "Hello KVM AI"}
    )
    assert code == 503
    assert "AI_API_KEY" in result["detail"]
    print("PASS: Missing-key protection")
    print("SKIP: Live OpenAI test; API key not configured")

print("ALL AVAILABLE LIVE CHECKS PASSED")
PYTHON

# 8. Final report
echo "[8/8] Final repository check..."

echo
echo "======================================"
echo "         KVM AI TEST COMPLETE"
echo "======================================"

git status --short

echo
echo "Backend: http://127.0.0.1:$PORT"
echo "API docs: http://127.0.0.1:$PORT/docs"
echo
echo "Review the Git changes before committing."

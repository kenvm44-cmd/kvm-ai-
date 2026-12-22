#!/usr/bin/env bash
set -Eeuo pipefail

printf '%s\n' '======================================' '       KVM AI INSTALL & TEST' '======================================'

if [[ ! -f main.py || ! -f requirements.txt ]]; then
    echo "ERROR: Run this script from the kvm-ai repository root." >&2
    exit 1
fi

for required_command in python git; do
    if ! command -v "$required_command" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: $required_command" >&2
        exit 1
    fi
done

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "ERROR: Run this script from a Git working tree." >&2
    exit 1
fi

if ! python -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)'; then
    echo "ERROR: Python 3.10 or newer is required." >&2
    exit 1
fi

WHEELHOUSE="$(mktemp -d "${TMPDIR:-/tmp}/kvm-ai-install.XXXXXX")"
SERVER_PID=""
cleanup() {
    if [[ -n "$SERVER_PID" ]]; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
    rm -rf -- "$WHEELHOUSE"
}
trap cleanup EXIT

echo '[1/8] Preparing Python environment...'
python -m venv .venv
source .venv/bin/activate
python -m pip --version

# Resolve exact versions and hashes, then verify every downloaded wheel against them.
echo '[2/8] Resolving pinned dependencies and verifying artifacts...'
DOWNLOAD_REPORT="$WHEELHOUSE/download-report.json"
LOCK_FILE="$WHEELHOUSE/requirements.lock.txt"
python -m pip install \
    --disable-pip-version-check \
    --dry-run \
    --ignore-installed \
    --only-binary=:all: \
    --report "$DOWNLOAD_REPORT" \
    -r requirements.txt

python - "$DOWNLOAD_REPORT" "$LOCK_FILE" <<'PYTHON'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as report_file:
    report = json.load(report_file)

packages = {}
for item in report.get("install", []):
    metadata = item["metadata"]
    name = metadata["name"]
    version = metadata["version"]
    hashes = item["download_info"].get("archive_info", {}).get("hashes", {})
    digest = hashes.get("sha256")
    if not digest:
        raise SystemExit(f"No SHA-256 artifact hash reported for {name}=={version}")
    packages[name.lower().replace("_", "-")] = (name, version, digest)

if not packages:
    raise SystemExit("Dependency resolver returned no packages to verify")

with open(sys.argv[2], "w", encoding="utf-8") as lock_file:
    for name, version, digest in sorted(packages.values(), key=lambda item: item[0].lower()):
        lock_file.write(f"{name}=={version} --hash=sha256:{digest}\n")
PYTHON

python -m pip download \
    --disable-pip-version-check \
    --only-binary=:all: \
    --require-hashes \
    --dest "$WHEELHOUSE" \
    -r "$LOCK_FILE"

python -m pip install \
    --disable-pip-version-check \
    --no-index \
    --find-links "$WHEELHOUSE" \
    --only-binary=:all: \
    --require-hashes \
    -r "$LOCK_FILE"
python -m pip check

echo '[3/8] Protecting environment configuration...'
if [[ ! -f .env.example ]]; then
    echo "ERROR: .env.example is missing." >&2
    exit 1
fi

grep -qxF '.env' .gitignore || printf '\n.env\n' >> .gitignore
grep -qxF '.venv/' .gitignore || printf '\n.venv/\n' >> .gitignore
grep -qxF '__pycache__/' .gitignore || printf '\n__pycache__/\n' >> .gitignore
grep -qxF '.pytest_cache/' .gitignore || printf '\n.pytest_cache/\n' >> .gitignore

if git ls-files --error-unmatch .env >/dev/null 2>&1; then
    git rm --cached -- .env
fi

if [[ ! -f .env ]]; then
    cp .env.example .env
    echo 'Created local .env. Add your API key there.'
fi

echo '[4/8] Running automated tests...'
python -m pytest -q

echo '[5/8] Starting KVM AI backend...'
PORT="${PORT:-8000}"
LOG_FILE="${TMPDIR:-/tmp}/kvm-ai-uvicorn.log"
python -m uvicorn main:app --host 127.0.0.1 --port "$PORT" > "$LOG_FILE" 2>&1 &
SERVER_PID=$!

READY=0
for _ in $(seq 1 30); do
    if python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:$PORT/api/health', timeout=2)" >/dev/null 2>&1; then
        READY=1
        break
    fi
    sleep 1
done

if [[ "$READY" != 1 ]]; then
    echo 'ERROR: Backend failed to start. Server log follows:' >&2
    cat "$LOG_FILE" >&2
    exit 1
fi

echo '[6/8] Testing live endpoints...'
python - "$PORT" <<'PYTHON'
import json
import os
import sys
import urllib.error
import urllib.request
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


code, html = get("/")
assert code == 200 and "KVM AI" in html
print("PASS: Frontend loads")

code, health = get("/api/health")
assert code == 200 and json.loads(health)["status"] == "ok"
print("PASS: Backend health")

code, status = get("/api/status")
status = json.loads(status)
assert code == 200 and status["backend"] == "online"
print("PASS: API status")

key = os.getenv("AI_API_KEY") or dotenv_values(".env").get("AI_API_KEY")
if key and str(key).strip():
    code, result = post("/api/chat", {"message": "Reply with exactly: KVM AI LIVE TEST PASSED"})
    assert code == 200, f"AI request failed: HTTP {code}: {result}"
    assert result.get("success") is True and result.get("reply", "").strip()
    print("PASS: Live AI authentication and response")
else:
    code, result = post("/api/chat", {"message": "Hello KVM AI"})
    assert code == 503 and "AI_API_KEY" in result["detail"]
    print("PASS: Missing-key protection")
    print("SKIP: Live AI test; API key not configured")

print("ALL AVAILABLE LIVE CHECKS PASSED")
PYTHON

echo '[7/8] Final repository check...'
git status --short

echo '[8/8] KVM AI installation and tests complete.'
printf 'Backend: http://127.0.0.1:%s\nAPI docs: http://127.0.0.1:%s/docs\n' "$PORT" "$PORT"
echo 'Review the Git changes before committing.'

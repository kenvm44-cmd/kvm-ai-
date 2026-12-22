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
    assert response.json()["backend"] == "online"
    assert response.json()["ai_configured"] is False


def test_chat_requires_api_key(client, monkeypatch):
    monkeypatch.setattr(main, "ai_is_configured", lambda: False)
    response = client.post("/api/chat", json={"message": "Hello KVM AI"})
    assert response.status_code == 503
    assert "AI_API_KEY" in response.json()["detail"]


def test_chat_success(client, monkeypatch):
    async def fake_reply(message):
        return "KVM AI test successful"

    monkeypatch.setattr(main, "ai_is_configured", lambda: True)
    monkeypatch.setattr(main, "generate_reply", fake_reply)
    response = client.post("/api/chat", json={"message": "Hello KVM AI"})
    assert response.status_code == 200
    assert response.json()["success"] is True
    assert response.json()["reply"] == "KVM AI test successful"


def test_chat_rejects_empty_message(client):
    response = client.post("/api/chat", json={"message": "   "})
    assert response.status_code == 422


def test_chat_rejects_oversized_message(client):
    response = client.post("/api/chat", json={"message": "x" * 4001})
    assert response.status_code == 422

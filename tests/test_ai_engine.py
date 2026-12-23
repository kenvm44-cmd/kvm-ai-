import asyncio
from types import SimpleNamespace

import pytest

from backend import ai_engine


@pytest.mark.parametrize(
    ("message", "status_code"),
    [
        (None, 400),
        ("   ", 400),
        ("x" * (ai_engine.MAX_MESSAGE_LENGTH + 1), 413),
    ],
)
def test_generate_reply_validates_message(message, status_code):
    with pytest.raises(ai_engine.AIProviderError) as error:
        asyncio.run(ai_engine.generate_reply(message))

    assert error.value.status_code == status_code


def test_generate_reply_returns_trimmed_provider_response(monkeypatch):
    calls = []

    class FakeCompletions:
        async def create(self, **kwargs):
            calls.append(kwargs)
            return SimpleNamespace(
                choices=[
                    SimpleNamespace(
                        message=SimpleNamespace(content="  Hello there.  ")
                    )
                ]
            )

    fake_client = SimpleNamespace(
        chat=SimpleNamespace(completions=FakeCompletions())
    )

    async def fake_get_client():
        return fake_client

    monkeypatch.setattr(ai_engine, "get_client", fake_get_client)
    monkeypatch.setenv("AI_MODEL", " test-model ")

    reply = asyncio.run(ai_engine.generate_reply("Hi"))

    assert reply == "Hello there."
    assert calls[0]["model"] == "test-model"
    assert calls[0]["temperature"] == ai_engine.TEMPERATURE

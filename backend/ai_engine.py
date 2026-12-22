import os

from dotenv import load_dotenv
from openai import APIConnectionError, APIStatusError, APITimeoutError, AsyncOpenAI, RateLimitError

load_dotenv()

_client = None


class AIProviderError(Exception):
    def __init__(self, message: str, status_code: int = 502):
        self.status_code = status_code
        super().__init__(message)


def ai_is_configured() -> bool:
    return bool(os.getenv("AI_API_KEY", "").strip())


def get_client():
    global _client

    api_key = os.getenv("AI_API_KEY", "").strip()

    if not api_key:
        raise AIProviderError(
            "AI provider is not configured. Add AI_API_KEY to your environment.",
            503,
        )

    if _client is None:
        _client = AsyncOpenAI(
            api_key=api_key,
            timeout=30.0,
            max_retries=2,
        )

    return _client


async def generate_reply(message: str) -> str:
    try:
        client = get_client()

        response = await client.chat.completions.create(
            model=os.getenv("AI_MODEL", "gpt-4o-mini"),
            messages=[
                {
                    "role": "system",
                    "content": (
                        "You are KVM AI, the intelligent assistant "
                        "for the KVM AI Command Center. "
                        "Be helpful, accurate, professional, and concise. "
                        "Never claim to have performed actions you did not perform."
                    ),
                },
                {
                    "role": "user",
                    "content": message,
                },
            ],
        )

        reply = response.choices[0].message.content

        if not reply or not reply.strip():
            raise AIProviderError(
                "The AI provider returned an empty response."
            )

        return reply.strip()

    except AIProviderError:
        raise

    except APITimeoutError as exc:
        raise AIProviderError(
            "The AI provider took too long to respond.",
            504,
        ) from exc

    except APIConnectionError as exc:
        raise AIProviderError(
            "Unable to connect to the AI provider.",
            503,
        ) from exc

    except RateLimitError as exc:
        raise AIProviderError(
            "The AI provider rate limit was reached. Try again later.",
            429,
        ) from exc

    except APIStatusError as exc:
        raise AIProviderError(
            "The AI provider rejected the request. Check your API configuration.",
            502,
        ) from exc

    except Exception as exc:
        raise AIProviderError(
            "An unexpected AI service error occurred.",
            502,
        ) from exc


async def close_client():
    global _client

    if _client is not None:
        await _client.close()
        _client = None

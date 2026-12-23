import asyncio
import logging
import os
from typing import Optional

from dotenv import load_dotenv
from openai import (
    APIConnectionError,
    APIStatusError,
    APITimeoutError,
    AsyncOpenAI,
    RateLimitError,
)

load_dotenv()

logger = logging.getLogger("kvm_ai.engine")

DEFAULT_MODEL = "gpt-4o-mini"
REQUEST_TIMEOUT = 30.0
MAX_RETRIES = 2
MAX_MESSAGE_LENGTH = 12000
TEMPERATURE = 0.7

_client: Optional[AsyncOpenAI] = None
_client_api_key: Optional[str] = None
_client_lock = asyncio.Lock()


class AIProviderError(Exception):
    """Safe AI provider error with an HTTP status code."""

    def __init__(self, message: str, status_code: int = 502):
        self.status_code = status_code
        super().__init__(message)


def ai_is_configured() -> bool:
    """Check whether the AI provider API key exists."""
    return bool(os.getenv("AI_API_KEY", "").strip())


async def get_client() -> AsyncOpenAI:
    """Create or reuse the asynchronous AI client."""
    global _client, _client_api_key

    api_key = os.getenv("AI_API_KEY", "").strip()

    if not api_key:
        raise AIProviderError(
            "AI provider is not configured. Add AI_API_KEY.",
            503,
        )

    async with _client_lock:
        if _client is not None and _client_api_key == api_key:
            return _client

        if _client is not None:
            previous_client = _client
            _client = None
            _client_api_key = None
            await previous_client.close()

        try:
            _client = AsyncOpenAI(
                api_key=api_key,
                timeout=REQUEST_TIMEOUT,
                max_retries=MAX_RETRIES,
            )
            _client_api_key = api_key
            logger.info("KVM AI provider client initialized.")
            return _client
        except Exception as exc:
            logger.exception("Failed to initialize AI provider client.")
            raise AIProviderError(
                "Unable to initialize the AI provider.",
                502,
            ) from exc


async def generate_reply(message: str) -> str:
    """Generate an AI response for KVM AI."""
    if not isinstance(message, str):
        raise AIProviderError("Message must be text.", 400)

    message = message.strip()

    if not message:
        raise AIProviderError("Message cannot be empty.", 400)

    if len(message) > MAX_MESSAGE_LENGTH:
        raise AIProviderError(
            f"Message exceeds the maximum length of "
            f"{MAX_MESSAGE_LENGTH} characters.",
            413,
        )

    model = os.getenv("AI_MODEL", "").strip() or DEFAULT_MODEL

    try:
        client = await get_client()

        response = await client.chat.completions.create(
            model=model,
            messages=[
                {
                    "role": "system",
                    "content": (
                        "You are KVM AI, the intelligent assistant "
                        "for the KVM AI Command Center. "
                        "Be helpful, accurate, professional, and concise. "
                        "Never claim to have performed actions you did "
                        "not perform. "
                        "Protect confidential information and never "
                        "reveal API keys, credentials, or secrets."
                    ),
                },
                {
                    "role": "user",
                    "content": message,
                },
            ],
            temperature=TEMPERATURE,
        )

        if not response.choices:
            raise AIProviderError(
                "The AI provider returned no response choices."
            )

        reply = response.choices[0].message.content

        if not reply or not reply.strip():
            raise AIProviderError(
                "The AI provider returned an empty response."
            )

        logger.info("KVM AI response generated successfully.")
        return reply.strip()

    except AIProviderError:
        raise

    except APITimeoutError as exc:
        logger.warning("AI provider request timed out.")
        raise AIProviderError(
            "The AI provider took too long to respond.",
            504,
        ) from exc

    except APIConnectionError as exc:
        logger.warning("AI provider connection failed.")
        raise AIProviderError(
            "Unable to connect to the AI provider.",
            503,
        ) from exc

    except RateLimitError as exc:
        logger.warning("AI provider rate limit reached.")
        raise AIProviderError(
            "AI provider rate limit reached. Try again later.",
            429,
        ) from exc

    except APIStatusError as exc:
        logger.error(
            "AI provider returned HTTP status %s.",
            exc.status_code,
        )
        raise AIProviderError(
            "AI provider rejected the request. Check configuration and access.",
            502,
        ) from exc

    except Exception as exc:
        logger.exception("Unexpected KVM AI engine error.")
        raise AIProviderError(
            "An unexpected AI service error occurred.",
            502,
        ) from exc


async def close_client() -> None:
    """Close the AI client during application shutdown."""
    global _client, _client_api_key

    async with _client_lock:
        if _client is not None:
            client_to_close = _client
            _client = None
            _client_api_key = None
            await client_to_close.close()
            logger.info("KVM AI provider client closed.")

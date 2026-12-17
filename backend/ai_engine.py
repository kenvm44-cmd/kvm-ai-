import os

from dotenv import load_dotenv

load_dotenv()


def ai_is_configured() -> bool:
    return bool(os.getenv("AI_API_KEY", "").strip())


async def generate_reply(message: str) -> str:
    api_key = os.getenv("AI_API_KEY", "").strip()
    if not api_key:
        return (
            "I'm ready to chat, but my AI provider isn't configured yet. "
            "Add your API key to the AI_API_KEY setting in .env."
        )

    try:
        from openai import AsyncOpenAI

        client = AsyncOpenAI(api_key=api_key)
        response = await client.chat.completions.create(
            model=os.getenv("AI_MODEL", "gpt-4o-mini"),
            messages=[
                {
                    "role": "system",
                    "content": "You are KVM AI, a helpful, concise, and friendly assistant.",
                },
                {"role": "user", "content": message},
            ],
        )
        return response.choices[0].message.content or "I couldn't generate a response."
    except Exception as exc:
        return f"The AI provider couldn't complete that request: {exc}"

import os
from contextlib import asynccontextmanager
from pathlib import Path

from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, ConfigDict, Field, field_validator

from backend.ai_engine import (
    AIProviderError,
    ai_is_configured,
    generate_reply,
    close_client,
)

load_dotenv()

BASE_DIR = Path(__file__).resolve().parent
FRONTEND_DIR = BASE_DIR / "frontend"


@asynccontextmanager
async def lifespan(app: FastAPI):
    yield
    await close_client()


app = FastAPI(
    title="KVM AI Command Center",
    version="1.0.0",
    description="KVM AI assistant API",
    lifespan=lifespan,
)

# Only allow explicitly configured cross-origin websites.
# Same-origin frontend requests do not need CORS.
allowed_origins = [
    origin.strip()
    for origin in os.getenv("CORS_ORIGINS", "").split(",")
    if origin.strip()
]

if allowed_origins:
    app.add_middleware(
        CORSMiddleware,
        allow_origins=allowed_origins,
        allow_credentials=False,
        allow_methods=["GET", "POST"],
        allow_headers=["Content-Type"],
    )


class ChatRequest(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    message: str = Field(
        min_length=1,
        max_length=4000,
    )

    @field_validator("message")
    @classmethod
    def validate_message(cls, value):
        if not value.strip():
            raise ValueError("Message cannot be empty.")
        return value


@app.get("/api/health")
async def health():
    return {
        "status": "ok",
        "application": "KVM AI",
    }


@app.get("/api/status")
async def status():
    return {
        "application": "KVM AI",
        "backend": "online",
        "ai_configured": ai_is_configured(),
        "model": os.getenv("AI_MODEL", "gpt-4o-mini"),
    }


@app.post("/api/chat")
async def chat(request: ChatRequest):
    if not ai_is_configured():
        raise HTTPException(
            status_code=503,
            detail="AI_API_KEY is not configured.",
        )

    try:
        reply = await generate_reply(request.message)

        return {
            "success": True,
            "reply": reply,
        }

    except AIProviderError as exc:
        raise HTTPException(
            status_code=exc.status_code,
            detail=str(exc),
        ) from None


# Serve the existing frontend.
if FRONTEND_DIR.is_dir():
    app.mount(
        "/",
        StaticFiles(directory=FRONTEND_DIR, html=True),
        name="frontend",
    )

const form = document.getElementById("chatForm");
const input = document.getElementById("messageInput");
const sendButton = document.getElementById("sendButton");
const messages = document.getElementById("messages");
const welcome = document.getElementById("welcome");
const conversation = document.getElementById("conversation");

function addMessage(role, text) {
    welcome.classList.add("hidden");

    const article = document.createElement("article");
    article.className = `message ${role}`;

    const avatar = document.createElement("div");
    avatar.className = "message-avatar";
    avatar.textContent = role === "assistant" ? "K" : "You";

    const content = document.createElement("div");
    content.className = "message-content";

    // textContent prevents HTML injection.
    content.textContent = text;

    article.append(avatar, content);
    messages.appendChild(article);

    conversation.scrollTop = conversation.scrollHeight;

    return content;
}

async function sendMessage(message) {
    message = message.trim();

    if (!message || sendButton.disabled) {
        return;
    }

    addMessage("user", message);

    input.value = "";
    input.style.height = "auto";

    sendButton.disabled = true;

    const responseBox = addMessage(
        "assistant",
        "KVM AI is thinking..."
    );

    try {
        const response = await fetch("/api/chat", {
            method: "POST",
            headers: {
                "Content-Type": "application/json"
            },
            body: JSON.stringify({
                message: message
            })
        });

        const data = await response.json();

        if (!response.ok) {
            throw new Error(
                data.detail || "AI request failed."
            );
        }

        responseBox.textContent = data.reply;

    } catch (error) {
        responseBox.textContent =
            "KVM AI connection error: " + error.message;

    } finally {
        sendButton.disabled = false;
        input.focus();
        conversation.scrollTop = conversation.scrollHeight;
    }
}

form.addEventListener("submit", function(event) {
    event.preventDefault();
    sendMessage(input.value);
});

input.addEventListener("input", function() {
    input.style.height = "auto";
    input.style.height =
        Math.min(input.scrollHeight, 150) + "px";
});

input.addEventListener("keydown", function(event) {
    if (event.key === "Enter" && !event.shiftKey) {
        event.preventDefault();
        form.requestSubmit();
    }
});

document.querySelectorAll("[data-prompt]").forEach(button => {
    button.addEventListener("click", () => {
        sendMessage(button.dataset.prompt);
    });
});

document.getElementById("newChat").addEventListener("click", () => {
    messages.replaceChildren();
    welcome.classList.remove("hidden");
    input.value = "";
    input.focus();
});

document.getElementById("menuButton").addEventListener("click", () => {
    document.getElementById("sidebar").classList.toggle("open");
});

async function checkSystem() {
    try {
        const response = await fetch("/api/status");
        const data = await response.json();

        const dot = document.getElementById("aiDot");
        const state = document.getElementById("aiState");

        if (data.ai_configured) {
            dot.style.background = "#22c55e";
            state.textContent = "Configured";
        } else {
            dot.style.background = "#eab308";
            state.textContent = "Needs API key";
        }

    } catch {
        document.getElementById("aiState").textContent =
            "Unavailable";
    }
}

checkSystem();

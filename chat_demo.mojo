"""Honest deterministic demo replies. No model/API credentials or network calls."""


def demo_reply(message: String) -> String:
    if message == "Help me plan a productive week":
        return (
            "Here’s a sample weekly plan:\n\nMonday — Pick the three outcomes"
            " that matter most.\nTuesday — Protect a focused block for your"
            " hardest task.\nWednesday — Review progress and make room for"
            " surprises.\nThursday — Finish the work that moves your goals"
            " forward.\nFriday — Share what you learned and plan a lighter"
            " landing.\n\nThis is a preset demo response, not AI-generated"
            " advice."
        )
    if message == "Write a short welcome note for my team":
        return (
            "Here’s a sample welcome note:\n\nHi team,\n\nWelcome aboard! I’m"
            " glad we get to build something together. Bring your questions,"
            " share your ideas, and let’s make room for good work.\n\nLooking"
            " forward to what’s next.\n\nThis is a preset demo response. A"
            " language model is not connected."
        )
    if message == "Explain HTTP keep-alive simply":
        return (
            "Imagine calling a friend. You can hang up after every sentence, or"
            " keep the call open while you talk.\n\nHTTP keep-alive keeps the"
            " connection open for more than one request, avoiding a new"
            " connection each time. Our custom Mojo server now supports"
            " it.\n\nThis explanation is a preset demo reply."
        )
    if message == "Brainstorm ideas for a small side project":
        return (
            "A few sample project ideas:\n\n• A reading list that remembers"
            " what you learned\n• A tiny habit tracker with a weekly"
            " reflection\n• A shared wishlist for your next trip\n• A"
            " searchable notebook for useful code snippets\n\nThese are preset"
            " demo suggestions. Your conversation is saved, but no AI model is"
            " running."
        )
    return (
        "This is a local demo reply, not a language-model response.\n\nYour"
        " message was:\n“"
        + String(message[codepoint = : min(300, message.count_codepoints())])
        + "”\n\nThe chat app saves your conversations, supports follow-up"
        " messages, and lets you rename, search, delete, and export them. You"
        " can try one of the starter prompts for a longer sample answer."
    )

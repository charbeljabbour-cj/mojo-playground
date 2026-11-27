//! Same four deterministic demo presets as the Mojo app.
pub fn reply(message: &str) -> String {
    match message {
        r###"Help me plan a productive week"### => r###"Here’s a sample weekly plan:

Monday — Pick the three outcomes that matter most.
Tuesday — Protect a focused block for your hardest task.
Wednesday — Review progress and make room for surprises.
Thursday — Finish the work that moves your goals forward.
Friday — Share what you learned and plan a lighter landing.

This is a preset demo response, not AI-generated advice."###.into(),
        r###"Write a short welcome note for my team"### => r###"Here’s a sample welcome note:

Hi team,

Welcome aboard! I’m glad we get to build something together. Bring your questions, share your ideas, and let’s make room for good work.

Looking forward to what’s next.

This is a preset demo response. A language model is not connected."###.into(),
        r###"Explain HTTP keep-alive simply"### => r###"Imagine calling a friend. You can hang up after every sentence, or keep the call open while you talk.

HTTP keep-alive keeps the connection open for more than one request, avoiding a new connection each time. Our custom Mojo server now supports it.

This explanation is a preset demo reply."###.into(),
        r###"Brainstorm ideas for a small side project"### => r###"A few sample project ideas:

• A reading list that remembers what you learned
• A tiny habit tracker with a weekly reflection
• A shared wishlist for your next trip
• A searchable notebook for useful code snippets

These are preset demo suggestions. Your conversation is saved, but no AI model is running."###.into(),
        _ => format!("This is a local demo reply, not a language-model response.\n\nYour message was:\n“{}”\n\nThe chat app saves your conversations, supports follow-up messages, and lets you rename, search, delete, and export them. You can try one of the starter prompts for a longer sample answer.", message.chars().take(300).collect::<String>()),
    }
}

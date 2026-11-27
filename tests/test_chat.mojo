"""Conversation state, metadata, and UTF-8 title behavior."""

from std.testing import assert_equal, assert_true
from chat_model import ChatStore
from chat_demo import demo_reply


def main() raises:
    var store = ChatStore()
    var id = store.send(0, "Hi", demo_reply("Hi"))
    assert_equal(id, 1)
    assert_equal(store.conversations[0].title, "Hi")
    assert_equal(len(store.conversations[0].messages), 2)
    assert_equal(store.send(id, "A follow-up", demo_reply("A follow-up")), id)
    assert_equal(len(store.conversations[0].messages), 4)
    store.rename(id, "A useful conversation")
    assert_equal(store.conversations[0].title, "A useful conversation")
    var second = store.send(0, "Café 🦉", demo_reply("Café 🦉"))
    assert_equal(second, 2)
    assert_equal(store.order()[0], 1)
    store.delete(second)
    assert_equal(store.send(0, "A third chat", "Demo response"), 3)
    var rejected = False
    try:
        _ = store.send(0, "   ", "Demo")
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(len(store.conversations), 2)
    assert_true('"responder":"demo"' in store.conversations[0].json())
    assert_true("local demo" in demo_reply("Hello").lower())
    print("All chat model checks passed.")

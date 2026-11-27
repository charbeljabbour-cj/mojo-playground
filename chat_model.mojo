"""Conversation domain model and atomic local persistence for the chat example."""

from std.ffi import c_int, external_call
from web_forms import (
    parse_fields,
    field,
    required,
    choice,
    url_encode,
    json_string,
)
from local_storage import LocalFile

comptime MAX_STORAGE = 16 * 1024 * 1024


@fieldwise_init
struct Message(Copyable, Movable):
    var role: String
    var content: String


@fieldwise_init
struct Conversation(Copyable, Movable):
    var id: Int
    var title: String
    var updated: Int
    var messages: List[Message]

    def summary(self) -> String:
        return String(
            '{"id":',
            self.id,
            ',"title":',
            json_string(self.title),
            ',"updated":',
            self.updated,
            ',"message_count":',
            len(self.messages),
            "}",
        )

    def json(self) -> String:
        var result = String(
            '{"id":',
            self.id,
            ',"title":',
            json_string(self.title),
            ',"responder":"demo","messages":[',
        )
        for i in range(len(self.messages)):
            if i > 0:
                result += ","
            result += (
                '{"role":'
                + json_string(self.messages[i].role)
                + ',"content":'
                + json_string(self.messages[i].content)
                + "}"
            )
        return result + "]}"


struct ChatStore(Movable):
    var conversations: List[Conversation]
    var next_id: Int
    var next_order: Int

    def __init__(out self):
        self.conversations = List[Conversation]()
        self.next_id = 1
        self.next_order = 1

    def index(self, id: Int) -> Int:
        for i in range(len(self.conversations)):
            if self.conversations[i].id == id:
                return i
        return -1

    def order(self) -> List[Int]:
        var indices = List[Int]()
        for _ in range(len(self.conversations)):
            var selected = -1
            for i in range(len(self.conversations)):
                if i in indices:
                    continue
                if (
                    selected < 0
                    or self.conversations[i].updated
                    > self.conversations[selected].updated
                ):
                    selected = i
            indices.append(selected)
        return indices^

    def history_json(self) -> String:
        var result = String("[")
        var order = self.order()
        for i in range(len(order)):
            if i > 0:
                result += ","
            result += self.conversations[order[i]].summary()
        return result + "]"

    def send(mut self, id: Int, text: String, answer: String) raises -> Int:
        var message = String(text.strip())
        if message == "" or message.byte_length() > 8000:
            raise Error("Enter a message up to 8000 bytes.")
        if answer == "" or answer.byte_length() > 12000:
            raise Error("Invalid demo response")
        var i = self.index(id)
        if id != 0 and i < 0:
            raise Error("Conversation not found")
        if i >= 0 and len(self.conversations[i].messages) >= 200:
            raise Error("This conversation is full. Start a new chat.")
        if i < 0:
            if len(self.conversations) >= 100:
                raise Error(
                    "The workspace is full. Delete a conversation first."
                )
            var clean_title = message.replace("\n", " ").replace("\r", " ")
            var title = String(
                clean_title[
                    codepoint = : min(42, clean_title.count_codepoints())
                ]
            )
            if message.count_codepoints() > 42:
                title += "…"
            self.conversations.append(
                Conversation(
                    self.next_id, title, self.next_order, List[Message]()
                )
            )
            self.next_id += 1
            i = len(self.conversations) - 1
        self.conversations[i].messages.append(Message("user", message))
        self.conversations[i].messages.append(Message("assistant", answer))
        self.conversations[i].updated = self.next_order
        self.next_order += 1
        return self.conversations[i].id

    def rename(mut self, id: Int, title: String) raises:
        var i = self.index(id)
        var clean = String(title.strip())
        if i < 0:
            raise Error("Conversation not found")
        if clean == "" or clean.byte_length() > 160:
            raise Error("Enter a title up to 160 bytes.")
        self.conversations[i].title = clean
        self.conversations[i].updated = self.next_order
        self.next_order += 1

    def delete(mut self, id: Int) raises:
        var i = self.index(id)
        if i < 0:
            raise Error("Conversation not found")
        _ = self.conversations.pop(i)

    def load(mut self, path: String) raises:
        with open(path, "r") as file:
            var contents = file.read(MAX_STORAGE + 1)
            if contents.byte_length() > MAX_STORAGE:
                raise Error("Chat storage exceeds the workspace limit")
            var has_meta = False
            for line in contents.splitlines():
                if line == "":
                    continue
                var fields = parse_fields(String(line))
                var kind = field(fields, "kind")
                if kind == "meta":
                    if has_meta:
                        raise Error("Duplicate chat metadata")
                    self.next_id = Int(required(fields, "next_id", 20))
                    self.next_order = Int(required(fields, "next_order", 20))
                    has_meta = True
                elif kind == "conversation":
                    var id = Int(required(fields, "id", 20))
                    if id <= 0 or self.index(id) >= 0:
                        raise Error("Invalid stored conversation")
                    self.conversations.append(
                        Conversation(
                            id,
                            required(fields, "title", 160),
                            Int(required(fields, "updated", 20)),
                            List[Message](),
                        )
                    )
                elif kind == "message":
                    var i = self.index(Int(required(fields, "id", 20)))
                    if i < 0:
                        raise Error("Orphaned message")
                    self.conversations[i].messages.append(
                        Message(
                            choice(
                                required(fields, "role", 20), "user|assistant"
                            ),
                            required(fields, "content", 12000),
                        )
                    )
                else:
                    raise Error("Unknown chat storage record")
            if contents != "" and not has_meta:
                raise Error("Missing chat metadata")
            if self.next_id < 1 or self.next_order < 1:
                raise Error("Invalid chat counters")
            for conversation in self.conversations:
                if (
                    conversation.id >= self.next_id
                    or conversation.updated >= self.next_order
                ):
                    raise Error("Invalid chat sequence")

    def save(self, var path: String) raises:
        var data = String(
            "kind=meta&next_id=",
            self.next_id,
            "&next_order=",
            self.next_order,
            "\n",
        )
        for conversation in self.conversations:
            data += String(
                "kind=conversation&id=",
                conversation.id,
                "&title=",
                url_encode(conversation.title),
                "&updated=",
                conversation.updated,
                "\n",
            )
            for message in conversation.messages:
                data += String(
                    "kind=message&id=",
                    conversation.id,
                    "&role=",
                    message.role,
                    "&content=",
                    url_encode(message.content),
                    "\n",
                )
        if data.byte_length() > MAX_STORAGE:
            raise Error("The workspace storage is full")
        var temporary = path + ".tmp"
        with open(temporary, "w") as file:
            file.write(data)
        with LocalFile(temporary, "r") as file:
            file.sync()
        if (
            external_call["rename", c_int](
                temporary.as_c_string_span(), path.as_c_string_span()
            )
            != 0
        ):
            raise Error("Cannot publish chat storage")

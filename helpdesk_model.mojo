"""Shared ticket rules and atomic local storage. No Python runtime."""

from std.collections import Dict
from std.ffi import c_int, external_call
from std.os import getenv, makedirs
from local_storage import LocalFile


from web_forms import (
    url_encode,
    url_decode,
    parse_fields,
    field,
    required,
    choice,
    html_escape,
    json_string,
)


@fieldwise_init
struct Comment(Copyable, Movable):
    var author: String
    var body: String


@fieldwise_init
struct Ticket(Copyable, Movable):
    var id: Int
    var title: String
    var requester: String
    var category: String
    var priority: String
    var status: String
    var assignee: String
    var description: String
    var comments: List[Comment]

    def json(self) -> String:
        var result = String(
            '{"id":',
            self.id,
            ',"title":',
            json_string(self.title),
            ',"requester":',
            json_string(self.requester),
            ',"category":',
            json_string(self.category),
            ',"priority":',
            json_string(self.priority),
            ',"status":',
            json_string(self.status),
            ',"assignee":',
            json_string(self.assignee),
            ',"description":',
            json_string(self.description),
            ',"comments":[',
        )
        for i in range(len(self.comments)):
            if i > 0:
                result += ","
            result += (
                '{"author":'
                + json_string(self.comments[i].author)
                + ',"body":'
                + json_string(self.comments[i].body)
                + "}"
            )
        return result + "]}"


struct Store(Movable):
    var tickets: List[Ticket]

    def __init__(out self):
        self.tickets = List[Ticket]()

    def index(self, id: Int) -> Int:
        for i in range(len(self.tickets)):
            if self.tickets[i].id == id:
                return i
        return -1

    def create(mut self, fields: Dict[String, String]) raises -> Int:
        var id = 1
        for ticket in self.tickets:
            id = max(id, ticket.id + 1)
        var ticket = Ticket(
            id,
            required(fields, "title", 160),
            required(fields, "requester", 160),
            choice(
                field(fields, "category", "Other"),
                "Hardware|Software|Network|Access|Other",
            ),
            choice(
                field(fields, "priority", "Normal"), "Low|Normal|High|Urgent"
            ),
            "Open",
            "",
            required(fields, "description", 8000),
            List[Comment](),
        )
        self.tickets.append(ticket^)
        return id

    def update(mut self, index: Int, fields: Dict[String, String]) raises:
        var status = choice(
            required(fields, "status", 30), "Open|In progress|Waiting|Resolved"
        )
        var priority = choice(
            required(fields, "priority", 20), "Low|Normal|High|Urgent"
        )
        var assignee = String(field(fields, "assignee").strip())
        if assignee.byte_length() > 160:
            raise Error("Assignee is too long")
        self.tickets[index].status = status
        self.tickets[index].priority = priority
        self.tickets[index].assignee = assignee

    def comment(mut self, index: Int, fields: Dict[String, String]) raises:
        var item = Comment(
            required(fields, "author", 160), required(fields, "body", 4000)
        )
        self.tickets[index].comments.append(item^)

    def load(mut self, path: String) raises:
        with open(path, "r") as file:
            var contents = file.read()
            for line in contents.splitlines():
                if line == "":
                    continue
                var fields = parse_fields(String(line))
                var id = Int(required(fields, "id", 20))
                if id <= 0:
                    raise Error("Invalid stored ticket id")
                if field(fields, "kind") == "ticket":
                    if self.index(id) != -1:
                        raise Error("Duplicate stored ticket")
                    self.tickets.append(
                        Ticket(
                            id,
                            required(fields, "title", 160),
                            required(fields, "requester", 160),
                            required(fields, "category", 30),
                            required(fields, "priority", 20),
                            required(fields, "status", 30),
                            field(fields, "assignee"),
                            required(fields, "description", 8000),
                            List[Comment](),
                        )
                    )
                elif field(fields, "kind") == "comment":
                    var i = self.index(id)
                    if i < 0:
                        raise Error("Orphaned stored comment")
                    self.comment(i, fields)
                else:
                    raise Error("Unknown storage record")

    def save(self, var path: String) raises:
        var temporary = path + ".tmp"
        with open(temporary, "w") as file:
            for ticket in self.tickets:
                file.write(
                    String(
                        "kind=ticket&id=",
                        ticket.id,
                        "&title=",
                        url_encode(ticket.title),
                        "&requester=",
                        url_encode(ticket.requester),
                        "&category=",
                        url_encode(ticket.category),
                        "&priority=",
                        url_encode(ticket.priority),
                        "&status=",
                        url_encode(ticket.status),
                        "&assignee=",
                        url_encode(ticket.assignee),
                        "&description=",
                        url_encode(ticket.description),
                        "\n",
                    )
                )
                for item in ticket.comments:
                    file.write(
                        String(
                            "kind=comment&id=",
                            ticket.id,
                            "&author=",
                            url_encode(item.author),
                            "&body=",
                            url_encode(item.body),
                            "\n",
                        )
                    )
        with LocalFile(temporary, "r") as sync_file:
            sync_file.sync()
        if (
            external_call["rename", c_int](
                temporary.as_c_string_span(), path.as_c_string_span()
            )
            != 0
        ):
            raise Error("Cannot publish ticket storage")


def data_directory(adapter: String) -> String:
    return getenv("HELPDESK_DATA_DIR", "data/" + adapter)


def initialize(adapter: String) raises:
    var directory = data_directory(adapter)
    makedirs(directory, mode=0o700, exist_ok=True)
    with open(directory + "/tickets.db", "a") as file:
        pass

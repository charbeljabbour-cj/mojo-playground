"""Input validation, UTF-8 round trips, and ticket state transitions."""

from std.testing import assert_equal, assert_true
from helpdesk_model import (
    Store,
    parse_fields,
    url_encode,
    url_decode,
    html_escape,
    json_string,
)
from helpdesk_views import matches, ticket_detail


def main() raises:
    var text = "Café & réseau\n100% + <script>\t"
    assert_equal(url_decode(url_encode(text)), text)
    assert_equal(html_escape('<script>"&'), "&lt;script&gt;&quot;&amp;")
    assert_equal(json_string("a\nb\t"), '"a\\u000ab\\u0009"')
    var invalid: List[String] = [
        "title=%",
        "title=%GG",
        "title=%00",
        "title=%FF",
        "title=A&title=B",
    ]
    for value in invalid:
        var rejected = False
        try:
            _ = parse_fields(value)
        except:
            rejected = True
        assert_true(rejected)
    var store = Store()
    var fields = parse_fields(
        "title=VPN+issue&requester=Alex&description=Cannot+connect&priority=High&category=Network"
    )
    assert_equal(store.create(fields), 1)
    assert_true(matches(store.tickets[0], "vpn", "Open"))
    store.update(
        0, parse_fields("status=In+progress&priority=Urgent&assignee=Sam")
    )
    assert_equal(store.tickets[0].status, "In progress")
    assert_true(matches(store.tickets[0], "sam", ""))
    var rejected = False
    try:
        store.update(
            0, parse_fields("status=Deleted&priority=Low&assignee=Wrong")
        )
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(store.tickets[0].priority, "Urgent")
    assert_equal(store.tickets[0].assignee, "Sam")
    store.comment(
        0,
        parse_fields(
            "author=Alex&body=%3Cscript%3Ealert%281%29%3C%2Fscript%3E"
        ),
    )
    var html = ticket_detail(store.tickets[0])
    assert_true("&lt;script&gt;" in html)
    assert_true("<script>" not in html)
    store.update(0, parse_fields("status=Resolved&priority=Normal&assignee="))
    assert_equal(store.tickets[0].assignee, "")
    assert_equal(store.create(fields), 2)
    print("All helpdesk model checks passed.")

"""Server-rendered HTML for every transport in the experiment."""

from helpdesk_model import Store, Ticket, html_escape, url_encode


def page(title: String, content: String) -> String:
    return (
        '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta'
        ' name="viewport" content="width=device-width,initial-scale=1"><title>'
        + html_escape(title)
        + ' · Support desk</title><link rel="stylesheet"'
        ' href="/style.css"></head><body><aside><a class="brand"'
        ' href="/"><span class="logo">S</span> Support desk</a><div'
        ' class="nav-label">WORKSPACE</div><nav><a class="nav-item"'
        ' href="/">Ticket overview</a><a class="nav-item"'
        ' href="/tickets/new">Submit a ticket</a></nav><div'
        ' class="aside-footer">A little help.<br>A lot less'
        " friction.</div></aside><main><header><span>IT SUPPORT</span><a"
        ' class="button primary" href="/tickets/new">+ New'
        " ticket</a></header>"
        + content
        + "<footer>Support desk · Local workspace</footer></main></body></html>"
    )


def options(values: String, selected: String) -> String:
    var result = String()
    for item in values.split("|"):
        var value = String(item)
        result += '<option value="' + html_escape(value) + '"'
        if value == selected:
            result += " selected"
        result += ">" + html_escape(value) + "</option>"
    return result


def badge(value: String) -> String:
    var kind = "neutral"
    if value in ("Urgent", "High"):
        kind = "urgent"
    elif value == "Resolved":
        kind = "resolved"
    elif value in ("Open", "In progress"):
        kind = "active"
    elif value == "Waiting":
        kind = "waiting"
    return '<span class="badge ' + kind + '">' + html_escape(value) + "</span>"


def matches(ticket: Ticket, query: String, status: String) -> Bool:
    if status != "" and ticket.status != status:
        return False
    var haystack = String(
        ticket.id,
        " ",
        ticket.title,
        " ",
        ticket.requester,
        " ",
        ticket.description,
        " ",
        ticket.assignee,
    ).lower()
    return query == "" or query.lower() in haystack


def dashboard(store: Store, query: String = "", status: String = "") -> String:
    var content = (
        '<section class="heading"><div class="eyebrow">YOUR SUPPORT'
        " WORKSPACE</div><h1>Good work starts with support.</h1><p>Keep"
        " requests moving. Give your team the help they"
        ' need.</p></section><section class="metrics" aria-label="Ticket'
        ' totals">'
    )
    var states: List[String] = ["Open", "In progress", "Waiting", "Resolved"]
    for state in states:
        var count = 0
        for ticket in store.tickets:
            if ticket.status == state:
                count += 1
        content += (
            '<a class="metric" href="/?status='
            + url_encode(state)
            + '"><span>'
            + state
            + "</span><strong>"
            + String(count)
            + "</strong><small>View tickets</small></a>"
        )
    content += (
        '</section><section class="panel"><div'
        ' class="panel-heading"><h2>Tickets</h2><span class="muted">'
        + String(len(store.tickets))
        + ' total requests</span></div><form class="filters" method="get"'
        ' action="/"><label class="search"><span class="sr-only">Search'
        ' tickets</span><input name="q" placeholder="Search by subject,'
        ' requester or assignee…" value="'
        + html_escape(query)
        + '"></label><label><span class="sr-only">Status</span><select'
        ' name="status"><option value="">All statuses</option>'
        + options("Open|In progress|Waiting|Resolved", status)
        + '</select></label><button class="button"'
        ' type="submit">Filter</button><a class="quiet-link"'
        ' href="/">Clear</a></form><div'
        ' class="table-wrap"><table><thead><tr><th>Ticket /'
        " subject</th><th>Requester</th><th>Status</th><th>Priority</th><th>Assignee</th></tr></thead><tbody>"
    )
    var visible = 0
    for i in range(len(store.tickets) - 1, -1, -1):
        var ticket = store.tickets[i].copy()
        if not matches(ticket, query, status):
            continue
        visible += 1
        var assignee = ticket.assignee if ticket.assignee != "" else String(
            "Unassigned"
        )
        content += (
            '<tr><td><a class="ticket-title" href="/tickets/'
            + String(ticket.id)
            + '"><span class="ticket-id">#'
            + String(ticket.id)
            + "</span>"
            + html_escape(ticket.title)
            + '</a><div class="category">'
            + html_escape(ticket.category)
            + "</div></td><td>"
            + html_escape(ticket.requester)
            + "</td><td>"
            + badge(ticket.status)
            + "</td><td>"
            + badge(ticket.priority)
            + "</td><td>"
            + html_escape(assignee)
            + "</td></tr>"
        )
    if visible == 0:
        content += (
            '<tr><td colspan="5"><div class="empty"><h3>No tickets here'
            " yet.</h3><p>Submit a request, or change your filters to find a"
            ' ticket.</p><a href="/tickets/new" class="button primary">Create a'
            " ticket</a></div></td></tr>"
        )
    content += "</tbody></table></div></section>"
    return page("Tickets", content)


def new_ticket() -> String:
    return page(
        "New ticket",
        '<section class="heading"><a class="quiet-link" href="/">All'
        " tickets</a><h1>How can we help?</h1><p>Tell us what is happening and"
        ' we will take it from here.</p></section><form class="panel'
        ' form-panel" method="post" action="/tickets"><label>Subject<input'
        ' name="title" required maxlength="160" placeholder="A short summary of'
        ' the problem"></label><label>Your name or email<input name="requester"'
        ' required maxlength="160" placeholder="Who needs help?"></label><div'
        ' class="form-row"><label>Category<select name="category">'
        + options("Hardware|Software|Network|Access|Other", "Other")
        + '</select></label><label>Priority<select name="priority">'
        + options("Low|Normal|High|Urgent", "Normal")
        + "</select></label></div><label>Description<textarea"
        ' name="description" rows="7" required maxlength="8000"'
        ' placeholder="What happened? What have you'
        ' tried?"></textarea></label><div class="form-actions"><a'
        ' class="quiet-link" href="/">Cancel</a><button type="submit"'
        ' class="button primary">Submit ticket</button></div></form>',
    )


def ticket_detail(ticket: Ticket) -> String:
    var path = "/tickets/" + String(ticket.id)
    var content = (
        '<section class="heading"><a class="quiet-link" href="/">All'
        ' tickets</a><div class="eyebrow space-top">TICKET #'
        + String(ticket.id)
        + "</div><h1>"
        + html_escape(ticket.title)
        + "</h1><p>Requested by "
        + html_escape(ticket.requester)
        + " · "
        + html_escape(ticket.category)
        + '</p></section><div class="detail-grid"><div><section class="panel'
        ' detail-panel"><h2>Description</h2><div class="prose">'
        + html_escape(ticket.description)
        + '</div></section><section class="panel'
        ' detail-panel"><h2>Conversation</h2>'
    )
    if len(ticket.comments) == 0:
        content += (
            '<p class="muted">No replies yet. Add an update to start the'
            " conversation.</p>"
        )
    for comment in ticket.comments:
        content += (
            '<article class="comment"><strong>'
            + html_escape(comment.author)
            + '</strong><div class="prose">'
            + html_escape(comment.body)
            + "</div></article>"
        )
    content += (
        '<form method="post" action="'
        + path
        + '/comments"><label>Your name<input name="author" required'
        ' maxlength="160"></label><label>Reply<textarea name="body" required'
        ' rows="4" maxlength="4000" placeholder="Share an update or ask a'
        ' question…"></textarea></label><button class="button primary"'
        ' type="submit">Add reply</button></form></section></div><form'
        ' class="panel detail-panel settings" method="post" action="'
        + path
        + '"><h2>Ticket details</h2><label>Status<select name="status">'
        + options("Open|In progress|Waiting|Resolved", ticket.status)
        + '</select></label><label>Priority<select name="priority">'
        + options("Low|Normal|High|Urgent", ticket.priority)
        + '</select></label><label>Assignee<input name="assignee"'
        ' maxlength="160" value="'
        + html_escape(ticket.assignee)
        + '" placeholder="Unassigned"></label><button class="button primary"'
        ' type="submit">Save changes</button></form></div>'
    )
    return page("Ticket #" + String(ticket.id), content)


def error_page(code: Int, message: String) -> String:
    return page(
        "Request failed",
        '<section class="heading"><div class="eyebrow">'
        + String(code)
        + "</div><h1>We could not complete that request.</h1><p>"
        + html_escape(message)
        + '</p><a class="button" href="/">Back to tickets</a></section>',
    )

/* Browser enhancement only. Persistence, routing, and demo replies run in Mojo. */
'use strict';
const $ = (selector, root = document) => root.querySelector(selector);
const main = $('#main');
const scroller = $('#scroll-area');
const composer = $('#composer');
const message = $('#message');
const send = $('#send');
const status = $('#status');
const history = $('#history');
const dialog = $('#action-dialog');
let active = Number(main.dataset.conversation) || 0;
let current = null;
let conversations = [];
let busy = false;
let generation = 0;
let menuId = 0;
let action = '';
let toastTimer;
const copyIcon = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="8" y="8" width="12" height="12" rx="2"/><path d="M15 8V4H4v11h4"/></svg>';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}
function notify(text) {
  const toast = $('#toast');
  toast.textContent = text; toast.hidden = false;
  clearTimeout(toastTimer); toastTimer = setTimeout(() => { toast.hidden = true; }, 2600);
}
function setStatus(text = '', error = false) {
  status.textContent = text; status.classList.toggle('error', error);
}
function updateSend() { send.disabled = busy || !message.value.trim(); }
function setBusy(value) {
  busy = value; composer.setAttribute('aria-busy', String(value));
  message.disabled = value; updateSend();
}
async function api(path, fields) {
  const response = await fetch(path, fields ? {
    method: 'POST', headers: {'Content-Type': 'application/x-www-form-urlencoded'},
    body: new URLSearchParams(fields)
  } : {cache: 'no-store'});
  const type = response.headers.get('Content-Type') || '';
  const result = type.includes('application/json') ? await response.json() : {error: await response.text()};
  if (!response.ok) throw new Error(result.error || 'The request could not be completed.');
  return result;
}
function closeSidebar() {
  document.body.classList.remove('sidebar-open'); $('#open-sidebar').setAttribute('aria-expanded', 'false');
}
function renderHistory() {
  const query = $('#search').value.trim().toLocaleLowerCase();
  const items = conversations.filter(item => item.title.toLocaleLowerCase().includes(query));
  history.replaceChildren();
  for (const item of items) {
    const row = element('div', 'history-item' + (item.id === active ? ' selected' : ''));
    row.dataset.id = String(item.id);
    const link = element('a', '', item.title); link.href = '/c/' + item.id; link.title = item.title;
    const more = element('button', 'icon-button history-more', '⋯'); more.dataset.menu = String(item.id);
    more.setAttribute('aria-label', 'Actions for ' + item.title);
    row.append(link, more); history.append(row);
  }
  if (!items.length) history.append(element('p', 'empty-history', query ? 'No conversations found.' : 'Your conversations will appear here.'));
}
async function refreshHistory() { conversations = await api('/api/conversations'); renderHistory(); }
function renderConversation(conversation) {
  active = conversation.id; current = conversation; main.dataset.conversation = String(active);
  $('#conversation-id').value = String(active); $('#export').disabled = false;
  document.title = conversation.title + ' · Mojo Chat';
  const transcript = element('div', 'transcript'); transcript.id = 'transcript';
  for (const item of conversation.messages) {
    const row = element('article', 'message ' + (item.role === 'user' ? 'user-message' : 'assistant-message'));
    if (item.role === 'user') row.append(element('div', 'user-bubble message-text', item.content));
    else {
      const heading = element('div', 'assistant-heading');
      heading.append(element('span', 'mini-mark', 'm'), element('strong', '', 'Mojo'), element('span', 'reply-label', 'Local demo'));
      const actions = element('div', 'message-actions');
      const copy = element('button', 'icon-button copy-message'); copy.setAttribute('aria-label', 'Copy reply'); copy.innerHTML = copyIcon;
      actions.append(copy); row.append(heading, element('div', 'message-text', item.content), actions);
    }
    transcript.append(row);
  }
  scroller.replaceChildren(transcript); renderHistory();
  requestAnimationFrame(() => { scroller.scrollTop = scroller.scrollHeight; });
}
function newChat(push = true) {
  if (busy) return;
  generation++; active = 0; current = null; main.dataset.conversation = '0';
  $('#conversation-id').value = ''; $('#export').disabled = true;
  message.value = ''; document.title = 'New conversation · Mojo Chat'; setStatus();
  scroller.replaceChildren($('#welcome-template').content.cloneNode(true));
  if (push) window.history.pushState({}, '', '/');
  renderHistory(); closeSidebar(); updateSend(); message.focus();
}
async function selectConversation(id, push = true) {
  if (busy) return;
  const version = ++generation; setBusy(true); setStatus('Loading conversation…'); closeSidebar();
  try {
    const result = await api('/api/conversations/' + id);
    if (version !== generation) return;
    renderConversation(result); message.value = '';
    if (push) window.history.pushState({}, '', '/c/' + id);
    setStatus();
  } catch (error) { setStatus(error.message, true); }
  finally { if (version === generation) { setBusy(false); message.focus(); } }
}
composer.addEventListener('submit', async event => {
  event.preventDefault();
  const text = message.value.trim(); if (busy || !text) return;
  const version = ++generation; setBusy(true); setStatus('Saving your message…');
  try {
    const conversation = await api('/api/messages', {id: active ? String(active) : '', message: text});
    if (version !== generation) return;
    message.value = ''; renderConversation(conversation);
    window.history.replaceState({}, '', '/c/' + conversation.id);
    setStatus();
    try { await refreshHistory(); } catch { notify('Message saved. Reload to refresh the sidebar.'); }
  } catch (error) { setStatus(error.message + ' Your draft has been kept.', true); }
  finally { if (version === generation) { setBusy(false); message.focus(); } }
});
message.addEventListener('input', updateSend);
message.addEventListener('keydown', event => {
  if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) {
    event.preventDefault(); if (!send.disabled) composer.requestSubmit();
  }
});
$('#new-chat').addEventListener('click', event => { event.preventDefault(); newChat(); });
$('.brand').addEventListener('click', event => { event.preventDefault(); newChat(); });
$('#search').addEventListener('input', renderHistory);
history.addEventListener('click', event => {
  const more = event.target.closest('[data-menu]');
  if (more) {
    if (busy) return;
    menuId = Number(more.dataset.menu); const menu = $('#conversation-menu');
    const bounds = more.getBoundingClientRect(); menu.hidden = false;
    menu.style.left = Math.min(bounds.right + 5, window.innerWidth - 205) + 'px';
    menu.style.top = Math.min(bounds.top, window.innerHeight - 110) + 'px';
    return;
  }
  const link = event.target.closest('a');
  if (link && !event.metaKey && !event.ctrlKey && !event.shiftKey) {
    event.preventDefault(); selectConversation(Number(link.closest('[data-id]').dataset.id));
  }
});
scroller.addEventListener('click', async event => {
  const prompt = event.target.closest('[data-prompt]');
  if (prompt && !busy) { message.value = prompt.dataset.prompt; updateSend(); message.focus(); }
  const copy = event.target.closest('.copy-message');
  if (copy) {
    try { await navigator.clipboard.writeText($('.message-text', copy.closest('.assistant-message')).textContent); notify('Reply copied'); }
    catch { notify('Copy is unavailable. Select the reply text to copy it.'); }
  }
});
$('#conversation-menu').addEventListener('click', event => {
  const button = event.target.closest('[data-action]'); if (!button) return;
  action = button.dataset.action; const item = conversations.find(item => item.id === menuId); if (!item) return;
  $('#conversation-menu').hidden = true;
  $('#dialog-title').textContent = action === 'rename' ? 'Rename conversation' : 'Delete conversation?';
  $('#dialog-description').textContent = action === 'rename' ? 'Give this conversation a name that is easy to find.' : '“' + item.title + '” will be permanently removed from this workspace.';
  $('#title-label').hidden = action !== 'rename'; $('#rename-title').value = item.title;
  $('#confirm-action').textContent = action === 'rename' ? 'Save' : 'Delete';
  $('#confirm-action').classList.toggle('delete', action === 'delete');
  dialog.showModal(); if (action === 'rename') $('#rename-title').select();
});
$('form', dialog).addEventListener('submit', async event => {
  event.preventDefault(); if (event.submitter?.value !== 'confirm') { dialog.close(); return; }
  const title = $('#rename-title').value.trim();
  if (action === 'rename' && !title) { $('#rename-title').focus(); return; }
  const confirm = $('#confirm-action'); confirm.disabled = true;
  const id = menuId; const operation = action;
  try {
    conversations = await api('/api/conversations/' + id + '/' + operation, operation === 'rename' ? {title} : {});
    dialog.close();
    if (id === active && operation === 'delete') newChat();
    if (id === active && operation === 'rename') { current.title = title; document.title = title + ' · Mojo Chat'; }
    renderHistory(); notify(operation === 'rename' ? 'Conversation renamed' : 'Conversation deleted');
  } catch (error) { dialog.close(); notify(error.message); }
  finally { confirm.disabled = false; }
});
$('#export').addEventListener('click', () => {
  if (!current) return;
  const text = '# ' + current.title + '\n\nLocal demo conversation — no AI model connected.\n\n' + current.messages.map(item => '## ' + (item.role === 'user' ? 'You' : 'Mojo · local demo') + '\n\n' + item.content).join('\n\n');
  const url = URL.createObjectURL(new Blob([text], {type: 'text/markdown;charset=utf-8'}));
  const link = element('a'); link.href = url;
  link.download = (current.title.replace(/[^\p{L}\p{N}\-_ ]/gu, '').slice(0, 70) || 'conversation') + '.md';
  document.body.append(link); link.click(); link.remove(); setTimeout(() => URL.revokeObjectURL(url), 1000);
});
$('#model-info').addEventListener('click', () => {
  const popover = $('#model-popover'); popover.hidden = !popover.hidden;
  $('#model-info').setAttribute('aria-expanded', String(!popover.hidden));
});
$('#open-sidebar').addEventListener('click', () => { document.body.classList.add('sidebar-open'); $('#open-sidebar').setAttribute('aria-expanded', 'true'); $('#search').focus(); });
$('#close-sidebar').addEventListener('click', closeSidebar);
$('#sidebar-scrim').addEventListener('click', closeSidebar);
document.addEventListener('click', event => {
  if (!event.target.closest('[data-menu]') && !event.target.closest('#conversation-menu')) $('#conversation-menu').hidden = true;
  if (!event.target.closest('#model-info') && !event.target.closest('#model-popover')) { $('#model-popover').hidden = true; $('#model-info').setAttribute('aria-expanded', 'false'); }
});
document.addEventListener('keydown', event => {
  if (event.key === 'Escape') { closeSidebar(); $('#conversation-menu').hidden = true; }
  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') { event.preventDefault(); newChat(); }
});
window.addEventListener('popstate', () => {
  if (busy) { generation++; setBusy(false); }
  const match = location.pathname.match(/^\/c\/(\d+)$/); match ? selectConversation(Number(match[1]), false) : newChat(false);
});
function setTheme(theme) { document.documentElement.dataset.theme = theme; $('.theme-toggle').setAttribute('aria-label', theme === 'dark' ? 'Switch to light mode' : 'Switch to dark mode'); }
try { setTheme(localStorage.getItem('mojo-chat-theme') || 'light'); } catch { setTheme('light'); }
$('.theme-toggle').addEventListener('click', () => {
  const theme = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark'; setTheme(theme);
  try { localStorage.setItem('mojo-chat-theme', theme); } catch { /* Appearance still works for this session. */ }
});
$('#new-chat kbd').textContent = /Mac/.test(navigator.platform) ? '⌘ K' : 'Ctrl K';
updateSend();
(async () => {
  try { await refreshHistory(); if (active) await selectConversation(active, false); }
  catch (error) { setStatus('History could not be loaded. ' + error.message, true); }
})();

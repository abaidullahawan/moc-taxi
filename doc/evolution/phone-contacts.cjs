'use strict';
// "Save contact" → "Also save it on the phone" for the CRM's WhatsApp chat dock
// (WhatsappPhoneContacts). Evolution API 2.3.7 has no endpoint that writes a
// contact into the linked phone's address book, but the WhatsApp library it
// runs on (Baileys 7) does: sock.addOrEditContact(), the same "Sync contact
// to phone" WhatsApp Web offers. This file adds that one endpoint, without
// changing Evolution itself.
//
// Loaded before Evolution starts (docker-compose: NODE_OPTIONS=--require
// /addons/phone-contacts.cjs). It wraps Baileys' socket factory to keep each
// linked number's live socket, and serves on its own port (PHONE_CONTACTS_PORT,
// default 8091), with the same API key as Evolution (AUTHENTICATION_API_KEY):
//
//   GET  /phone-contacts/health  → { ok: true, numbers: ["923001112222", …] }
//   POST /phone-contacts         { owner: "923001112222",          (the linked number)
//                                  jid: "923004445555@s.whatsapp.net",
//                                  fullName: "Ali Raza", firstName: "Ali" }
//                                → { saved: true }
//
// It also asks the phone for a chat's messages from before those Evolution
// has (WhatsappPhoneHistory, the dock's "Get older messages from the phone").
// WhatsApp hands a linked device only its latest months when it is paired;
// WhatsApp Web asks for the rest chat by chat, and so does Baileys'
// sock.fetchMessageHistory(), which Evolution has no endpoint for. The phone's
// answer comes back as a history sync, which Evolution stores by itself:
//
//   POST /chat-history           { owner: "923001112222",
//                                  key: { remoteJid:, id:, fromMe: }, (the oldest message held)
//                                  timestamp: 1789200000,         (its time, unix seconds)
//                                  count: 50,
//                                  alt: "…@lid" }                 (optional: the chat's other address)
//                                → 202 { request: "3EB0…" }
//   GET  /chat-history?owner=…&request=3EB0…
//                                → { state: "waiting" }
//                                  { state: "arrived", messages: 50, more: true }
//                                messages: how many the chat can show; more: false
//                                only once the phone says it has none left.
//
// And it passes on what the phone tells its linked devices and Evolution drops
// (WhatsappPhoneCalls), as Evolution's own CALL webhook event, so it needs no
// address or key of the app. "status" is "moc" in these, which neither Baileys
// nor Evolution acts on:
//
//   { status: "moc", kind: "calls", records: [{ id:, from_me:, video:, group:,
//     jid:, phone:, result:, duration:, at: }] }
//       the phone's call log: each call as it ends (made or answered on any
//       device), and those from before when the number is linked
//   { status: "moc", kind: "elsewhere", id:, reason: "accepted_elsewhere" }
//       a ringing call was taken or declined on another device; Baileys says
//       only that it ended
//
// If this file fails in any way, Evolution starts and runs as before; only
// these additions are unavailable.

const Module = require('module');
const http = require('http');
const crypto = require('crypto');
const { AsyncLocalStorage } = require('async_hooks');

const PORT = Number(process.env.PHONE_CONTACTS_PORT || 8091);
const MAX_BODY = 8 * 1024;
const PHONE = /^\d{6,15}$/;
const PHONE_JID = /^\d{6,15}@s\.whatsapp\.net$/;
const CHAT_JID = /^[\d-]{6,40}@(s\.whatsapp\.net|lid|g\.us)$/;
const MESSAGE_ID = /^[\w.:-]{4,100}$/;
const ON_DEMAND = 6; // HistorySync.HistorySyncType
const NO_MORE = 1;   // Conversation.EndOfHistoryTransferType: none left on the phone
const MAX_COUNT = 50; // what WhatsApp Web asks for at a time
const ASK_AGAIN_MS = 45 * 1000;
const KEEP_MS = 10 * 60 * 1000;
const REACHED_MS = 6 * 60 * 60 * 1000;
const MAX_HOPS = 4; // more requests to the phone for one of the caller's
// Parts of a message the chat shows nothing for by themselves.
const UNSHOWN = ['protocolMessage', 'messageContextInfo', 'senderKeyDistributionMessage', 'reactionMessage'];

const sockets = new Set();
let wrapped = null;

function log(message) {
  console.log('[phone-contacts] ' + message);
}

// The number a socket is linked as: "923001112222:7@s.whatsapp.net" → "923001112222".
function ownerOf(sock) {
  const id = (sock.user && sock.user.id) || (sock.authState && sock.authState.creds && sock.authState.creds.me && sock.authState.creds.me.id) || '';
  return String(id).split(/[:@]/)[0];
}

function isOpen(sock) {
  return !!(sock.ws && sock.ws.isOpen);
}

function track(sock) {
  if (!sock || typeof sock !== 'object') return sock;
  sockets.add(sock);
  try {
    sock.ev.on('connection.update', function (update) {
      if (update && update.connection === 'close') sockets.delete(sock);
    });
    sock.ev.on('messaging-history.set', function (data) {
      try { historyArrived(sock, data || {}); } catch (e) { log('history not read: ' + e.message); }
    });
    sock.ws.on('CB:call', function (node) {
      try { callElsewhere(sock, node); } catch (e) { log('call not read: ' + e.message); }
    });
  } catch (e) {
    // A socket without events is still found while it says it is open.
  }
  return sock;
}

// ── calls ───────────────────────────────────────────────────────────────
const CALLS_A_TIME = 100;
const CALLS_WAIT_MS = 400;
// Which socket the history being read belongs to: Baileys decodes it with
// nothing at hand that says.
const reading = new AsyncLocalStorage();
const callsWaiting = new Map(); // socket => call log records to send on

function tell(sock, data) {
  sock.ev.emit('call', [Object.assign({ id: 'moc', status: 'moc' }, data)]);
}

function callElsewhere(sock, node) {
  const info = Array.isArray(node && node.content) ? node.content[0] : null;
  const attrs = (info && info.attrs) || {};
  if (!info || info.tag !== 'terminate' || !/elsewhere/.test(String(attrs.reason || '')) || !attrs['call-id']) return;
  tell(sock, { kind: 'elsewhere', id: String(attrs['call-id']), reason: String(attrs.reason) });
}

// Baileys reads the phone's call log and only logs that it has no use for it,
// so its logger is where a linked number's calls can be heard.
function onLog(sock, data, message) {
  if (message === 'got history notification') {
    reading.enterWith(sock);
  } else if (message === 'processing sync action' && data && data.syncAction) {
    const value = data.syncAction.syncAction && data.syncAction.syncAction.value;
    const record = value && value.callLogAction && value.callLogAction.callLogRecord;
    if (record) keepCalls(sock, [record], data.syncAction.index);
  }
}

function listenTo(logger, heard) {
  return new Proxy(logger, {
    get: function (target, name) {
      const value = target[name];
      if (typeof value !== 'function') return value;
      if (name !== 'trace' && name !== 'info') return value.bind(target);
      return function (data, message) {
        try { heard(data, message); } catch (e) { log('calls not read: ' + e.message); }
        return value.apply(target, arguments);
      };
    }
  });
}

// The history a phone sends when it is linked carries its past calls, which
// Baileys leaves out of what it hands on.
function watchHistory(real) {
  const history = real.proto && real.proto.HistorySync;
  if (!history || typeof history.decode !== 'function') return;
  const decode = history.decode;
  history.decode = function () {
    const data = decode.apply(this, arguments);
    try {
      const sock = reading.getStore();
      if (sock && data && data.callLogRecords && data.callLogRecords.length) keepCalls(sock, data.callLogRecords);
    } catch (e) {
      log('past calls not read: ' + e.message);
    }
    return data;
  };
}

// Sent on a little later and together: an app state sync brings many at once.
function keepCalls(sock, records, index) {
  let waiting = callsWaiting.get(sock);
  if (!waiting) {
    waiting = [];
    callsWaiting.set(sock, waiting);
    setTimeout(function () {
      callsWaiting.delete(sock);
      sendCalls(sock, waiting).catch(function (e) { log('calls not sent: ' + e.message); });
    }, CALLS_WAIT_MS);
  }
  records.forEach(function (record) { waiting.push({ record: record, index: index }); });
}

async function sendCalls(sock, waiting) {
  const calls = [];
  for (const one of waiting) {
    const call = await callOf(sock, one.record, one.index);
    if (call) calls.push(call);
  }
  if (calls.length) log('the phone of ' + ownerOf(sock) + ' told of ' + calls.length + ' call(s)');
  for (let i = 0; i < calls.length; i += CALLS_A_TIME) tell(sock, { kind: 'calls', records: calls.slice(i, i + CALLS_A_TIME) });
}

// "9230…:7@s.whatsapp.net" → "9230…@s.whatsapp.net"; '' for anything else.
function bareJid(jid) {
  const bare = String(jid || '').replace(/:\d+@/, '@');
  return CHAT_JID.test(bare) ? bare : '';
}

async function phoneOf(sock, jid) {
  if (PHONE_JID.test(jid)) return jid.split('@')[0];
  if (!/@lid$/.test(jid)) return null;
  try {
    const found = bareJid(await sock.signalRepository.lidMapping.getPNForLID(jid));
    return PHONE_JID.test(found) ? found.split('@')[0] : null;
  } catch (e) {
    return null; // not known: the app may find it another way
  }
}

// One CallLogRecord as the app keeps it. Who called is worked out from who
// started the call: the record's own isIncoming is false on some missed calls.
async function callOf(sock, record, index) {
  const id = String(record.callId || '');
  if (!MESSAGE_ID.test(id)) return null;
  const owner = ownerOf(sock);
  const ownLid = bareJid(sock.user && sock.user.lid);
  const isOwn = async function (jid) { return !!jid && (jid === ownLid || (await phoneOf(sock, jid)) === owner); };

  const creator = bareJid(record.callCreatorJid);
  const fromMe = creator ? await isOwn(creator) : !record.isIncoming;
  const group = bareJid(record.groupJid);
  let jid = group || (fromMe ? '' : creator);
  const others = (record.participants || []).map(function (p) { return bareJid(p && p.userJid); })
    .concat(bareJid(index && index[1]));
  for (const other of others) if (!jid && other && !(await isOwn(other))) jid = other;
  return {
    id: id, from_me: fromMe, video: record.isVideo === true, group: !!group, jid: jid || null,
    phone: group ? null : await phoneOf(sock, jid), result: Number(record.callResult) || 0,
    duration: seconds(record.duration), at: seconds(record.startTime)
  };
}

// ── older messages ──────────────────────────────────────────────────────
// Per request, for KEEP_MS: { id (the caller's), session (the one the phone
// is answering now), owner, chat, jid (the address asked under now), alt (the
// chat's other address, until it is tried), key, time, hops, at, state,
// messages, more }.
const asked = new Set();

// Where a chat got to when the phone sent only records Evolution does not
// keep (system notices have no message body): Evolution's oldest message is
// then still the same, and going back from it brings the same notices again.
// "owner chat" => { from: the oldest message held, key, time, at }
const reached = new Map();

function forget() {
  asked.forEach(function (ask) { if (Date.now() - ask.at > KEEP_MS) asked.delete(ask); });
  reached.forEach(function (r, chat) { if (Date.now() - r.at > REACHED_MS) reached.delete(chat); });
}

function seconds(time) {
  return Number(time && typeof time === 'object' && typeof time.toNumber === 'function' ? time.toNumber() : time) || 0;
}

// What the message is, for the log: never what it says.
function kindOf(m) {
  const kinds = Object.keys(m.message || {}).filter(function (k) { return m.message[k] != null && UNSHOWN.indexOf(k) === -1; });
  return kinds[0] || (m.message ? 'unshown' : 'notice ' + (m.messageStubType || '?'));
}

// Something the chat can show, so not a notice or a record about another message.
function showable(m) {
  return !!m.message && kindOf(m) !== 'unshown';
}

// The request a history sync answers: the one it names, else (a phone that
// names none) the one for that chat, else the number's only one waiting --
// the phone may answer under the chat's private LID for a phone address.
function askFor(owner, data, jids) {
  const waiting = Array.from(asked).filter(function (ask) { return ask.owner === owner && ask.state === 'waiting'; });
  const session = data.peerDataRequestSessionId;
  const named = session && waiting.find(function (ask) { return ask.session === session; });
  if (named) return named;
  if (Number(data.syncType) !== ON_DEMAND) return null;
  return waiting.find(function (ask) { return jids.indexOf(ask.jid) !== -1; }) || (waiting.length === 1 ? waiting[0] : null);
}

function historyArrived(sock, data) {
  if (!asked.size) return;
  const owner = ownerOf(sock);
  const chats = data.chats || [];
  const messages = data.messages || [];
  const jids = chats.map(function (c) { return c.id; }).concat(messages.map(function (m) { return m.key && m.key.remoteJid; }));
  const ask = askFor(owner, data, jids);
  if (!ask) return;

  const older = messages.filter(function (m) {
    const at = seconds(m.messageTimestamp);
    return m.key && m.key.id && m.key.id !== ask.key.id && at > 0 && at <= ask.time;
  });
  const shown = older.filter(showable).length;
  const end = chats.some(function (c) { return Number(c.endOfHistoryTransferType) === NO_MORE; });
  log('the phone of ' + owner + ' sent ' + messages.length + ' messages, ' + older.length + ' older, ' + shown + ' to show' +
      (end ? ' (no more)' : '') + (shown ? '' : ': ' + (messages.slice(0, 5).map(kindOf).join(', ') || 'none')));

  if (shown) return finish(ask, shown, !end);
  if (older.length && !end) {
    // Only notices: go on back from the oldest of them.
    const oldest = older.reduce(function (a, b) { return seconds(b.messageTimestamp) < seconds(a.messageTimestamp) ? b : a; });
    ask.key = { id: oldest.key.id, fromMe: oldest.key.fromMe === true };
    ask.time = seconds(oldest.messageTimestamp);
    reached.set(ask.owner + ' ' + ask.chat, { from: ask.from, key: ask.key, time: ask.time, at: Date.now() });
    if (ask.hops < MAX_HOPS) return askAgain(sock, ask);
  } else if (!older.length && ask.alt) {
    // Nothing from before: the phone may know the chat by its other address.
    ask.jid = ask.alt;
    ask.alt = null;
    return askAgain(sock, ask);
  }
  finish(ask, 0, !end);
}

function finish(ask, messages, more) {
  ask.state = 'arrived';
  ask.messages = messages;
  ask.more = more;
}

function askAgain(sock, ask) {
  ask.hops += 1;
  ask.session = null;
  askPhone(sock, ask).catch(function (e) {
    log('history request failed for ' + ask.owner + ': ' + e.message);
    finish(ask, 0, true);
  });
}

async function askPhone(sock, ask) {
  // The time is in milliseconds, whatever Baileys' own type says.
  const id = await sock.fetchMessageHistory(ask.count, { remoteJid: ask.jid, id: ask.key.id, fromMe: ask.key.fromMe }, ask.time * 1000);
  if (!id) throw new Error('no request id');
  // Unless its answer came first and another one is on its way already.
  if (!ask.session) ask.session = id;
  return id;
}

async function askHistory(body, send) {
  const owner = String(body.owner || '');
  const key = body.key || {};
  const jid = String(key.remoteJid || '');
  const alt = String(body.alt || '');
  const id = String(key.id || '');
  const time = Math.floor(Number(body.timestamp));
  const count = Math.min(Math.max(Math.floor(Number(body.count)) || MAX_COUNT, 1), MAX_COUNT);
  if (!PHONE.test(owner)) return send(422, { error: 'owner must be the linked number’s digits' });
  if (!CHAT_JID.test(jid) || !MESSAGE_ID.test(id)) return send(422, { error: 'key must name a chat message' });
  if (!(time > 0)) return send(422, { error: 'timestamp must be the message’s unix time' });

  const sock = socketFor(owner);
  if (!sock) return send(409, { error: 'That number is not connected to WhatsApp right now.' });
  if (typeof sock.fetchMessageHistory !== 'function') return send(501, { error: 'This WhatsApp library cannot ask for older messages.' });

  forget();
  // Two people scrolling the same chat, or a click repeated: one request.
  const same = Array.from(asked).find(function (a) {
    return a.id && a.owner === owner && a.chat === jid && a.state === 'waiting' && Date.now() - a.at < ASK_AGAIN_MS;
  });
  if (same) return send(202, { request: same.id });

  const before = reached.get(owner + ' ' + jid);
  const on = before && before.from === id ? before : { key: { id: id, fromMe: key.fromMe === true }, time: time };
  // Kept before it is sent, so an answer cannot come first.
  const ask = { id: null, session: null, owner: owner, chat: jid, jid: jid, alt: CHAT_JID.test(alt) && alt !== jid ? alt : null,
                from: id, key: on.key, time: on.time, count: count, hops: 0, at: Date.now(), state: 'waiting', messages: 0, more: true };
  asked.add(ask);
  try {
    ask.id = await askPhone(sock, ask);
    return send(202, { request: ask.id });
  } catch (e) {
    asked.delete(ask);
    log('history request failed for ' + owner + ': ' + e.message);
    return send(502, { error: 'WhatsApp did not take the request: ' + e.message });
  }
}

function historyStatus(query, send) {
  forget();
  const owner = query.get('owner'), id = query.get('request');
  const ask = Array.from(asked).find(function (a) { return a.id && a.id === id && a.owner === owner; });
  if (!ask) return send(404, { error: 'No such request' });
  if (ask.state === 'waiting') return send(200, { state: 'waiting' });
  return send(200, { state: ask.state, messages: ask.messages, more: ask.more });
}

// Baileys' exports, with its socket factory (the default export and
// makeWASocket, the same function) wrapped by track(); everything else is
// passed through as it is.
function wrap(real) {
  if (wrapped) return wrapped;
  const make = typeof real.default === 'function' ? real.default : real.makeWASocket;
  if (typeof make !== 'function') return real;

  const patched = function (config) {
    const args = Array.from(arguments);
    let sock = null;
    if (config && config.logger) {
      args[0] = Object.assign({}, config, {
        logger: listenTo(config.logger, function (data, message) { if (sock) onLog(sock, data, message); })
      });
    }
    sock = track(make.apply(this, args));
    return sock;
  };
  try { watchHistory(real); } catch (e) { log('past calls not watched: ' + e.message); }
  const out = {};
  Object.getOwnPropertyNames(real).forEach(function (key) {
    if (key === 'default' || key === 'makeWASocket' || key === '__esModule') return;
    Object.defineProperty(out, key, { enumerable: true, configurable: true, get: function () { return real[key]; } });
  });
  Object.defineProperty(out, '__esModule', { value: true });
  Object.defineProperty(out, 'default', { enumerable: true, value: patched });
  Object.defineProperty(out, 'makeWASocket', { enumerable: true, value: patched });
  wrapped = out;
  log('watching WhatsApp connections');
  listen();
  return out;
}

const load = Module._load;
Module._load = function (request) {
  const result = load.apply(this, arguments);
  if (request !== 'baileys' || !result) return result;
  try {
    return wrap(result);
  } catch (e) {
    log('not active: ' + e.message);
    return result;
  }
};

// The newest open socket linked as owner.
function socketFor(owner) {
  let found = null;
  sockets.forEach(function (sock) {
    if (ownerOf(sock) === owner && isOpen(sock)) found = sock;
  });
  return found;
}

function authorised(req) {
  const key = process.env.AUTHENTICATION_API_KEY || '';
  const given = String(req.headers.apikey || '');
  if (!key || given.length !== key.length) return false;
  return crypto.timingSafeEqual(Buffer.from(given), Buffer.from(key));
}

function readJson(req) {
  return new Promise(function (resolve, reject) {
    let size = 0;
    const chunks = [];
    req.on('data', function (chunk) {
      size += chunk.length;
      if (size > MAX_BODY) { reject(new Error('Too large')); req.destroy(); return; }
      chunks.push(chunk);
    });
    req.on('end', function () {
      try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}')); } catch (e) { reject(new Error('Not JSON')); }
    });
    req.on('error', reject);
  });
}

function clean(name) {
  return String(name || '').replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 100);
}

async function handle(req, res) {
  const send = function (status, body) {
    res.writeHead(status, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(body));
  };
  if (!authorised(req)) return send(401, { error: 'Unauthorized' });

  const path = (req.url || '').split('?')[0];
  if (req.method === 'GET' && path === '/phone-contacts/health') {
    const numbers = [];
    sockets.forEach(function (sock) { if (isOpen(sock)) numbers.push(ownerOf(sock)); });
    return send(200, { ok: true, numbers: Array.from(new Set(numbers)).filter(Boolean) });
  }
  if (req.method === 'GET' && path === '/chat-history') {
    return historyStatus(new URLSearchParams((req.url || '').split('?')[1] || ''), send);
  }
  if (req.method !== 'POST' || (path !== '/phone-contacts' && path !== '/chat-history')) return send(404, { error: 'Not found' });

  let body;
  try { body = await readJson(req); } catch (e) { return send(400, { error: e.message }); }
  if (path === '/chat-history') return askHistory(body || {}, send);
  const owner = String(body.owner || '');
  const jid = String(body.jid || '');
  const fullName = clean(body.fullName);
  const firstName = clean(body.firstName) || fullName.split(' ')[0];
  if (!PHONE.test(owner)) return send(422, { error: 'owner must be the linked number’s digits' });
  if (!PHONE_JID.test(jid)) return send(422, { error: 'jid must be a phone address (…@s.whatsapp.net)' });
  if (!fullName) return send(422, { error: 'fullName is required' });

  const sock = socketFor(owner);
  if (!sock) return send(409, { error: 'That number is not connected to WhatsApp right now.' });
  if (typeof sock.addOrEditContact !== 'function') return send(501, { error: 'This WhatsApp library cannot save contacts.' });

  try {
    await sock.addOrEditContact(jid, { fullName: fullName, firstName: firstName, pnJid: jid, saveOnPrimaryAddressbook: true });
    return send(200, { saved: true });
  } catch (e) {
    log('save failed for ' + owner + ': ' + e.message);
    return send(502, { error: 'WhatsApp did not save the contact: ' + e.message });
  }
}

// Served only by the process that loads Baileys (from wrap()), i.e. Evolution
// itself. NODE_OPTIONS reaches every Node process in the container -- npm,
// which starts Evolution, and the prisma steps before it -- and npm, started
// first, took the port while Evolution's own process, the one holding the
// sockets, got EADDRINUSE: every save answered "not connected".
let listening = false;

function listen() {
  if (listening || process.env.PHONE_CONTACTS_DISABLED === '1') return;
  listening = true;
  const server = http.createServer(function (req, res) {
    handle(req, res).catch(function (e) {
      if (!res.headersSent) { res.writeHead(500, { 'Content-Type': 'application/json' }); }
      res.end(JSON.stringify({ error: e.message }));
    });
  });
  server.on('error', function (e) { log('not listening: ' + e.message); });
  server.listen(PORT, '0.0.0.0', function () { log('listening on ' + PORT); });
  server.unref();
}

module.exports = { sockets: sockets, ownerOf: ownerOf, socketFor: socketFor };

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
//                                  count: 50 }
//                                → 202 { request: "3EB0…" }
//   GET  /chat-history?owner=…&request=3EB0…
//                                → { state: "waiting" }
//                                  { state: "arrived", messages: 50, more: true }
//                                more: false once the phone says it has none left.
//
// If this file fails in any way, Evolution starts and runs as before; only
// saving to the phone and asking it for older messages are unavailable.

const Module = require('module');
const http = require('http');
const crypto = require('crypto');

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
      try { historyArrived(ownerOf(sock), data || {}); } catch (e) { log('history not read: ' + e.message); }
    });
  } catch (e) {
    // A socket without events is still found while it says it is open.
  }
  return sock;
}

// ── older messages ──────────────────────────────────────────────────────
// { id, owner, jid, at, state, messages, more } per request, for KEEP_MS.
const asked = new Set();

function forget() {
  asked.forEach(function (ask) { if (Date.now() - ask.at > KEEP_MS) asked.delete(ask); });
}

// The request a history sync answers: the one it names, else (a phone that
// names none) the one for that chat, else the number's only one waiting --
// the phone may answer under the chat's private LID for a phone address.
function askFor(owner, data, jids) {
  const waiting = Array.from(asked).filter(function (ask) { return ask.owner === owner && ask.state === 'waiting'; });
  const session = data.peerDataRequestSessionId;
  const named = session && waiting.find(function (ask) { return ask.id === session; });
  if (named) return named;
  if (Number(data.syncType) !== ON_DEMAND) return null;
  return waiting.find(function (ask) { return jids.indexOf(ask.jid) !== -1; }) || (waiting.length === 1 ? waiting[0] : null);
}

function historyArrived(owner, data) {
  if (!asked.size) return;
  const chats = data.chats || [];
  const messages = data.messages || [];
  const jids = chats.map(function (c) { return c.id; }).concat(messages.map(function (m) { return m.key && m.key.remoteJid; }));
  const ask = askFor(owner, data, jids);
  if (!ask) return;
  ask.state = 'arrived';
  ask.messages = messages.length;
  ask.more = messages.length > 0 && !chats.some(function (c) { return Number(c.endOfHistoryTransferType) === NO_MORE; });
  log('the phone of ' + owner + ' sent ' + messages.length + ' older messages' + (ask.more ? '' : ' (no more)'));
}

async function askHistory(body, send) {
  const owner = String(body.owner || '');
  const key = body.key || {};
  const jid = String(key.remoteJid || '');
  const id = String(key.id || '');
  const seconds = Math.floor(Number(body.timestamp));
  const count = Math.min(Math.max(Math.floor(Number(body.count)) || MAX_COUNT, 1), MAX_COUNT);
  if (!PHONE.test(owner)) return send(422, { error: 'owner must be the linked number’s digits' });
  if (!CHAT_JID.test(jid) || !MESSAGE_ID.test(id)) return send(422, { error: 'key must name a chat message' });
  if (!(seconds > 0)) return send(422, { error: 'timestamp must be the message’s unix time' });

  const sock = socketFor(owner);
  if (!sock) return send(409, { error: 'That number is not connected to WhatsApp right now.' });
  if (typeof sock.fetchMessageHistory !== 'function') return send(501, { error: 'This WhatsApp library cannot ask for older messages.' });

  forget();
  // Two people scrolling the same chat, or a click repeated: one request.
  const same = Array.from(asked).find(function (a) {
    return a.id && a.owner === owner && a.jid === jid && a.state === 'waiting' && Date.now() - a.at < ASK_AGAIN_MS;
  });
  if (same) return send(202, { request: same.id });

  // Kept before it is sent, so an answer cannot come first.
  const ask = { id: null, owner: owner, jid: jid, at: Date.now(), state: 'waiting', messages: 0, more: true };
  asked.add(ask);
  try {
    // The time is in milliseconds, whatever Baileys' own type says.
    ask.id = await sock.fetchMessageHistory(count, { remoteJid: jid, id: id, fromMe: key.fromMe === true }, seconds * 1000);
    if (!ask.id) throw new Error('no request id');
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

  const patched = function () { return track(make.apply(this, arguments)); };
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

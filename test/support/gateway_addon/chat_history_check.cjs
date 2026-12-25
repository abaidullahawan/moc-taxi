'use strict';
// Runs doc/evolution/phone-contacts.cjs against a stand-in for Baileys and
// prints what its /chat-history answered, as JSON, for
// WhatsappGatewayAddonTest. argv: the add-on's path, a free port.
const Module = require('module');
const { EventEmitter } = require('events');
const [addon, port] = process.argv.slice(2);
process.env.PHONE_CONTACTS_PORT = port;
process.env.AUTHENTICATION_API_KEY = 'k-test';

const sent = [];
let next = 0;
const make = function () {
  const ev = new EventEmitter();
  return { ev: ev, user: { id: '923001112222:7@s.whatsapp.net' }, ws: { isOpen: true },
           fetchMessageHistory: async function (count, key, at) { sent.push([count, key, at]); next += 1; return 'REQ' + next; } };
};
const real = Module._load;
Module._load = function (request) { return request === 'baileys' ? { default: make, makeWASocket: make } : real.apply(this, arguments); };
console.log = function () {};
require(addon);

const base = 'http://127.0.0.1:' + port + '/chat-history';
const headers = { apikey: 'k-test', 'Content-Type': 'application/json' };
const ask = async function (body, h) {
  const r = await fetch(base, { method: 'POST', headers: h || headers, body: JSON.stringify(body) });
  return [r.status, await r.json()];
};
const look = async function (id, owner) {
  const r = await fetch(base + '?owner=' + (owner || '923001112222') + '&request=' + id, { headers: headers });
  return [r.status, await r.json()];
};
const phone = '923004445555@s.whatsapp.net', lid = '180055512345678@lid';
const body = function (jid) { return { owner: '923001112222', key: { remoteJid: jid, id: 'OLD1', fromMe: false }, timestamp: 1789200000, count: 500 }; };

(async function () {
  const sock = require('baileys').default({});
  await new Promise(function (r) { setTimeout(r, 200); });
  const out = {};
  out.unauthorised = (await ask(body(phone), { apikey: 'wrong' }))[0];
  out.other_owner = (await ask(Object.assign(body(phone), { owner: '923009999999' })))[0];
  out.bad_key = (await ask(Object.assign(body(phone), { key: { remoteJid: 'x', id: 'OLD1' } })))[0];
  out.asked = await ask(body(phone));
  out.asked_again = await ask(body(phone));
  out.sent = sent.slice();
  // A history that is not the phone's answer leaves the request waiting.
  sock.ev.emit('messaging-history.set', { syncType: 3, chats: [{ id: phone }], messages: [] });
  out.waiting = await look('REQ1');
  // Answered under the private LID, naming the request.
  sock.ev.emit('messaging-history.set', { syncType: 6, peerDataRequestSessionId: 'REQ1',
    chats: [{ id: lid, endOfHistoryTransferType: 2 }], messages: [{ key: { remoteJid: lid } }, { key: { remoteJid: lid } }] });
  out.arrived = await look('REQ1');
  out.other_number = (await look('REQ1', '923009999999'))[0];
  out.asked_next = await ask(body(lid));
  sock.ev.emit('messaging-history.set', { syncType: 6, chats: [{ id: lid, endOfHistoryTransferType: 1 }], messages: [{ key: { remoteJid: lid } }] });
  out.last = await look('REQ2');
  sock.ev.emit('connection.update', { connection: 'close' });
  out.closed = (await ask(body(phone)))[0];
  process.stdout.write(JSON.stringify(out));
  process.exit(0);
})().catch(function (e) { process.stderr.write(String(e.stack)); process.exit(1); });

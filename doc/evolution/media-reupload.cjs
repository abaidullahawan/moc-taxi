'use strict';
// Old WhatsApp photos, voice notes, videos and documents, without linking the
// phone again. WhatsApp keeps a file on its servers for a few weeks only;
// after that its download link answers 403 (most of them, seen on crm prod
// 2026-12-22), 404 or 410, and the file must be asked from the phone that has
// it ("media retry", what WhatsApp Web does when you open an old photo).
//
// Evolution API 2.3.7/2.3.8 passes Baileys 7.0.0-rc.9 the function for that
// (sock.updateMediaMessage), but three things in Baileys stop it working:
//
// 1. downloadMediaMessage never calls it: it looks for the HTTP status on
//    error.status, while its download errors are @hapi/boom errors, which
//    keep it on error.output.statusCode; and it counts only 404/410.
// 2. Evolution stores mediaKey as a base64 string. The download decodes
//    strings, but the retry request derives its key from the string's text,
//    so the phone cannot read the request: "Failed to re-upload media (3)",
//    DECRYPTION_ERROR.
// 3. The phone re-encrypts the file it re-uploads with a new key, which it
//    never sends back, unless the request asks it to keep the old one
//    (ServerErrorReceipt.keepMediaKey, a newer field Baileys does not send).
//    Without it every re-sent file failed with "bad decrypt" (crm prod
//    2026-12-22: the phone answered SUCCESS, the file had the right size,
//    but no key we hold matched its MAC, and it changed on every retry).
//
// This file, loaded before Evolution starts (docker-compose: NODE_OPTIONS=
// --require /addons/media-reupload.cjs, next to phone-contacts.cjs), wraps
// Baileys without changing Evolution:
//
// - downloadMediaMessage: on a 403/404/410 it asks the phone itself, then
//   downloads the fresh link.
// - each socket's updateMediaMessage: the same request with the mediaKey as
//   bytes, a time limit (MEDIA_REUPLOAD_TIMEOUT_MS, default 40 s; Baileys
//   would wait for ever while the phone is off), and the answer's
//   messageSecret kept.
// - if the fresh file does not open with the old key, the keys the
//   messageSecret can give are tried; one is used only when the file's MAC
//   and the original file's SHA-256 both match, so a wrong guess can never
//   hand out a damaged file. The log says which key worked.
//
// MEDIA_REUPLOAD_DISABLED=1 turns it off. If this file fails in any way,
// Evolution starts and runs as before. The phone must be online and still
// have the file; otherwise its answer is NOT_FOUND and the file stays
// unavailable.

const Module = require('module');
const crypto = require('crypto');
const { Readable } = require('stream');

const TIMEOUT = Number(process.env.MEDIA_REUPLOAD_TIMEOUT_MS || 40000);
const REUPLOAD = new Set([403, 404, 410]);
const patched = new WeakMap();
const patchedSockets = new WeakSet();
const secrets = new WeakMap(); // media content object → messageSecret from the phone
let B = null; // Baileys' real exports

function log(message) {
  console.log('[media-reupload] ' + message);
}

// The HTTP status of a failed download, wherever the error keeps it.
function statusOf(error) {
  if (!error) return null;
  if (typeof error.status === 'number') return error.status;
  if (error.output && typeof error.output.statusCode === 'number') return error.output.statusCode;
  return null;
}

function toBytes(value) {
  if (!value) return value;
  if (typeof value === 'string') return Buffer.from(value.replace('data:;base64,', ''), 'base64');
  if (Buffer.isBuffer(value)) return value;
  if (value instanceof Uint8Array) return Buffer.from(value);
  if (typeof value === 'object') return Buffer.from(Object.values(value));
  return value;
}

// Every string mediaKey in the message, turned into its bytes, in place.
function decodeMediaKeys(node, depth) {
  if (!node || typeof node !== 'object' || depth > 6) return;
  Object.keys(node).forEach(function (k) {
    const value = node[k];
    if (k === 'mediaKey' && typeof value === 'string' && value) {
      node[k] = toBytes(value);
    } else if (value && typeof value === 'object' && !Buffer.isBuffer(value) && !(value instanceof Uint8Array)) {
      decodeMediaKeys(value, depth + 1);
    }
  });
}

function keyId(message) {
  return (message && message.key && message.key.id) || '?';
}

// { content, mediaType } of a message: content is the part with url,
// directPath and mediaKey; mediaType as Baileys names it ("image", …).
function mediaOf(message) {
  const inner = B.extractMessageContent(message && message.message);
  const type = inner && B.getContentType(inner);
  const content = type && inner[type];
  if (!content || typeof content !== 'object') return null;
  return { content: content, mediaType: type.replace('Message', '') };
}

function timeoutError() {
  const e = new Error('Media re-upload: the phone did not answer within ' + Math.round(TIMEOUT / 1000) + ' s');
  e.output = { statusCode: 408 };
  return e;
}

// The re-upload request (Baileys' encryptMediaRetryRequest), with
// ServerErrorReceipt.keepMediaKey (field 2) set. Without it the phone
// re-encrypts the file with a new key it never sends back, and the re-sent
// file cannot be opened ("bad decrypt"). Baileys 7.0.0-rc.9 (and 7.2.4)
// sends only stanzaId (field 1), so the field is added here by hand.
async function retryRequest(key, mediaKey, meId) {
  const node = await B.encryptMediaRetryRequest(key, mediaKey, meId);
  const receipt = Buffer.concat([
    Buffer.from(B.proto.ServerErrorReceipt.encode({ stanzaId: key.id }).finish()),
    Buffer.from([0x10, 0x01]) // field 2 (keepMediaKey), varint true
  ]);
  const retryKey = await B.hkdf(mediaKey, 32, { info: 'WhatsApp Media Retry Notification' });
  const iv = crypto.randomBytes(12);
  const encrypt = (node.content || []).find(function (n) { return n && n.tag === 'encrypt'; });
  if (!encrypt) return node;
  encrypt.content = [
    { tag: 'enc_p', attrs: {}, content: B.aesEncryptGCM(receipt, retryKey, iv, Buffer.from(key.id)) },
    { tag: 'enc_iv', attrs: {}, content: iv }
  ];
  return node;
}

// The phone's answer, decrypted as Baileys does (decryptMediaRetryData), plus
// the list of its protobuf fields: Baileys' definition drops fields it does
// not know, and a newer phone may put the re-sent file's key in one.
async function openAnswer(media, mediaKey, id) {
  const retryKey = await B.hkdf(mediaKey, 32, { info: 'WhatsApp Media Retry Notification' });
  const plain = Buffer.from(B.aesDecryptGCM(media.ciphertext, retryKey, media.iv, Buffer.from(id)));
  const result = B.proto.MediaRetryNotification.decode(plain);
  result.fields = wireFields(plain);
  return result;
}

// Top-level protobuf fields: [{ no, bytes? }] (bytes for length-delimited).
function wireFields(buf) {
  const fields = [];
  let i = 0;
  const varint = function () {
    let v = 0, shift = 0, b;
    do { b = buf[i++]; v += (b & 0x7f) * Math.pow(2, shift); shift += 7; } while (b & 0x80 && i < buf.length);
    return v;
  };
  while (i < buf.length) {
    const tag = varint();
    const no = Math.floor(tag / 8), wire = tag & 7;
    if (wire === 0) { varint(); fields.push({ no: no }); }
    else if (wire === 2) { const len = varint(); fields.push({ no: no, bytes: buf.subarray(i, i + len) }); i += len; }
    else if (wire === 1) { i += 8; fields.push({ no: no }); }
    else if (wire === 5) { i += 4; fields.push({ no: no }); }
    else break;
  }
  return fields;
}

// sock.updateMediaMessage as Baileys has it, with the three fixes above.
function makeUpdateMediaMessage(sock) {
  return async function updateMediaMessage(message) {
    const content = B.assertMediaContent(message.message);
    const mediaKey = toBytes(content.mediaKey);
    content.mediaKey = mediaKey;
    const id = message.key.id;
    const node = await retryRequest(message.key, mediaKey, sock.authState.creds.me.id);

    const answer = new Promise(function (resolve, reject) {
      let timer = null;
      const done = function () { clearTimeout(timer); sock.ev.off('messages.media-update', onUpdate); };
      const onUpdate = function (updates) {
        const found = (updates || []).find(function (u) { return u && u.key && u.key.id === id; });
        if (!found) return;
        done();
        if (found.error) { reject(found.error); return; }
        openAnswer(found.media, mediaKey, found.key.id).then(resolve, reject);
      };
      timer = setTimeout(function () { done(); reject(timeoutError()); }, TIMEOUT);
      sock.ev.on('messages.media-update', onUpdate);
    });
    await sock.sendNode(node);
    const result = await answer;

    const types = B.proto.MediaRetryNotification.ResultType;
    if (result.result !== types.SUCCESS) {
      const e = new Error('Media re-upload failed by device (' + types[result.result] + ')');
      e.output = { statusCode: result.result === types.NOT_FOUND ? 404 : 418 };
      throw e;
    }
    content.directPath = result.directPath;
    content.url = B.getUrlFromDirectPath(result.directPath);
    const extra = [];
    if (result.messageSecret && result.messageSecret.length) extra.push(['answer secret', Buffer.from(result.messageSecret)]);
    result.fields.forEach(function (f) {
      if (f.bytes && f.bytes.length === 32 && f.no !== 4) extra.push(['answer field ' + f.no, f.bytes]);
    });
    if (extra.length) secrets.set(content, extra);
    log('file ' + id + ': the phone sent it again; answer fields ' + result.fields.map(function (f) {
      return f.no + (f.bytes ? '(' + f.bytes.length + 'B)' : '(n)');
    }).join(' '));
    try { sock.ev.emit('messages.update', [{ key: message.key, update: { message: message.message } }]); } catch (_) { /* as Baileys */ }
    return message;
  };
}

function patchSocket(sock) {
  if (!sock || typeof sock !== 'object' || patchedSockets.has(sock)) return sock;
  if (typeof sock.sendNode !== 'function' || !sock.ev || !sock.authState) return sock;
  patchedSockets.add(sock);
  sock.updateMediaMessage = makeUpdateMediaMessage(sock);
  log('connection ready for media re-upload');
  return sock;
}

// Keys the re-sent file may be encrypted with, in the order tried: from the
// secret in the phone's answer, else from the message's own
// messageContextInfo.messageSecret.
async function candidateKeys(secrets, mediaKey) {
  const list = [];
  const hk = async function (ikm, info) { return Buffer.from(await B.hkdf(ikm, 32, { info: info })); };
  const infos = ['', 'WhatsApp Media Retry Notification', 'WhatsApp Media Retry', 'Media Retry'];
  for (const [label, secret] of secrets) {
    list.push([label, secret]);
    for (const info of infos) list.push(['hkdf(' + label + ', "' + info + '")', await hk(secret, info)]);
    if (mediaKey) {
      for (const info of infos) {
        list.push(['hkdf(mediaKey+' + label + ', "' + info + '")', await hk(Buffer.concat([mediaKey, secret]), info)]);
        list.push(['hkdf(' + label + '+mediaKey, "' + info + '")', await hk(Buffer.concat([secret, mediaKey]), info)]);
      }
    }
  }
  if (mediaKey) list.push(['hkdf(mediaKey, retry)', await hk(mediaKey, 'WhatsApp Media Retry Notification')]);
  return list;
}

// The fresh file opened with the key the phone's messageSecret gives, or
// null. Accepted only when its MAC matches, and its SHA-256 matches the
// original file's when the message has one.
async function openWithSecret(message) {
  const media = mediaOf(message);
  if (!media) return null;
  const content = media.content;
  const own = message.message && message.message.messageContextInfo && message.message.messageContextInfo.messageSecret;
  const found = [];
  (secrets.get(content) || []).forEach(function (f) { found.push(f); });
  if (own) found.push(['message secret', toBytes(own)]);
  if (!found.length) return null;
  const response = await fetch(content.url || B.getUrlFromDirectPath(content.directPath));
  if (!response.ok) throw new Error('fresh link answered ' + response.status);
  const enc = Buffer.from(await response.arrayBuffer());
  if (enc.length <= 10) return null;
  const body = enc.subarray(0, -10);
  const mac = enc.subarray(-10);
  const fileSha = content.fileSha256 ? toBytes(content.fileSha256) : null;

  const tried = [];
  for (const [name, key] of await candidateKeys(found, toBytes(content.mediaKey))) {
    tried.push(name);
    if (!key || key.length !== 32) continue;
    const keys = await B.getMediaKeys(key, media.mediaType);
    const want = crypto.createHmac('sha256', keys.macKey).update(keys.iv).update(body).digest().subarray(0, 10);
    if (!crypto.timingSafeEqual(want, mac)) continue;
    const decipher = crypto.createDecipheriv('aes-256-cbc', keys.cipherKey, keys.iv);
    const plain = Buffer.concat([decipher.update(body), decipher.final()]);
    if (fileSha && fileSha.length && !crypto.createHash('sha256').update(plain).digest().equals(fileSha)) {
      log('file ' + keyId(message) + ': key ' + name + ' passed the MAC but not the file hash');
      continue;
    }
    log('file ' + keyId(message) + ' opened with ' + name);
    return plain;
  }
  log('file ' + keyId(message) + ': none of ' + tried.length + ' keys opened it (' + found.map(function (f) { return f[0]; }).join(', ') + ')');
  return null;
}

// Why a re-sent file would not open: what the fresh file looks like under
// the message's own key. Logs no key material.
async function diagnose(message) {
  const media = mediaOf(message);
  if (!media) return;
  const c = media.content;
  const res = await fetch(c.url || B.getUrlFromDirectPath(c.directPath));
  const enc = Buffer.from(await res.arrayBuffer());
  const sha = function (b) { return crypto.createHash('sha256').update(b).digest(); };
  const facts = ['http ' + res.status, 'bytes ' + enc.length, 'fileLength ' + JSON.stringify(c.fileLength),
    'encSha same ' + (c.fileEncSha256 ? sha(enc).equals(toBytes(c.fileEncSha256)) : '?'),
    'mediaKey ' + (Buffer.isBuffer(c.mediaKey) ? c.mediaKey.length + 'B' : typeof c.mediaKey),
    'type ' + media.mediaType, 'path ' + c.directPath];
  for (const t of [media.mediaType, 'image', 'video', 'document', 'audio']) {
    const k = await B.getMediaKeys(toBytes(c.mediaKey), t);
    const body = enc.subarray(0, -10);
    const macOk = crypto.createHmac('sha256', k.macKey).update(k.iv).update(body).digest().subarray(0, 10).equals(enc.subarray(-10));
    const d = crypto.createDecipheriv('aes-256-cbc', k.cipherKey, k.iv); d.setAutoPadding(false);
    const head = d.update(body.subarray(0, 16)).toString('hex').slice(0, 8);
    facts.push(t + ': mac ' + macOk + ' head ' + head);
  }
  log('file ' + keyId(message) + ' diagnose: ' + facts.join(' | '));
}

function withTimeout(promise, ms) {
  let timer;
  const timeout = new Promise(function (resolve, reject) {
    timer = setTimeout(function () { reject(timeoutError()); }, ms);
  });
  return Promise.race([promise, timeout]).finally(function () { clearTimeout(timer); });
}

// downloadMediaMessage(message, type, options, ctx), as Baileys has it, with
// the re-upload done here. Baileys' own copy is always called without ctx, so
// a later Baileys that fixes its check cannot ask the phone twice.
function makeDownload(real) {
  return async function downloadMediaMessage(message, type, options, ctx) {
    try {
      return await real(message, type, options);
    } catch (error) {
      const status = statusOf(error);
      const reupload = ctx && typeof ctx.reuploadRequest === 'function' ? ctx.reuploadRequest : null;
      if (!reupload || !REUPLOAD.has(status)) throw error;

      log('file ' + keyId(message) + ' expired on WhatsApp (' + status + '), asking the phone to send it again');
      let fresh;
      try {
        decodeMediaKeys(message && message.message, 0);
        fresh = (await withTimeout(Promise.resolve(reupload(message)), TIMEOUT + 2000)) || message;
      } catch (e) {
        log('file ' + keyId(message) + ' not re-sent: ' + (e && e.message));
        throw e;
      }
      try {
        const result = await real(fresh, type, options);
        log('file ' + keyId(message) + ' re-sent by the phone and downloaded');
        return result;
      } catch (e) {
        let plain = null;
        try { plain = B ? await openWithSecret(fresh) : null; } catch (e2) { log('file ' + keyId(message) + ': ' + e2.message); }
        if (plain) return type === 'stream' ? Readable.from([plain]) : plain;
        log('file ' + keyId(message) + ' re-sent but not opened: ' + (e && e.message));
        if (process.env.MEDIA_REUPLOAD_DIAGNOSE === '1') { try { await diagnose(fresh); } catch (e3) { log('diagnose: ' + e3.message); } }
        throw e;
      }
    }
  };
}

// Baileys' exports with downloadMediaMessage replaced and the socket factory
// (default / makeWASocket) wrapped; everything else is read through from the
// original (or from another add-on's wrapper).
function wrap(real) {
  if (patched.has(real)) return patched.get(real);
  if (typeof real.downloadMediaMessage !== 'function') return real;
  if (!B) B = real;

  const download = makeDownload(real.downloadMediaMessage.bind(real));
  const make = typeof real.default === 'function' ? real.default : real.makeWASocket;
  const factory = typeof make === 'function' ? function () { return patchSocket(make.apply(this, arguments)); } : null;
  const own = { downloadMediaMessage: download };
  if (factory) { own.default = factory; own.makeWASocket = factory; }

  const out = {};
  Object.getOwnPropertyNames(real).forEach(function (key) {
    if (key in own || key === '__esModule') return;
    Object.defineProperty(out, key, { enumerable: true, configurable: true, get: function () { return real[key]; } });
  });
  Object.keys(own).forEach(function (key) { Object.defineProperty(out, key, { enumerable: true, value: own[key] }); });
  Object.defineProperty(out, '__esModule', { value: true });
  patched.set(real, out);
  patched.set(out, out);
  log('active (phone answer timeout ' + Math.round(TIMEOUT / 1000) + ' s)');
  return out;
}

if (process.env.MEDIA_REUPLOAD_DISABLED !== '1') {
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
}

module.exports = { statusOf: statusOf, makeDownload: makeDownload, decodeMediaKeys: decodeMediaKeys, patchSocket: patchSocket };

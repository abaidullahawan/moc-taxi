# wa_voice: WhatsApp calls for QR-linked numbers

Evolution has no voice. This small Go service adds it for free, using
[meowcaller](https://github.com/purpshell/meowcaller) (MIT). For each CRM
number that has calls on, it holds a second linked device, separate from
Evolution's. It rings the CRM when a customer calls, places calls from the
chat box's Call button, and carries the audio between WhatsApp and the
agent's browser.

```
browser ──wss /wa-voice/ws──▶ nginx ──▶ wa_voice :3077 ──▶ WhatsApp
   ▲                                          │
   └── Rails (ringer, tickets) ◀── POST /wa-voice-events
```

- **Rails → wa_voice:** link, status, unlink and end a call, at `/lines/{id}…`.
  These need the `Authorization: Bearer $WA_VOICE_SECRET` header.
- **wa_voice → Rails:** `POST /wa-voice-events`. Each request is signed with
  HMAC-SHA256 in the `X-Wa-Voice-Signature` header.
  The code is `WaVoiceEndpoint` and `WaVoiceEvents`.
- **Browser ↔ wa_voice:** one WebSocket per call, opened with a ticket that
  Rails signs for one user and one call (`WaVoice.ticket`). The ticket works
  once and expires after 2 minutes.
  The socket carries JSON control messages, and the audio both ways as 16 kHz
  mono 16-bit PCM.

## Build

The build needs Go 1.26 or newer and no C compiler.

```sh
cd wa_voice
CGO_ENABLED=0 go build -o wa_voice .
go test ./...
```

## Run

| Variable | |
|---|---|
| `WA_VOICE_SECRET` | Required, 32 characters or more. The **same value** must be set for Puma. |
| `WA_VOICE_ADDR` | The listen address. Default `127.0.0.1:3077`. Keep it on localhost. |
| `WA_VOICE_DATA` | Where each line's session is kept (`line-<id>.db`). Default `./data`. |
| `WA_VOICE_WEBHOOK` | The CRM's event URL, e.g. `https://YOUR_APP_HOST/wa-voice-events`. |
| `WA_VOICE_ORIGINS` | Development only: extra page origins, e.g. `localhost:3000`. |
| `WA_VOICE_KEEP_DAYS` | Call recordings older than this many days are deleted. Default `0`: kept. |
| `WA_VOICE_DEBUG` | Set it to any value for debug logging. |

On the Rails side (Puma):

| Variable | |
|---|---|
| `WA_VOICE_SECRET` | Must be the same value as the service's. If it is unset, calling stays off everywhere. |
| `WA_VOICE_URL` | Where Rails reaches the service. Default `http://127.0.0.1:3077`. |
| `WA_VOICE_WS_URL` | Optional. Where browsers reach it. The default is `wss://<host>/wa-voice/ws`. |

### Production

1. **systemd unit.** Create a unit for the deploy user. Its data directory
   holds the linked sessions, so back it up and keep it private.

   ```ini
   [Unit]
   Description=wa_voice (WhatsApp calls)
   After=network-online.target

   [Service]
   WorkingDirectory=%h/wa_voice
   ExecStart=%h/wa_voice/wa_voice
   Environment=WA_VOICE_DATA=%h/wa_voice/data
   Environment=WA_VOICE_WEBHOOK=https://YOUR_APP_HOST/wa-voice-events
   # One line: WA_VOICE_SECRET=… (systemd allows no comment after a value)
   EnvironmentFile=%h/wa_voice/env
   Restart=always
   RestartSec=3

   [Install]
   WantedBy=default.target
   ```

2. **nginx.** In the CRM's server block, proxy the browser's socket. The Host
   header must pass through, because the service only accepts pages from the
   same host.

   ```nginx
   location /wa-voice/ws {
       proxy_pass http://127.0.0.1:3077;
       proxy_http_version 1.1;
       proxy_set_header Upgrade $http_upgrade;
       proxy_set_header Connection "upgrade";
       proxy_set_header Host $host;
       proxy_read_timeout 3h;
   }
   ```

   Add `passenger_env_var WA_VOICE_SECRET …;` next to the other env vars.

   The webhook URL uses the site's hostname on purpose: nginx drops requests
   whose Host is a bare IP (444), so `http://127.0.0.1/…` would never arrive.

3. **Central migration.** Run `20261222171423_add_voice_link_to_whatsapp_numbers`
   on the central database. It adds `whatsapp_numbers.voice_linked_at` and
   `whatsapp_numbers.voice_phone`.

4. **Turn calls on for a number.** Go to Settings → WhatsApp and open a linked
   number. Press **Turn on calls**, then scan the QR with that number's phone
   under Linked devices.

5. **Call recording (optional).** Run `20261222193917_add_call_recording` on
   the central database. It adds `whatsapp_settings.call_recording` and
   `whatsapp_calls.recording_format` / `recording_size`. Then a company turns
   **Record calls** on under Settings → WhatsApp → Calls. Recording stays off
   until it does.

## Call recording

- Only calls whose browser ticket carries `rec` are recorded. Rails adds it
  while the company's **Record calls** setting is on (`WaVoice.ticket`).
- Both voices go into one 16 kHz mono file, from the moment the call is
  answered until it ends, up to 3 hours.
- Files are kept in `WA_VOICE_DATA/recordings/line-<id>/<call id>.m4a`.
  With `ffmpeg` on the PATH they are AAC at 32 kbit/s, about 0.25 MB a minute;
  without it they stay WAV, about 1.9 MB a minute.
- When a file is saved, the service posts a `recorded` event, and the call
  log and Settings → WhatsApp → Calls show a player.
- Rails fetches each file over localhost
  (`GET /lines/{id}/recordings/{call}`, Bearer secret) as it is played, so
  nginx and Cloudflare never carry the upload.
- Admins can delete a recording (`DELETE …/recordings/{call}`).
  `WA_VOICE_KEEP_DAYS` prunes old ones every 6 hours.
- Calls answered on the phone itself are not recorded, nor are calls on
  official (Cloud API) numbers.

## Things to know

- **Evolution's `rejectCall`.** The number's Evolution instance must keep this
  setting off (the app's default). If it is on, Evolution hangs up every call
  before anyone can answer.
- **Two linked devices.** Each number with calls on uses two of the phone's
  linked-device slots: Evolution's and this one.
- **Presence.** The service announces itself as *available*, because WhatsApp
  sends call offers to available devices. As with WhatsApp Web left open,
  that can quiet the phone's own notifications.
- **Untested on a real call.** Outgoing calls are reported to work upstream.
  Some meowcaller issues (#22, #24, #36, #37, #40) report incoming calls that
  connect but stay silent. Test both directions on a spare number first.
- **Who can call.** Users hear and place calls on the numbers the call ringer
  gives them (`WhatsappCallRingerHelper`): super admins, developers and, with
  "Everyone sees every chat" on, everyone get all numbers; other users get the
  number they are assigned to.

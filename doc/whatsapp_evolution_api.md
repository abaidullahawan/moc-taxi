# Send PDF on WhatsApp (Evolution API)

"Send PDF on WhatsApp" sends a document's PDF straight to the party's mobile from the
company's own WhatsApp number. It works through [Evolution API](https://github.com/EvolutionAPI/evolution-api),
a self-hosted gateway that links to WhatsApp as a device, the same way WhatsApp Web does.

> **Unofficial.** WhatsApp's terms do not allow this kind of linking, and a number that
> sends in bulk can be banned. The feature sends one document per click, which is the
> intended use. Do not build bulk sending on top of it.

## 1. Run Evolution API

You need Docker on the production server or on a separate small VPS. A separate VPS keeps
WhatsApp sessions off the app server.

```sh
mkdir -p ~/evolution && cp doc/evolution-api.docker-compose.yml ~/evolution/docker-compose.yml
cd ~/evolution
echo "EVOLUTION_API_KEY=$(openssl rand -hex 32)" > .env
docker compose up -d
curl -s http://127.0.0.1:8080/ -H "apikey: $(cut -d= -f2 .env)"   # should answer with a welcome JSON
```

The API is bound to `127.0.0.1:8080`. If the Rails app runs on a different machine, put the
API behind nginx with HTTPS and allow only the app server's IP. Never expose port 8080 to the
internet: anyone with the key can send as every linked company.

## 2. Configure the app

Set these wherever `SECRET_KEY_BASE` and `GMAIL_REFRESH_TOKEN` are set. **Both** the web app
(Passenger) and the Sidekiq service need them, because Sidekiq does the sending.

| Variable | Value |
|---|---|
| `EVOLUTION_API_URL` | `http://127.0.0.1:8080`, or the HTTPS URL of the VPS |
| `EVOLUTION_API_KEY` | the same key as in `~/evolution/.env` |
| `EVOLUTION_INSTANCE_PREFIX` | `moctaxi`. The default is `mocpos`; two apps on one gateway must not share a prefix |
| `EVOLUTION_CONTACTS_URL` | optional, `http://127.0.0.1:8091`: the gateway's phone-contacts add-on (see "Save contact"). Without it, contacts are saved in the CRM only |

Restart the app and Sidekiq after setting them.

## 3. Link each company's number

For each company, an admin (super admin, admin or developer) does this once:

1. Open **Settings → System Settings → Communication → Manage WhatsApp link**. The page is `/settings/whatsapp`.
2. Click **Show QR code**.
3. On the company's phone, go to WhatsApp → **Linked devices → Link a device** and scan the code.

Each company (tenant database) gets its own Evolution instance, named
`<prefix>-<tenant connection key>`, for example `moctaxi-production`. Unlinking the number on
the phone, or with **Unlink** on that page, stops sending until the number is linked again.

### Several numbers per company

A company can link up to 10 numbers (for example "Sales" and "Accounts"). On the same page, use **Add number**, then
**Show QR code** on the new card. Each number is its own Evolution instance: the first keeps the
`<prefix>-<tenant>` name, and later ones add a random suffix (`moctaxi-production-3fa9c1`).
The numbers are stored in the central `whatsapp_numbers` table (`WhatsappNumber`), keyed by the
tenant's connection key. A company that linked its phone before this table existed keeps it: the first visit
files it as **Main number**, the default.

- **Who sends from which number.** **Edit** a number to tick the users who send from it. A user is on one
  number at a time. Everyone not ticked anywhere uses the **default** number. **Make default** changes it.
  This decides the number used for "Send PDF on WhatsApp", ledgers, and the leads a user reads in the chat dock.
- **An assigned number that is not linked** is reported by name ("“Sales” is not linked"). The send is never
  moved to the default number, so a customer never hears from a number they don't expect.
- **The chat dock** shows a number picker to super admins, admins and developers when there is more than one.
  Everyone else sees their own number's chats.
- **Remove** unlinks the phone, deletes the instance on the gateway, and moves its users to the default.
  A company always keeps at least one number. Removing the default makes the next number the default.

## How a send works

1. The user clicks **Send PDF on WhatsApp**. It is next to Export PDF in the row menus of
   orders, invoices, sales, returns, cold-storage documents, vouchers, payments and ledgers.
2. `POST /whatsapp-share/:document/:id/pdf` (`WhatsappSharesController#deliver`) checks that the
   party has a mobile and that the company is linked. It then creates a `WhatsappDelivery`, a JSON
   file under `storage/exports/jobs/whatsapp/` that is pruned with the exports.
3. The page fetches the screen's own PDF link with `?whatsapp_delivery=<id>`. `BackgroundPdf` or
   `download_pdf_file` queues the PDF as usual, tagged for WhatsApp (`WhatsappPdfDelivery`). The
   party therefore gets exactly the PDF that Export PDF downloads.
4. `PdfExportJob` renders it and queues `WhatsappDocumentJob`, which posts it to Evolution
   (`EvolutionApi#send_document`). The caption is the voucher number, date, amounts and business name.
5. The page polls `GET /whatsapp-share/deliveries/:id` and shows "sent" or the error.

A failed send is not retried automatically. A timeout can come back after WhatsApp has already
delivered the file, so a retry could send it twice. The user can click again instead.

## WhatsApp chat dock (leads page)

The green **WhatsApp** button next to **New lead** opens the linked number's chats as a panel
in the bottom-right corner. You can read a chat, reply, or type a mobile number in the search box
to start a new chat. Only super admins, admins and the developer login see the button
(`WhatsappChatsController.allowed?`), because the panel shows every chat on the company's phone.

- `GET /whatsapp-chats`: the chat list, or `{ state: }` when the number is not linked.
- `GET /whatsapp-chats/messages?jid=`: one chat's latest 40 messages.
- `POST /whatsapp-chats/messages`: sends `text` to a `jid` or a new `number`.
- `POST /whatsapp-chats/read?jid=`: marks the chat read on the phone.

The panel reads Evolution's own message store, so the gateway must save messages
(`DATABASE_SAVE_DATA_NEW_MESSAGE`, `_HISTORIC`, `_CHATS`, `_CONTACTS` and
`DATABASE_SAVE_MESSAGE_UPDATE` set to `"true"`, as in `doc/evolution-api.docker-compose.yml`).
If you change these on an existing gateway, run `docker compose up -d` to recreate the container.
Only messages from that point on appear. To load the recent history as well, unlink and relink
the number.

- **Names**: when the number is saved in the CRM on a lead, customer or supplier, the chat shows that
  name. Otherwise it shows the WhatsApp name or the phone number. Many chats arrive under a private
  ID ("1800…@lid") instead of a phone number. The real number appears once Evolution has seen a message that
  carries both (`DATABASE_SAVE_IS_ON_WHATSAPP`). Until then the chat is "Unknown contact".
- **Sending files**: the paperclip, or pasting a photo, sends one JPG, PNG or WebP photo or one PDF, up
  to 16 MB, with the message box as its caption (`POST /whatsapp-chats/media`). On production,
  nginx's `client_max_body_size` must allow at least 17m, or larger files fail before reaching Rails.
- **The list is never waited for**: Evolution sorts every message a number ever had to list its chats
  (10 s on a busy number), so the panel gets the list the app kept, up to an hour old, and
  `WhatsappLatestChatsJob` reads it again on Sidekiq (queue `whatsapp`), once per number however many
  panels are open. A panel that needs the newer one is told over ActionCable when it is in. Only a
  number with no kept list is waited for, or one whose job has not run for two minutes: **if Sidekiq
  is down, or is started without the `whatsapp` queue, pages get slow again**.
- **Live updates (no polling)**: the panel fetches the chat list and the open chat once, when
  it opens. After that, new messages, ticks and connection changes are pushed over ActionCable:

  ```
  WhatsApp → Evolution ──webhook──▶ POST /whatsapp-events ──▶ ActionCable /cable ──▶ the panel
  ```

  Set `EVOLUTION_WEBHOOK_URL` to the app's base URL as the gateway can reach it. When the panel
  opens, the app registers Evolution's webhook for the company's instance (`WhatsappLive`). Each
  call carries a per-instance secret header (`X-Whatsapp-Token`), and the endpoint rejects any
  call without it. The endpoint and the channel never touch the database. The panel subscribes
  with a signed ticket naming its company's instance, valid for 24 hours and renewed automatically.
  A dot after the title shows the state: green is live, amber is reconnecting, grey means
  `EVOLUTION_WEBHOOK_URL` is not set. After a dropped connection the panel fetches once to catch up.

  **Local (gateway in Docker):** the container reaches the host only on its Docker network
  address (for example `172.19.0.1`), so Puma has to listen there too, and
  `EVOLUTION_WEBHOOK_URL` has to be that address:

  ```sh
  export EVOLUTION_API_URL=http://127.0.0.1:8080 EVOLUTION_INSTANCE_PREFIX=moctaxi-dev
  export EVOLUTION_API_KEY=$(grep EVOLUTION_API_KEY ~/evolution/.env | cut -d= -f2)
  export EVOLUTION_WEBHOOK_URL=http://172.19.0.1:3000
  bundle exec puma -b tcp://127.0.0.1:3000 -b tcp://172.19.0.1:3000
  ```

  Open the app on `localhost` or `127.0.0.1`; development accepts both origins for the socket.
  If moc-pos uses the same local gateway, keep the prefixes different.

  **Production:**
  1. Deploy. The `redis` gem is in the Gemfile; ActionCable's Redis adapter needs it, and Sidekiq
     only brings `redis-client`.
  2. On the web app, not Sidekiq, set `EVOLUTION_WEBHOOK_URL` to the app's own address, as in `APP_URL`.
  3. Check `redis-cli -n 1 ping` answers `PONG`. ActionCable uses Redis database 1 (`config/cable.yml`,
     `ACTION_CABLE_REDIS_URL` to change it), so the webhook and the browser's socket can be served
     by different Passenger processes.
  4. In nginx's server block:
     `location /cable { passenger_app_group_name moc_taxi_cable; passenger_force_max_concurrent_requests_per_process 0; }`
     Then `nginx -t` and reload it. A reload means a cold boot, so expect 524 errors for a few minutes.
  5. Restart the app.
  6. Cloudflare passes WebSockets by default. If bot protection challenges the gateway's POSTs to
     `/whatsapp-events`, add a rule that skips that path.

  **Sound for new messages:** an incoming message plays a short chime on every page of the app, for
  any number the user may read, if they have the whole inbox (`whatsapp_chats/_sound.html.erb`,
  `window.waSound`). Not when that chat is on screen in the focused tab, and once per message
  however many tabs are open. The inbox also sounds for messages it finds by asking again, so it
  works (up to 30s late) with the live connection down; other pages need the live connection. The
  bell in the panel's header turns it off for that browser. A browser that blocks sound allows it
  after one click or key press on the page.

  **Pins:** a chat pinned to the top of the list, and up to 3 messages pinned in a chat, are the
  company's own (`whatsapp_pins`, central database): everyone sees them, and they stay until
  someone unpins them. Up to 20 chats per number. Evolution cannot pin on the phone, so nothing
  is pinned in WhatsApp itself. The migration brings over the older per-user pins from
  `storage/whatsapp/pinned/`.

  **Archived chats:** a chat archived in the dock stays under "Archived" for everyone, through new
  messages and new logins, until someone unarchives it (`whatsapp_archived_chats`, central
  database). A group is archived on all of the company's numbers, a customer's chat on that number
  only. Archiving here also archives the chat on the phone. Archiving on the phone does not reach
  the app, as Evolution drops WhatsApp's archived flag. The migration brings over
  `storage/whatsapp/archived/`.

  Allowed browser origins come from `ACTION_CABLE_ORIGINS`, comma-separated
  (`config/environments/production.rb`); it must hold the address people open the app on.
  Each event is logged as one line, `[WhatsappEvents] <instance> <event> → n broadcast(s)`,
  without its content.

  **Reconnect loop:** after the gateway container is stopped and started, Evolution can end up
  holding two connections on one WhatsApp session. WhatsApp drops each in turn, so the gateway
  logs `conflict … "replaced"` and sends `connection.update` webhooks about once a second. The app
  logs one warning (`the WhatsApp connection is flapping`), and the panel waits for the state to
  settle instead of reloading on every change. Fix it with `docker restart evolution-evolution-api-1`;
  the number stays linked.

  **Troubleshooting:** a grey dot means `EVOLUTION_WEBHOOK_URL` is not loaded. An amber dot that
  stays amber means the socket is not getting through: check nginx's `/cable` location, the
  allowed origins and Redis. A green dot with no new messages means the webhook is not arriving:
  check `docker logs evolution-evolution-api-1 | grep -i webhook` and Cloudflare.
- **Receiving**: photos show WhatsApp's small preview. Voice notes and documents appear as a label,
  such as "🎤 Voice message" or the file name, and are not downloaded.

## New numbers as leads

Settings → WhatsApp → **New numbers as leads** is a per-company setting (`WhatsappSetting`, central
table `whatsapp_settings`). It covers numbers that no lead, customer or supplier has as their mobile.
Numbers are matched on their last 10 digits, so `0300-1234567` and `+92 300 1234567` count as the
same number.

- **Off** (default): nothing happens.
- **With a button**: in the WhatsApp inbox (super admins, admins and developers), a chat with such a
  number shows a bar with **Create lead** (`POST /whatsapp-chats/lead`,
  `WhatsappChatsController#make_lead`). Once the lead exists, the bar links to it.
- **Automatically**: the button, plus the first incoming message from such a number creates the
  lead by itself. The webhook (`WhatsappEventsEndpoint` → `WhatsappAutoLead`) never switches
  tenant. It queues `WhatsappLeadJob` on the `default` queue, which runs on the company's database.
  Each number is queued at most once a day per company (a Redis claim). Messages you send, groups,
  and messages over a day old are ignored.

Both paths go through `WhatsappLeadMaker` → `LeadIntake` with `with_sys_user: false`, so **only a
Lead is created**. No customer or supplier record is made:

- Name: the person's WhatsApp name with emoji removed, or `+92…` if they have none.
- Mobile: `+<international digits>`.
- `cms_data`: `source: "WhatsApp"`, plus `created_via: "WhatsApp"` or `"WhatsApp (automatic)"`.
- Lead source: the one chosen in the setting. If none is chosen, it uses a lead source titled
  "WhatsApp" when the company has one.
- Assignment: the same pool assignment as any new lead.

A number that is already a lead is never made twice, and a number that belongs to a customer or
supplier is left alone.

The automatic path needs Sidekiq working the `default` queue. Locally only `pdf` is usually
started, so the job waits in Redis until a `default` worker runs.

## Welcome message

Settings → WhatsApp → **Welcome message** is a per-company text (`WhatsappSetting#welcome_enabled` /
`#welcome_message`, central `whatsapp_settings`). When it is on, someone's first message to any of the
company's numbers gets that text as an automatic reply, sent from the number they messaged.

- The webhook (`WhatsappEventsEndpoint` → `WhatsappWelcome.consider`) looks only at incoming
  one-to-one messages under 10 minutes old. Groups, messages you send, and history replayed after a
  reconnect are ignored. It queues `WhatsappWelcomeJob` on the `pdf` queue, without the tenant lock,
  because the job touches no tenant database.
- "First message" means the chat has no earlier message from either side. The webhook checks the
  app's copy (`whatsapp_messages`, indexed on instance + remote_jid + sent_at), and the job checks
  it again along with the gateway's own store. Messages less than 2 minutes before the new one count
  as the same first contact, so "Hi / Price? / Available?" gets one welcome. If the company messaged
  someone first (a PDF, or a dock chat), their reply is not welcomed.
- Each chat is queued at most once a day (a Redis claim). After that, the welcome itself is part of
  the chat's history, so the chat is never welcomed again.
- The job is not retried, because a timeout could otherwise send the welcome twice. The sent welcome
  is saved to `whatsapp_messages` with no `sent_by`.

Deploy: run migration `20261124113427` on the central DB. It is guarded, so running it on tenant DBs
is harmless.

## Save contact

In the chat dock, **Save** in a chat's Contact info (or **Save contact** on a group sender's name)
gives the number a name (`WhatsappContact`, central `whatsapp_contacts`, one per company and number).
That name wins over every other name for the number, in the chat list, its search, group senders,
members and @mentions. It does not make the number a lead, so **Create lead** is still offered.

**Also save it in the phone's contacts** writes the contact into the address book of the phone the
chat's number is linked on, as WhatsApp Web's "Sync contact to phone" does. Evolution API has no
endpoint for this, so a small add-on runs inside the gateway: `doc/evolution/phone-contacts.cjs`.
It hooks Baileys' socket factory to know each linked number's connection, and calls Baileys'
`addOrEditContact` with `saveOnPrimaryAddressbook`. Evolution itself is not changed. If the add-on
fails to load, Evolution runs as before and only this option is missing.

To turn it on, on each gateway server:

```sh
mkdir -p ~/evolution/addons
cp doc/evolution/phone-contacts.cjs ~/evolution/addons/
# in ~/evolution/docker-compose.yml, on evolution-api (see doc/evolution-api.docker-compose.yml):
#   environment:  NODE_OPTIONS: "--require /addons/phone-contacts.cjs"
#   ports:        - "127.0.0.1:8091:8091"
#   volumes:      - ./addons:/addons:ro
cd ~/evolution && docker compose up -d evolution-api
curl -s -H "apikey: $EVOLUTION_API_KEY" http://127.0.0.1:8091/phone-contacts/health
#   → {"ok":true,"numbers":["923001112222", …]}   (the numbers linked right now)
docker logs evolution-evolution-api-1 2>&1 | grep phone-contacts | tail -2
#   → [phone-contacts] watching WhatsApp connections
#     [phone-contacts] listening on 8091
```

The add-on opens port 8091 only in the process that loads Baileys, which is Evolution itself.
`NODE_OPTIONS` also reaches npm and the prisma steps that start before Evolution; when every
process opened the port, npm got it first, and every save answered "not connected". With this
file, `EADDRINUSE` in the log means an old copy is still in `~/evolution/addons/`.
The `docker compose up -d` restart keeps linked numbers; they reconnect on their own.

Then set `EVOLUTION_CONTACTS_URL=http://127.0.0.1:8091` for the web app (Sidekiq does not use it)
and restart it. Like port 8080, 8091 is bound to 127.0.0.1 only and takes the same API key.

- QR-linked numbers only. An official (Cloud API) number has no phone address book.
- At most 30 contacts an hour per number are saved to the phone (`WhatsappPhoneContacts::PER_HOUR`),
  because a burst of address-book changes looks automated. Past that, the contact is still saved in
  the CRM.
- If the phone save fails (the phone is not connected, or WhatsApp refuses), the CRM copy stands and
  the dock says why. `whatsapp_contacts.phone_error` keeps the last reason, and `on_phones` records
  each phone it was saved in.
- The phone must be online for the contact to reach its address book. WhatsApp syncs it like a
  contact added on WhatsApp Web.
- Saving contacts on your side is not a known protection against bans. Bans mostly follow customers
  reporting or blocking the number, and many first messages to people who never wrote. Asking customers
  to save *your* number is what WhatsApp itself recommends.
- Re-copy the add-on when upgrading Evolution. It relies on Baileys' `addOrEditContact` (present
  in Baileys 7) and on Evolution loading Baileys with `require("baileys")`.

Deploy: run migration `20261222151408` on the central DB. It is guarded.

### Older messages from the phone (same add-on)

WhatsApp gives a linked device only its latest months of messages when it is paired, so a chat in the
dock used to stop there. At that point the dock now shows **Get older messages from the phone**. It
asks the phone for the 50 messages before the oldest one held, as WhatsApp Web does; after the first
time in a chat, scrolling to the top asks for more. No relink is needed, and Evolution stores what
arrives by itself.

`doc/evolution/phone-contacts.cjs` provides it (`POST` / `GET /chat-history` on port 8091), so it
needs that add-on's setup above, `EVOLUTION_CONTACTS_URL` included. A server that already runs the
add-on only needs the new copy of the file:

```sh
cp doc/evolution/phone-contacts.cjs ~/evolution/addons/
docker restart evolution-evolution-api-1      # linked numbers reconnect on their own
docker logs evolution-evolution-api-1 2>&1 | grep phone-contacts | tail -3
#   and, once someone uses the button:
#     [phone-contacts] the phone of 923001112222 sent 50 older messages
```

- The phone must be online and still have the messages. The dock waits 45 seconds, then says so.
- QR-linked numbers only. At most 200 requests an hour per number (`WhatsappPhoneHistory::PER_HOUR`).
- "The WhatsApp gateway needs its add-on updated": the old copy of the file is still running.
- What has been fetched is also saved in `whatsapp_messages`, so search and the lead page find it
  (one-to-one chats). The lead page's card shows the last 12 months, at most 1,000 messages.

### The phone's own calls (same add-on)

The dock's **Calls** tab lists every call of a number, newest first: incoming, outgoing and missed,
voice and video, with the length, who took it in the CRM, and its recording. Calls also show in the
chat and, for the last day's, in the CRM's call log. For a QR-linked number that includes calls made
or answered on the phone itself (`WhatsappPhoneCalls`):

- Evolution's `CALL` webhook event says when an incoming call rings and stops. The app adds that event
  to each number's webhook by itself.
- It says nothing of outgoing calls or of how long a call lasted. The phone shares its call log with
  linked devices, but Baileys throws it away, so `phone-contacts.cjs` passes it on. Copy the new file
  and restart the gateway as above. Without it, only incoming calls show, with no length.
- Calls from before the new add-on runs come only when a number is linked again (**Sync chat
  history**). They are listed in the tab only.

```sh
docker logs evolution-evolution-api-1 2>&1 | grep "told of" | tail -3
#   [phone-contacts] the phone of 923001112222 told of 1 call(s)
```

Deploy: run migration `20261228145827` and `20261228161241` on the central DB (both guarded), then
restart Puma and Sidekiq.

### Old photos, voice notes and documents (media-reupload add-on)

WhatsApp keeps a file on its servers for a few weeks. After that, opening an old photo in the dock
(or "Save older media") must ask the phone to send it again, as WhatsApp Web does. Evolution
2.3.7/2.3.8 (Baileys 7.0.0-rc.9) never manages it, and relinking does not help:

1. Baileys reads the HTTP status from `error.status` (its errors keep it on `error.output.statusCode`)
   and counts only 404/410. WhatsApp's CDN answers **403** for most expired links.
2. Evolution stores `mediaKey` as base64 text. The retry request derived its key from the text, so the
   phone refused it: `Failed to re-upload media (3)` (DECRYPTION_ERROR). Fixed in Baileys 7.2.0.
3. Unless the request sets `ServerErrorReceipt.keepMediaKey` (field 2, which no Baileys version sends),
   the phone re-encrypts the file with a **new key it never sends back**: the phone answers SUCCESS,
   but the new file fails with `bad decrypt`.

`doc/evolution/media-reupload.cjs` fixes all three without changing Evolution. It wraps Baileys'
`downloadMediaMessage` (retry on 403/404/410) and each connection's `updateMediaMessage` (mediaKey as
bytes, `keepMediaKey: true`, a `MEDIA_REUPLOAD_TIMEOUT_MS` limit of 40 s by default). No relink, no app
change, no new port. The phone must be online and still have the file. `MEDIA_REUPLOAD_DISABLED=1`
turns it off; `MEDIA_REUPLOAD_DIAGNOSE=1` logs details when a re-sent file will not open.

```sh
cp doc/evolution/media-reupload.cjs ~/evolution/addons/
# in ~/evolution/docker-compose.yml, on evolution-api:
#   NODE_OPTIONS: "--require /addons/phone-contacts.cjs --require /addons/media-reupload.cjs"
cd ~/evolution && docker compose up -d evolution-api
docker logs evolution-evolution-api-1 2>&1 | grep media-reupload | tail -3
#   → [media-reupload] active (phone answer timeout 40 s)
#   and, when an old file is opened:
#     [media-reupload] file 3EB0… expired on WhatsApp (403), asking the phone to send it again
#     [media-reupload] file 3EB0… re-sent by the phone and downloaded
```

## Troubleshooting

- **"WhatsApp is not linked for this company"**: link it in step 3. Check the phone is online.
- **Stuck at "Preparing the PDF…"**: Sidekiq is not processing the `pdf` queue.
- **"+92… is not on WhatsApp"**: the party's mobile has no WhatsApp account. Step one checks this
  (`EvolutionApi#on_whatsapp?`) before any PDF is rendered. Fix the number on the party.
- **"The WhatsApp gateway could not be reached"**: the container is down, or `EVOLUTION_API_URL` is wrong.
  Run `docker compose ps` and `docker compose logs evolution-api`.

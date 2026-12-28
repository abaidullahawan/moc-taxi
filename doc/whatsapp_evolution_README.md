# WhatsApp via Evolution API: how the integration works

This README is for developers. It covers how the app talks to WhatsApp through
[Evolution API](https://github.com/evolution-foundation/evolution-api): how the parts
fit together, where data lives, and what to watch out for. For feature details
(Send PDF, chat dock, auto leads, welcome message), see
[whatsapp_evolution_api.md](whatsapp_evolution_api.md).

> **Unofficial channel.** Evolution links to WhatsApp as a device (Baileys), the same
> way WhatsApp Web does. WhatsApp's terms do not allow this, and a number that sends
> in bulk can be banned. Everything here sends one message per user action. Never
> build bulk sending or bulk number lookups on top of it.

---

## 1. Architecture

```
                         ┌───────────────────────────── Rails app ─────────────────────────────┐
  Phone (WhatsApp)       │                                                                     │
      ▲  linked device   │  Controllers / jobs ──▶ WhatsappNumber#gateway ──▶ EvolutionApi ───┼──┐ REST + apikey
      │                  │                                                                     │  │
┌─────┴──────────────┐   │  POST /whatsapp-events (Rack, no login, no tenant switch)           │  │
│  Evolution API     │───┼─▶ WhatsappEventsEndpoint                                            │  │
│  (Docker)          │   │      ├─ WhatsappMessage.capture   → central whatsapp_messages       │  │
│  + its Postgres    │◀──┼──────┼─ ActionCable broadcast     → WhatsappChatChannel → chat dock │  │
│  (message store)   │   │      ├─ WhatsappChatList / Labels / Mentions cache updates          │  │
└────────────────────┘   │      ├─ WhatsappAutoLead   → WhatsappLeadJob (tenant DB)            │  │
          ▲              │      └─ WhatsappWelcome    → WhatsappWelcomeJob                     │  │
          └──────────────┴─────────────────────────────────────────────────────────────────────┴──┘
```

- **Outbound** (send, read, list): the app calls Evolution's REST API with the global
  `apikey`, always through `EvolutionApi`.
- **Inbound** (new messages, ticks, connection changes, labels): Evolution POSTs a
  webhook per event to `/whatsapp-events`. The app saves the event and pushes it to open
  browsers over ActionCable.
- **Two message stores.** Evolution keeps its own Postgres store, which the chat dock
  reads with `findChats` / `findMessages`. The app keeps its own copy in the central
  `whatsapp_messages` table, which the lead page's WhatsApp card reads.

### The tenant rule

Switching tenant databases is process-wide (`ApplicationRecord.set_connection`). So
**the webhook, the ActionCable channel and most WhatsApp jobs never switch tenant.**
Everything they need is in **central** tables, keyed by `company` (the tenant's
connection key, e.g. `production_ews`):

| Central table | Model | Holds |
|---|---|---|
| `whatsapp_numbers` | `WhatsappNumber` | Each linked number: instance name, label, default, assigned users, provider |
| `whatsapp_messages` | `WhatsappMessage` | The app's copy of one-to-one messages (no groups or status) |
| `whatsapp_settings` | `WhatsappSetting` | Per-company options: lead mode, welcome message, share-all-chats, Cloud API pilot |
| `whatsapp_templates` | `WhatsappTemplate` | Saved replies, with an optional photo or PDF |

Only jobs that must write tenant data, such as `WhatsappLeadJob` and
`WhatsappCallLogJob`, switch tenant, under `ActiveJobTenantLock`.

---

## 2. Instances and numbers

Each linked phone is one **Evolution instance**. A company (tenant) can link up to 10
numbers (`WhatsappNumber::MAX_PER_COMPANY`).

| | Instance name |
|---|---|
| First number of a company | `<prefix>-<tenant key>` e.g. `mocpos-production_ews` (`EvolutionApi.instance_name`) |
| Later numbers | `<prefix>-<tenant key>-<6 hex>` e.g. `mocpos-production_ews-3fa9c1` |
| Official Cloud API number | `cloud-<phone_number_id>` (not Evolution; see §9) |

`EVOLUTION_INSTANCE_PREFIX` (default `mocpos`) keeps dev, staging and prod apart when
they share one gateway. moc-batha uses `mocbatha`.

**Which number sends.** `WhatsappNumber.pick_for(numbers, user)` picks the number the
user is assigned to, or else the company default. An assigned number that is not linked
is an error. The send never falls back to the default, so a customer never hears from a
number they don't expect.

**Getting a client.** Always go through `number.gateway`. It returns `EvolutionApi.new(instance)`,
or `WhatsappCloudApi.new(number)` for a cloud number. Both answer the same methods, so
callers don't branch.

---

## 3. Configuration

| Variable | Where | Meaning |
|---|---|---|
| `EVOLUTION_API_URL` | web **and** Sidekiq | Gateway base URL, e.g. `http://127.0.0.1:8080` |
| `EVOLUTION_API_KEY` | web **and** Sidekiq | Evolution's global `AUTHENTICATION_API_KEY` |
| `EVOLUTION_INSTANCE_PREFIX` | web **and** Sidekiq | Optional, default `mocpos` |
| `EVOLUTION_WEBHOOK_URL` | web | The app's base URL **as the gateway reaches it**. Unset = no webhooks, so no live updates, no saved copy, no auto leads and no welcome |
| `ACTION_CABLE_ORIGINS` | web | Extra allowed browser origins, comma-separated |
| `ACTION_CABLE_REDIS_URL` | web | Optional; defaults to Redis DB 1 (`config/cable.yml`) |

`EvolutionApi.configured?` is false without the URL and key. `EvolutionApi.new` then
raises `EvolutionApi::NotConfigured`.

On production, env vars are `passenger_env_var` lines in the nginx site. Sidekiq has its
own systemd override. Set them in both places.

---

## 4. Running the gateway

The compose file is [evolution-api.docker-compose.yml](evolution-api.docker-compose.yml).
It pins `evoapicloud/evolution-api:v2.3.7` with its own Postgres.

```sh
mkdir -p ~/evolution && cp doc/evolution-api.docker-compose.yml ~/evolution/docker-compose.yml
cd ~/evolution
echo "EVOLUTION_API_KEY=$(openssl rand -hex 32)" > .env
docker compose up -d
curl -s http://127.0.0.1:8080/ -H "apikey: $(cut -d= -f2 .env)"   # welcome JSON
```

These gateway settings matter to the app:

| Setting | Why |
|---|---|
| Port bound to `127.0.0.1` | The key can send as every linked company. Never expose 8080 publicly |
| `DATABASE_SAVE_DATA_NEW_MESSAGE`, `_HISTORIC`, `_CHATS`, `_CONTACTS`, `DATABASE_SAVE_MESSAGE_UPDATE` = `"true"` | The chat dock reads Evolution's store. Without them the dock is empty and has no ticks |
| `DATABASE_SAVE_IS_ON_WHATSAPP` = `"true"`, `_DAYS` = `3650` | Remembers which phone each private LID (`…@lid`) belongs to (`EvolutionApi#lid_phones`) |
| `DEL_INSTANCE` = `"false"` | Keeps an instance when its phone goes offline |

**After creating the gateway database, run [evolution-message-indexes.sql](evolution-message-indexes.sql)**
on its Postgres. Evolution 2.3.x does not index `Message` by chat or by key id. Without
the indexes, every thread open and every media download scans every message on the
gateway, which took seconds on production.

```sh
docker exec -i <evolution-postgres-container> psql -U evolution -d evolution \
  < doc/evolution-message-indexes.sql
```

---

## 5. Linking a number (QR flow)

Settings → WhatsApp (`/settings/whatsapp`, `WhatsappConnectionsController` and
`WhatsappNumbersController`):

1. **Add number** creates a `WhatsappNumber` row.
2. **Show QR code** calls `EvolutionApi#connect`, which:
   - creates the instance if it is missing (`integration: WHATSAPP-BAILEYS`, `syncFullHistory: true`);
   - turns on `syncFullHistory` (`#sync_full_history`). It **must** be on before the
     QR is shown: WhatsApp sends a device its history only when it pairs;
   - returns the QR (`base64`) and pairing code;
   - marks the instance relinked for `WhatsappHistoryJob`.
3. The user scans the QR in WhatsApp → Linked devices. The page polls the state until
   it reads `open`.

States from `EvolutionApi#state`: `open` (linked), `connecting` (waiting for a scan),
`close` (logged out), `nil` (no instance yet).

- **Unlink** calls `#logout`. The instance stays, so linking again needs only a scan.
- **Remove** calls `#logout`, then `#delete_instance`, and moves the number's users to
  the default.
- **Sync chat history** unlinks the number and asks for a relink. Once the number is
  `open` again, `WhatsappHistoryBackfillJob` copies the phone's history into
  `whatsapp_messages`. Evolution has no endpoint for on-demand history, so relinking is
  the only way to get older history.

`EvolutionApi.cached_instances` keeps `fetchInstances` in `SharedCache` (Redis) for 2
minutes, for screens that only need to know which numbers are linked. A
`connection.update` webhook, Unlink and Remove clear it.

---

## 6. Outbound: `EvolutionApi` endpoints

All calls are in [app/services/evolution_api.rb](../app/services/evolution_api.rb). The
default timeout is 30 s; media calls get 90–120 s.

| Method | Evolution endpoint | Used by |
|---|---|---|
| `state` / `connected?` | `GET /instance/connectionState/:i` | Settings, sends |
| `connect` | `POST /instance/create`, `GET /instance/connect/:i` | QR linking |
| `logout` / `restart` / `delete_instance` | `/instance/logout`, `/restart`, `/delete` | Settings, `WhatsappHealthJob` |
| `.instances` | `GET /instance/fetchInstances` | One call for every number's state |
| `on_whatsapp?` / `whatsapp_numbers` | `POST /chat/whatsappNumbers/:i` | Pre-send check; ledger lists (cached about a week) |
| `send_text` | `POST /message/sendText/:i` | Chat dock, welcome |
| `send_media` / `send_document` | `POST /message/sendMedia/:i` | Dock attachments, Send PDF |
| `send_voice` | `POST /message/sendWhatsAppAudio/:i` | Dock voice notes (ffmpeg via `WhatsappVoice`) |
| `react` / `edit_message` / `delete_message` | `sendReaction`, `chat/updateMessage`, `chat/deleteMessageForEveryone` | Dock |
| `mark_read` | `POST /chat/markMessageAsRead/:i` | Dock |
| `chats` / `messages` / `contacts` | `findChats`, `findMessages`, `findContacts` | Dock list and threads |
| `media` | `POST /chat/getBase64FromMediaMessage/:i` | Opening a photo, voice note or file |
| `groups` / `group_info` | `group/fetchAllGroups`, `group/findGroupInfos` | Group names (`WhatsappGroupNames`) |
| `archive_chat` | `POST /chat/archiveChat/:i` | Dock archive |
| `labels` / `chat_labels` / `set_label` | `label/findLabels`, `chat/findChatByRemoteJid`, `label/handleLabel` | WhatsApp Business labels |
| `webhook` / `set_webhook` | `GET /webhook/find/:i`, `POST /webhook/set/:i` | `WhatsappLive.ensure_webhook` |

Things to know when adding a call:

- Every failure becomes `EvolutionApi::Error`, with a readable message. "Could not be
  reached" means the connection failed; "+92… is not on WhatsApp" means the number has
  no account. Pass `allow_missing: true` to get `nil` on a 404.
- `number:` takes international digits (`923001234567`) or a chat jid. Evolution accepts
  both.
- Many chats arrive under a private LID (`1800…@lid`), with the phone jid in
  `remoteJidAlt`. `#messages` matches both. Do the same in new lookups.
- `on_whatsapp?` goes through the phone. Check one number per click, never a list.
  `lid_phones` reads Evolution's own cache, so asking for many LIDs at once is safe.
- Sends are **not retried**. A timeout can come back after WhatsApp has delivered the
  message, so a retry could send it twice. That is why `WhatsappDocumentJob`,
  `WhatsappWelcomeJob` and the history jobs use `retry: false`.

---

## 7. Inbound: webhooks and live updates

### Registering the webhook

`WhatsappLive.ensure_webhook(gateway)` runs when the dock or inbox loads. At most once
every 10 minutes per instance, it checks Evolution's webhook. If the URL, events or
token differ, it sets them:

- URL: `EVOLUTION_WEBHOOK_URL` + `/whatsapp-events`
- Events: `MESSAGES_UPSERT MESSAGES_UPDATE MESSAGES_DELETE SEND_MESSAGE CONNECTION_UPDATE LABELS_EDIT LABELS_ASSOCIATION`
- Header `X-Whatsapp-Token`: `HMAC-SHA256(secret_key_base, "whatsapp-events:<instance>")`

So a new instance starts sending webhooks the first time someone opens its inbox.
Rotating `secret_key_base` makes every token invalid until each webhook is set again.

### Receiving: `POST /whatsapp-events`

[WhatsappEventsEndpoint](../app/services/whatsapp_events_endpoint.rb) is a bare Rack
endpoint, mounted in `config/routes.rb`, not a controller. It has no login, no tenant
switch and no `Parameters:` log line, because the body carries message text. In order:

1. It rejects bodies over 2 MB (413), invalid JSON (400), and a wrong or missing token
   for `body['instance']` (401).
2. On `connection.update`: flap detection (`WhatsappLive.note_connection`) and
   `EvolutionApi.forget_instances`.
3. `WhatsappMentions.remember`: learns LID → phone pairs from the message keys.
4. `WhatsappLive.event_for` reduces the body to small events (`message`, `status`,
   `connection`, `labels`, `changed`) and broadcasts each on the stream
   `whatsapp:<instance>`. Events tied to a phone also go to `whatsapp:<instance>:<phone>`,
   for docks limited to one lead's chat.
5. `WhatsappMessage.capture` saves messages and ticks to `whatsapp_messages`. If saving
   fails, it is logged; the broadcast still happens and the reply is still 204.
6. `WhatsappChatList.changed` and `WhatsappLabels.changed` invalidate cached lists and
   labels.
7. `WhatsappAutoLead.consider` may queue `WhatsappLeadJob`, and
   `WhatsappWelcome.consider` may queue `WhatsappWelcomeJob`.
8. It answers **204** and logs one line: `[WhatsappEvents] <instance> <event> → n broadcast(s)`.

### The browser side

The dock never subscribes to an instance by name. `WhatsappChatsController#index` /
`#live_ticket` hand it a signed **ticket** (`WhatsappLive.ticket`, valid 24 h,
`message_verifier(:whatsapp_live)`). The ticket names one instance, one instance plus
one phone, or a list of instances ("All numbers"). `WhatsappChatChannel` only verifies
the signature and streams from what the ticket names. It does no database access.

ActionCable runs on Redis DB 1, so a webhook handled by one Passenger process reaches a
socket held by another. Production nginx needs the `/cable` location (see
[whatsapp_evolution_api.md](whatsapp_evolution_api.md#whatsapp-chat-dock-leads-page)).

---

## 8. Background jobs

| Job | Queue | Tenant? | Does |
|---|---|---|---|
| `WhatsappDocumentJob` | `pdf` | no | Sends a rendered PDF (`send_document`), after `PdfExportJob` |
| `WhatsappWelcomeJob` | `pdf` | no | Sends the welcome reply to a chat's first message |
| `WhatsappLeadJob` | `default` | **yes** | Makes a Lead for a new number (`WhatsappLeadMaker` → `LeadIntake`) |
| `WhatsappHistoryJob` | `default` | no | Copies a lead's phone history into `whatsapp_messages` for the lead card |
| `WhatsappHistoryBackfillJob` | `default` | no | Copies a relinked phone's whole history ("Sync chat history") |
| `WhatsappHealthJob` | `default`, cron every 30 min | no | Restarts "open" numbers that have stopped receiving |
| `WhatsappCallLogJob` | `default` | **yes** | Cloud numbers only: writes a finished call to `CallLog` |

The cron entry comes from `WhatsappHealthJob.cron_hash`, merged into
`EmailSchedule` (sidekiq-cron). Locally only the `pdf` queue is usually running, so
`default`-queue jobs wait in Redis.

One-off: `bin/rails whatsapp:backfill_messages [COMPANY=… DAYS=90]` copies Evolution's
store into `whatsapp_messages`. It reads only the gateway's database, never the phone.

---

## 9. State the app keeps besides the tables

| What | Where | Why |
|---|---|---|
| Chats read in the dock | `WhatsappReadMarks`, a JSON file per instance under `storage/` | Marking read through the API never lowers Evolution's unread count |
| Chats archived in the dock | `WhatsappArchivedChat`, central table `whatsapp_archived_chats` (a group: on all of the company's numbers) | Evolution 2.3.7 drops WhatsApp's archived flag |
| Chat list | `WhatsappChatList` (cache) | `findChats` sorts every message of a number (seconds on a big one); kept until a webhook says the list moved. Only with the webhook on |
| Labels per chat | `WhatsappLabels` (cache) | `findChats` doesn't return labels; one request per chat |
| Group subjects | `WhatsappGroupNames` (cache, 1 day) | Evolution often stores groups without a name |
| LID → phone | `WhatsappMentions` (cache) | Shows `@mentions` and LID chats as names or numbers, not 15-digit codes |

Use `SharedCache` (Redis), not `Rails.cache`, for anything that must outlive a request:
a company switch clears `Rails.cache`.

---

## 10. Official Cloud API numbers (same interface)

`WhatsappNumber#provider` is `'evolution'` (QR-linked) or `'cloud'` (Meta's WhatsApp
Cloud API, pilot only, behind `WhatsappSetting#cloud_api_enabled`). A cloud number:

- uses `WhatsappCloudApi`, which answers the same methods as `EvolutionApi`;
- uses the instance name `cloud-<phone_number_id>`, so the message store, read marks
  and live streams, which are all keyed by instance, work unchanged;
- receives Meta's webhook in `WhatsappCloudEvents`. It reshapes each event as an
  Evolution event and sends it through `WhatsappEventsEndpoint.process`, so the
  pipeline in §7 is shared.

When you add a feature, add it to both clients, or check `number.cloud?`.

---

## 11. Local development

1. Run the gateway as in §4. It lives in `~/evolution`, container `evolution-evolution-api-1`.
2. Export the variables (the key is in `~/evolution/.env`):
   ```sh
   export EVOLUTION_API_URL=http://127.0.0.1:8080
   export EVOLUTION_API_KEY=$(cut -d= -f2 ~/evolution/.env)
   export EVOLUTION_INSTANCE_PREFIX=mocpos-dev   # anything that is not prod's
   ```
3. **Webhooks need Puma on the Docker bridge address.** The container reaches the host
   only at its network's gateway IP (e.g. `172.19.0.1`). `rails s` binds a single
   address, so start Puma directly with both binds:
   ```sh
   BRIDGE=$(docker network inspect evolution_default -f '{{(index .IPAM.Config 0).Gateway}}')
   export EVOLUTION_WEBHOOK_URL=http://$BRIDGE:3000
   bundle exec puma -b tcp://127.0.0.1:3000 -b tcp://$BRIDGE:3000
   ```
   Open the app on `http://localhost:3000`. ActionCable's dev origin check expects
   localhost.
4. Check the endpoint from inside the container. An unsigned call must get **401**:
   ```sh
   docker exec evolution-evolution-api-1 wget -qO- --post-data='{}' http://$BRIDGE:3000/whatsapp-events
   ```
5. After testing on another port, re-point or disable that instance's webhook.
   Otherwise Evolution keeps retrying a dead URL (up to 10 attempts per event).

The local gateway may have a **real phone** linked. Anything you send from dev goes to
real people.

### Tests

Tests never reach a real gateway. `test/support/fake_evolution.rb` is an in-memory
Evolution:

```ruby
FakeEvolution.start!
FakeEvolution.link('mocpos-test', phone: '923001112222')
# … exercise the app …
FakeEvolution.calls   # => [[:get, '/instance/connectionState/mocpos-test'], …]
FakeEvolution.stop!   # teardown
```

See `test/integration/whatsapp_*_test.rb`. When you add an `EvolutionApi` call, teach
`FakeEvolution` its route.

---

## 12. Operations: known failure modes

**"Open" but nothing arriving (silent link).** WhatsApp can stop delivering to a
linked device while the gateway still reports `open`. Unread badges can still change,
so they prove nothing. Check the newest stored message per instance:
```sql
-- in the gateway's Postgres
SELECT i.name, max(m."messageTimestamp") FROM "Message" m JOIN "Instance" i ON i.id = m."instanceId"
GROUP BY i.name ORDER BY 2;
```
`WhatsappHealthJob` restarts a number that has been quiet for 24 h (`QUIET_AFTER`), at
most once per 12 h. A link that WhatsApp itself has dropped needs the phone to re-link.
Settings → WhatsApp warns about it.

**Backlog flood after a gateway restart or upgrade.** Restarting or upgrading the
gateway after numbers have been silent releases their held-back messages at once:
hundreds of webhooks a minute, plus a busy gateway that makes dock requests wait up to
the 30 s timeout. On a server with few web workers, that fills the request queue. Do
gateway restarts and upgrades at night.

**Reconnect loop ("conflict: replaced").** After the container is stopped and started,
Evolution can hold two connections on one session, and `connection.update` arrives about
once a second. The app logs `the WhatsApp connection is flapping`. Fix it with
`docker restart evolution-evolution-api-1`; the number stays linked.

**Only recent history after linking.** The number was linked without `syncFullHistory`.
Relink it (Settings → WhatsApp → Sync chat history), or use **Get older messages from the phone** at
the top of a chat, which needs no relink (see "Older messages from the phone" in
[whatsapp_evolution_api.md](whatsapp_evolution_api.md)).

**Slow threads, lists or media.** Check that
[evolution-message-indexes.sql](evolution-message-indexes.sql) has been run on **that**
gateway host. Each host has its own gateway.

**Old media fails (502 from mmg.whatsapp.net).** WhatsApp's CDN drops files after a
few weeks. Media is fetched on demand, not stored when it arrives.

**Dock status dot:** grey means `EVOLUTION_WEBHOOK_URL` is not set; amber that stays
amber means the socket is blocked (nginx `/cable`, origins, Redis); green with nothing
new means webhooks are not arriving (gateway logs, Cloudflare rules on `/whatsapp-events`).

**Upgrading Evolution.** The compose file pins v2.3.7. v2.3.8 fixes some silent
links, but its first reconnect releases the backlog (see above). The 2.4.0 release
candidates need a licence activation before the business endpoints work. Check upstream
release notes and the LICENSE first, take a `pg_dump -Fc` of the gateway database, and
change only the image tag.

---

## 13. File map

| Area | Files |
|---|---|
| Gateway client | `app/services/evolution_api.rb`, `app/services/whatsapp_cloud_api.rb` |
| Numbers and settings | `app/models/whatsapp_number.rb`, `whatsapp_setting.rb`, `whatsapp_template.rb`; `app/controllers/whatsapp_connections_controller.rb`, `whatsapp_numbers_controller.rb`, `whatsapp_templates_controller.rb` |
| Webhook and live updates | `app/services/whatsapp_events_endpoint.rb`, `whatsapp_live.rb`, `app/channels/whatsapp_chat_channel.rb`, `app/services/whatsapp_cloud_events.rb` |
| Message copy | `app/models/whatsapp_message.rb`, `lib/tasks/whatsapp_messages.rake`, `app/jobs/whatsapp_history_job.rb`, `whatsapp_history_backfill_job.rb` |
| Chat dock / inbox | `app/controllers/whatsapp_chats_controller.rb`, `app/services/whatsapp_inbox.rb`, `whatsapp_chat_list.rb`, `whatsapp_read_marks.rb`, `whatsapp_archive.rb`, `whatsapp_labels.rb`, `whatsapp_group_names.rb`, `whatsapp_mentions.rb`, `whatsapp_voice.rb`, `app/views/whatsapp_chats/` |
| Send PDF / ledgers | `app/controllers/whatsapp_shares_controller.rb`, `app/services/whatsapp_delivery.rb`, `whatsapp_ledger.rb`, `app/jobs/whatsapp_document_job.rb` |
| Leads and welcome | `app/services/whatsapp_auto_lead.rb`, `whatsapp_lead_maker.rb`, `whatsapp_welcome.rb`, `app/jobs/whatsapp_lead_job.rb`, `whatsapp_welcome_job.rb` |
| Health | `app/services/whatsapp_health.rb`, `app/jobs/whatsapp_health_job.rb` |
| External API | `app/controllers/api/whatsapp_api_controller.rb` (`GET /api/…/whatsapp/messages`, `POST …/leads/:id/whatsapp`) |
| Gateway setup | `doc/evolution-api.docker-compose.yml`, `doc/evolution-message-indexes.sql` |
| Tests | `test/support/fake_evolution.rb`, `test/integration/whatsapp_*_test.rb` |

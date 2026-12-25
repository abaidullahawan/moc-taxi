-- Indexes for Evolution API's Postgres (the WhatsApp gateway's own database,
-- not the app's). Evolution 2.3.x ships its "Message" table with indexes on
-- the primary key and "instanceId" only, while the inbox reads it by chat:
--
--   findMessages (every thread open, "Load earlier", mark-as-read and the
--   chat list's unread recount) filters on key->remoteJid OR key->remoteJidAlt
--   and runs a COUNT plus the page, so without these both are full scans of
--   every message of every number on the gateway: ~300 ms a call at 100,000
--   messages, growing with the table. With them: ~25 ms.
--
--   findChats (every chat list load) groups all of an instance's messages by
--   chat; the third index halves it (~0.85 s -> ~0.45 s at 100,000) but it
--   still reads them all.
--
-- Run on each gateway host (CONCURRENTLY: the gateway keeps working; it
-- cannot run inside a transaction, so one statement at a time, not -1):
--
--   docker exec -i <evolution-postgres-container> psql -U <user> -d <db> \
--     < doc/evolution-message-indexes.sql
--
-- Evolution's own migrations (Prisma) leave indexes they did not make alone,
-- so these survive gateway upgrades. IF NOT EXISTS makes a re-run harmless.
-- An interrupted CONCURRENTLY build leaves an INVALID index: drop it and run
-- again (\d "Message" shows it).

CREATE INDEX CONCURRENTLY IF NOT EXISTS "Message_remoteJid_expr"
  ON "Message" ("instanceId", ("key" #> ARRAY['remoteJid']::text[]));

CREATE INDEX CONCURRENTLY IF NOT EXISTS "Message_remoteJidAlt_expr"
  ON "Message" ("instanceId", ("key" #> ARRAY['remoteJidAlt']::text[]));

CREATE INDEX CONCURRENTLY IF NOT EXISTS "Message_chat_list_expr"
  ON "Message" ("instanceId", ("key" ->> 'remoteJid'), "messageTimestamp" DESC);

-- getMessage, behind every getBase64FromMediaMessage (each photo, voice note
-- or document the dock opens) and edits/receipts: WHERE "instanceId" = $1
-- AND "key"->>'id' = $2. 1.2 s a lookup at 670,000 messages without it
-- (production, 2026-12-15). Upstream issue: evolution-api #2753.
CREATE INDEX CONCURRENTLY IF NOT EXISTS "Message_key_id_expr"
  ON "Message" ("instanceId", ("key" ->> 'id'));

ANALYZE "Message";

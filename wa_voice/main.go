// Command wa_voice carries WhatsApp voice calls for the CRM's QR-linked
// (Evolution) numbers, which Evolution itself cannot: it has no voice.
//
// Each CRM number (whatsapp_numbers.id, a "line") gets a second linked device
// of its own here, through meowcaller (github.com/purpshell/meowcaller, MIT),
// next to Evolution's. The CRM shows its QR on Settings → WhatsApp.
//
//	Rails  → wa_voice   /lines/{id}…          link, status, unlink, end a call,
//	                                          fetch or delete a recording
//	                    (Authorization: Bearer WA_VOICE_SECRET)
//	wa_voice → Rails    WA_VOICE_WEBHOOK      incoming / outgoing / ringing /
//	                                          answered / ended / linked /
//	                                          logged_out / recorded
//	                                          (X-Wa-Voice-Signature)
//	browser ↔ wa_voice  /ws?t=<ticket>        one call: JSON control, and the
//	                                          audio both ways as 16 kHz mono
//	                                          16-bit PCM; the ticket is signed
//	                                          by Rails for one user and one call
//
// Environment:
//
//	WA_VOICE_SECRET   shared with Rails (required)
//	WA_VOICE_ADDR     listen address (default 127.0.0.1:3077)
//	WA_VOICE_DATA     where each line's session is kept (default ./data)
//	WA_VOICE_WEBHOOK  the CRM's /wa-voice-events URL
//	WA_VOICE_ORIGINS  extra browser origins for /ws, e.g. localhost:3000
//	                  (same-host pages are always allowed)
//	WA_VOICE_KEEP_DAYS  delete call recordings older than this many days
//	                  (default 0: keep them). Recordings are made only for
//	                  companies with "Record calls" on, in DATA/recordings.
//	WA_VOICE_DEBUG    any value: debug logging
package main

import (
	"context"
	"errors"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/rs/zerolog"
)

type config struct {
	addr     string
	secret   string
	dataDir  string
	webhook  string
	origins  []string
	keepDays int // recordings older than this are deleted (0 = kept)
}

func loadConfig() (config, error) {
	cfg := config{
		addr:    envOr("WA_VOICE_ADDR", "127.0.0.1:3077"),
		secret:  os.Getenv("WA_VOICE_SECRET"),
		dataDir: envOr("WA_VOICE_DATA", "data"),
		webhook: os.Getenv("WA_VOICE_WEBHOOK"),
	}
	if v := os.Getenv("WA_VOICE_KEEP_DAYS"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 0 {
			return cfg, errors.New("WA_VOICE_KEEP_DAYS must be a number of days (0 keeps recordings)")
		}
		cfg.keepDays = n
	}
	for _, o := range strings.Split(os.Getenv("WA_VOICE_ORIGINS"), ",") {
		if o = strings.TrimSpace(o); o != "" {
			cfg.origins = append(cfg.origins, o)
		}
	}
	if len(cfg.secret) < 32 {
		return cfg, errors.New("WA_VOICE_SECRET must be set (32 characters or more)")
	}
	return cfg, nil
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func main() {
	log := zerolog.New(zerolog.ConsoleWriter{Out: os.Stdout, TimeFormat: time.DateTime, NoColor: true}).
		With().Timestamp().Logger()
	zerolog.SetGlobalLevel(zerolog.InfoLevel)
	if os.Getenv("WA_VOICE_DEBUG") != "" {
		zerolog.SetGlobalLevel(zerolog.DebugLevel)
	}

	cfg, err := loadConfig()
	if err != nil {
		log.Fatal().Err(err).Msg("config")
	}
	if err := os.MkdirAll(cfg.dataDir, 0o700); err != nil {
		log.Fatal().Err(err).Msg("data directory")
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	ctx = log.WithContext(ctx)

	srv := newServer(ctx, cfg, log)
	srv.resumeLines()
	go func() {
		for {
			srv.pruneRecordings(cfg.keepDays)
			select {
			case <-ctx.Done():
				return
			case <-time.After(6 * time.Hour):
			}
		}
	}()

	httpSrv := &http.Server{Addr: cfg.addr, Handler: srv.routes(), ReadHeaderTimeout: 10 * time.Second}
	go func() {
		log.Info().Str("addr", cfg.addr).Msg("wa_voice listening")
		if err := httpSrv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatal().Err(err).Msg("listen")
		}
	}()

	<-ctx.Done()
	log.Info().Msg("shutting down: ending calls, disconnecting lines")
	shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = httpSrv.Shutdown(shutdown)
	srv.closeAll()
}

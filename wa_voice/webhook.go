package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"time"

	"github.com/rs/zerolog"
)

// event is one notice to the CRM (WA_VOICE_WEBHOOK). Rails keeps the call
// record (WhatsappCall) and rings the team from these.
type event struct {
	Event    string `json:"event"`
	Line     int64  `json:"line"`
	CallID   string `json:"call_id,omitempty"`
	Phone    string `json:"phone,omitempty"`
	Peer     string `json:"peer,omitempty"`
	User     int64  `json:"user,omitempty"`
	Name     string `json:"name,omitempty"`
	Reason   string `json:"reason,omitempty"`
	Duration int    `json:"duration,omitempty"`
	Format   string `json:"format,omitempty"` // "recorded": m4a or wav
	Size     int64  `json:"size,omitempty"`
	At       int64  `json:"at"`
}

// webhook delivers events one at a time, in order (an "ended" must not
// overtake its "incoming"), retrying a few times while Rails is down.
type webhook struct {
	url    string
	secret string
	log    zerolog.Logger
	queue  chan event
	client *http.Client
}

func newWebhook(ctx context.Context, url, secret string, log zerolog.Logger) *webhook {
	w := &webhook{url: url, secret: secret, log: log, queue: make(chan event, 256),
		client: &http.Client{Timeout: 15 * time.Second}}
	go w.run(ctx)
	return w
}

func (w *webhook) send(e event) {
	e.At = time.Now().Unix()
	if w.url == "" {
		w.log.Debug().Str("event", e.Event).Msg("no WA_VOICE_WEBHOOK; event not sent")
		return
	}
	select {
	case w.queue <- e:
	default:
		w.log.Error().Str("event", e.Event).Str("call_id", e.CallID).Msg("webhook queue full; event dropped")
	}
}

func (w *webhook) run(ctx context.Context) {
	for {
		select {
		case <-ctx.Done():
			return
		case e := <-w.queue:
			body, _ := json.Marshal(e)
			for attempt := 1; ; attempt++ {
				err := w.post(ctx, body)
				if err == nil {
					break
				}
				if attempt >= 5 || ctx.Err() != nil {
					w.log.Error().Err(err).Str("event", e.Event).Str("call_id", e.CallID).Msg("webhook failed; event dropped")
					break
				}
				time.Sleep(time.Duration(attempt) * time.Second)
			}
		}
	}
}

func (w *webhook) post(ctx context.Context, body []byte) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, w.url, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Wa-Voice-Signature", bodySignature(w.secret, body))
	resp, err := w.client.Do(req)
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode >= 300 {
		return fmt.Errorf("webhook answered %d", resp.StatusCode)
	}
	return nil
}

package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
	meowcaller "github.com/purpshell/meowcaller"
	"github.com/rs/zerolog"
)

func (s *server) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) { writeJSON(w, 200, map[string]any{"ok": true}) })
	mux.HandleFunc("GET /lines/{id}", s.private(s.handleStatus))
	mux.HandleFunc("POST /lines/{id}/link", s.private(s.handleLink))
	mux.HandleFunc("DELETE /lines/{id}", s.private(s.handleUnlink))
	mux.HandleFunc("POST /lines/{id}/calls/{call}/end", s.private(s.handleEnd))
	mux.HandleFunc("GET /lines/{id}/recordings/{call}", s.private(s.handleRecording))
	mux.HandleFunc("DELETE /lines/{id}/recordings/{call}", s.private(s.handleDeleteRecording))
	// Behind nginx at /wa-voice/ws; directly at /ws in development.
	mux.HandleFunc("GET /ws", s.handleWS)
	mux.HandleFunc("GET /wa-voice/ws", s.handleWS)
	return mux
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

// private: Rails only (Authorization: Bearer WA_VOICE_SECRET).
func (s *server) private(next func(http.ResponseWriter, *http.Request, *line)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		token := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		if subtle.ConstantTimeCompare([]byte(token), []byte(s.cfg.secret)) != 1 {
			writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
			return
		}
		id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
		if err != nil || id <= 0 {
			writeJSON(w, http.StatusNotFound, map[string]any{"error": "no such line"})
			return
		}
		next(w, r, s.line(id))
	}
}

func (s *server) handleStatus(w http.ResponseWriter, _ *http.Request, l *line) {
	writeJSON(w, 200, l.status())
}

// handleLink starts linking (a QR within a few seconds; poll GET for it), or
// reconnects a linked line that dropped.
func (s *server) handleLink(w http.ResponseWriter, _ *http.Request, l *line) {
	if st := l.status(); st.State == stateError {
		l.drop("")
	}
	if err := l.start(true); err != nil {
		l.log.Error().Err(err).Msg("link")
	}
	// The QR arrives a moment after the connection opens.
	for range 20 {
		if st := l.status(); st.State != stateConnecting {
			break
		}
		time.Sleep(150 * time.Millisecond)
	}
	writeJSON(w, 200, l.status())
}

func (s *server) handleUnlink(w http.ResponseWriter, _ *http.Request, l *line) {
	l.unlink()
	writeJSON(w, 200, l.status())
}

func (s *server) handleEnd(w http.ResponseWriter, r *http.Request, l *line) {
	how := r.URL.Query().Get("how")
	if err := l.endCall(r.PathValue("call"), how); err != nil {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": err.Error()})
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}

// handleRecording serves a call's recording to Rails, which plays it to the
// team (WhatsappChatsController#call_recording). Ranges work, so seeking does.
func (s *server) handleRecording(w http.ResponseWriter, r *http.Request, l *line) {
	path := s.recordingPath(l.id, r.PathValue("call"))
	if path == "" {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "no recording"})
		return
	}
	if strings.HasSuffix(path, ".m4a") {
		w.Header().Set("Content-Type", "audio/mp4")
	} else {
		w.Header().Set("Content-Type", "audio/wav")
	}
	http.ServeFile(w, r, path)
}

func (s *server) handleDeleteRecording(w http.ResponseWriter, r *http.Request, l *line) {
	if path := s.recordingPath(l.id, r.PathValue("call")); path != "" {
		_ = os.Remove(path)
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}

// ── the browser's audio socket ─────────────────────────────────────────────

type outMsg struct {
	typ  websocket.MessageType
	data []byte
}

// bridge is one browser carrying one call's audio.
type bridge struct {
	conn  *websocket.Conn
	log   zerolog.Logger
	out   chan outMsg
	src   *liveSource
	done  chan struct{}
	once  sync.Once
	mu    sync.Mutex
	call  *callState
	muted bool
	rec   bool // record this call
}

func (b *bridge) attach(c *callState) {
	b.mu.Lock()
	b.call = c
	b.mu.Unlock()
	var rec *recorder
	if b.rec {
		rec = c.record()
	}
	if rec == nil {
		c.call.Play(b.src)
		c.call.Receive(meowcaller.SinkFunc(func(frame []float32) { b.audio(pcm16(frame)) }))
		return
	}
	c.call.Play(recordedSource{src: b.src, rec: rec})
	c.call.Receive(meowcaller.SinkFunc(func(frame []float32) {
		rec.addPeer(frame)
		b.audio(pcm16(frame))
	}))
}

// control queues a JSON message; it waits briefly rather than drop it.
func (b *bridge) control(m map[string]any) {
	select {
	case b.out <- outMsg{websocket.MessageText, controlJSON(m)}:
	case <-b.done:
	case <-time.After(2 * time.Second):
	}
}

// audio queues the caller's sound; a slow browser loses frames, not time.
func (b *bridge) audio(pcm []byte) {
	select {
	case b.out <- outMsg{websocket.MessageBinary, pcm}:
	default:
	}
}

func (b *bridge) finish() { b.once.Do(func() { close(b.done) }) }

func (b *bridge) writeLoop(ctx context.Context) {
	write := func(m outMsg) error {
		wctx, cancel := context.WithTimeout(ctx, 5*time.Second)
		defer cancel()
		return b.conn.Write(wctx, m.typ, m.data)
	}
	for {
		select {
		case m := <-b.out:
			if err := write(m); err != nil {
				b.finish()
				return
			}
		case <-b.done:
			// Say how it ended before closing.
		drain:
			for {
				select {
				case m := <-b.out:
					if m.typ == websocket.MessageText {
						_ = write(m)
					}
				default:
					break drain
				}
			}
			_ = b.conn.Close(websocket.StatusNormalClosure, "call over")
			return
		case <-ctx.Done():
			return
		}
	}
}

func (s *server) handleWS(w http.ResponseWriter, r *http.Request) {
	t, err := s.readTicket(r.URL.Query().Get("t"))
	if err != nil {
		http.Error(w, err.Error(), http.StatusForbidden)
		return
	}
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{OriginPatterns: s.cfg.origins})
	if err != nil {
		return // Accept already answered
	}
	conn.SetReadLimit(64 << 10)
	ctx := r.Context()
	l := s.line(t.Line)
	b := &bridge{conn: conn, log: l.log, out: make(chan outMsg, 64), src: &liveSource{}, done: make(chan struct{}), rec: t.Rec}
	go b.writeLoop(ctx)

	var c *callState
	switch t.Op {
	case "dial":
		if c, err = l.dial(s.ctx, t.To, t.User, t.Name, b); err == nil {
			b.control(map[string]any{"event": "calling", "call_id": c.id})
		}
	case "answer":
		if c, err = l.answer(t.Call, t.User, b); err == nil {
			b.control(map[string]any{"event": "connecting", "call_id": c.id})
		}
	default:
		err = errBadOp
	}
	if err != nil {
		l.log.Warn().Err(err).Str("op", t.Op).Msg("call not started")
		b.control(map[string]any{"event": "error", "message": err.Error()})
		b.finish()
		time.Sleep(200 * time.Millisecond)
		_ = conn.CloseNow()
		return
	}

	for {
		typ, data, err := conn.Read(ctx)
		if err != nil {
			break
		}
		if typ == websocket.MessageBinary {
			b.mu.Lock()
			muted := b.muted
			b.mu.Unlock()
			if !muted {
				b.src.push(data)
			}
			continue
		}
		var msg struct {
			Op    string `json:"op"`
			Muted bool   `json:"muted"`
		}
		if json.Unmarshal(data, &msg) != nil {
			continue
		}
		switch msg.Op {
		case "hangup":
			_ = c.call.Hangup()
		case "mute":
			b.mu.Lock()
			b.muted = msg.Muted
			b.mu.Unlock()
			_ = c.call.SetMuted(msg.Muted)
		}
	}
	// The browser went away (closed the tab, lost the network): end the call
	// rather than leave the customer on a silent line.
	c.mu.Lock()
	ended := c.ended
	c.mu.Unlock()
	if !ended {
		l.log.Info().Str("call_id", c.id).Msg("browser gone; hanging up")
		_ = c.call.Hangup()
	}
	b.finish()
}

type wsError string

func (e wsError) Error() string { return string(e) }

const errBadOp = wsError("unknown call action")

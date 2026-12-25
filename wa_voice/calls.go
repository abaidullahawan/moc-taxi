package main

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"math"
	"sync"
	"time"

	meowcaller "github.com/purpshell/meowcaller"
)

// callState is one call on a line, from the offer (or the dial) to its end.
type callState struct {
	line     *line
	call     *meowcaller.Call
	id       string
	incoming bool
	phone    string
	user     int64

	mu         sync.Mutex
	bridge     *bridge // the browser carrying the audio, once there is one
	answeredAt time.Time
	ended      bool
	rec        *recorder // when the call is being recorded
}

func (c *callState) setBridge(b *bridge, user int64) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.bridge != nil || c.ended {
		return false
	}
	c.bridge = b
	c.user = user
	return true
}

func (c *callState) currentBridge() *bridge {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.bridge
}

// watch wires the call's lifecycle to the CRM (webhook) and to its browser.
// meowcaller keeps one callback of each kind, so these are the only ones.
func (c *callState) watch() {
	l := c.line
	c.call.OnStateChange(func(p meowcaller.CallPhase) {
		if p == meowcaller.CallPhaseRinging && !c.incoming {
			l.srv.hook.send(event{Event: "ringing", Line: l.id, CallID: c.id})
			if b := c.currentBridge(); b != nil {
				b.control(map[string]any{"event": "ringing", "call_id": c.id})
			}
		}
	})
	c.call.OnReady(func() {
		c.mu.Lock()
		first := c.answeredAt.IsZero()
		if first {
			c.answeredAt = time.Now()
		}
		b, user, rec := c.bridge, c.user, c.rec
		c.mu.Unlock()
		if !first {
			return
		}
		if rec != nil {
			rec.start()
		}
		l.log.Info().Str("call_id", c.id).Msg("media flowing")
		l.srv.hook.send(event{Event: "answered", Line: l.id, CallID: c.id, User: user})
		if b != nil {
			b.control(map[string]any{"event": "answered", "call_id": c.id})
		}
	})
	c.call.OnEnd(func(reason string) {
		c.mu.Lock()
		if c.ended {
			c.mu.Unlock()
			return
		}
		c.ended = true
		b, rec := c.bridge, c.rec
		duration := 0
		if !c.answeredAt.IsZero() {
			duration = int(math.Round(time.Since(c.answeredAt).Seconds()))
		}
		c.mu.Unlock()

		l.mu.Lock()
		delete(l.calls, c.id)
		l.mu.Unlock()
		l.log.Info().Str("call_id", c.id).Str("reason", reason).Int("duration", duration).Msg("call ended")
		l.srv.hook.send(event{Event: "ended", Line: l.id, CallID: c.id, Reason: reason, Duration: duration})
		if b != nil {
			b.control(map[string]any{"event": "ended", "call_id": c.id, "reason": reason, "duration": duration})
			b.finish()
		}
		if rec != nil {
			go l.saveRecording(c.id, rec)
		}
	})
}

// record starts recording the call when its browser asked for it (the
// ticket's rec). Both voices go through the recorder: the customer's as they
// arrive, the agent's as they are sent.
func (c *callState) record() *recorder {
	l := c.line
	rec, err := newRecorder(l.srv.recordingDir(l.id), c.id)
	if err != nil {
		l.log.Error().Err(err).Str("call_id", c.id).Msg("cannot record")
		return nil
	}
	c.mu.Lock()
	if c.rec != nil || c.ended {
		c.mu.Unlock()
		rec.finish()
		return c.rec
	}
	c.rec = rec
	answered := !c.answeredAt.IsZero()
	c.mu.Unlock()
	if answered {
		rec.start()
	}
	return rec
}

// onIncoming: a customer is calling. The CRM rings the team; a browser that
// answers opens /ws with an "answer" ticket.
// A video call rings too and is taken as voice (no camera is sent).
func (l *line) onIncoming(call *meowcaller.Call) {
	c := &callState{line: l, call: call, id: call.ID(), incoming: true, phone: l.peerPhone(call.Peer())}
	l.mu.Lock()
	l.calls[c.id] = c
	l.mu.Unlock()
	c.watch()
	l.log.Info().Str("call_id", c.id).Str("peer", call.Peer().String()).Str("phone", c.phone).Msg("incoming call")
	l.srv.hook.send(event{Event: "incoming", Line: l.id, CallID: c.id, Phone: c.phone, Peer: call.Peer().String()})
}

func (l *line) findCall(id string) *callState {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.calls[id]
}

// endCall: Decline (reject) or End call (hangup) from the CRM.
func (l *line) endCall(id, how string) error {
	c := l.findCall(id)
	if c == nil {
		return errors.New("no such call")
	}
	c.mu.Lock()
	answered := !c.answeredAt.IsZero() || c.bridge != nil
	c.mu.Unlock()
	if how == "reject" && c.incoming && !answered {
		return c.call.Reject()
	}
	return c.call.Hangup()
}

func (l *line) endAllCalls() {
	l.mu.Lock()
	calls := make([]*callState, 0, len(l.calls))
	for _, c := range l.calls {
		calls = append(calls, c)
	}
	l.mu.Unlock()
	for _, c := range calls {
		_ = c.call.Hangup()
	}
}

// dial places a call for user from the browser b.
func (l *line) dial(ctx context.Context, to string, user int64, name string, b *bridge) (*callState, error) {
	mc, _, ok := l.ready()
	if !ok {
		return nil, errors.New("this number's calling link is not connected; link it again on Settings → WhatsApp")
	}
	call, err := mc.Call(ctx, "+"+to)
	if err != nil {
		return nil, err
	}
	c := &callState{line: l, call: call, id: call.ID(), phone: to, user: user, bridge: b}
	l.mu.Lock()
	l.calls[c.id] = c
	l.mu.Unlock()
	c.watch()
	l.srv.hook.send(event{Event: "outgoing", Line: l.id, CallID: c.id, Phone: to, User: user, Name: name})
	b.attach(c)
	return c, nil
}

// answer takes an incoming call into the browser b.
func (l *line) answer(id string, user int64, b *bridge) (*callState, error) {
	c := l.findCall(id)
	if c == nil {
		return nil, errors.New("this call has ended")
	}
	if !c.setBridge(b, user) {
		return nil, errors.New("someone else took this call")
	}
	if err := c.call.Answer(); err != nil {
		return nil, err
	}
	b.attach(c)
	return c, nil
}

// ── audio ──────────────────────────────────────────────────────────────────

// liveSource is the browser's microphone as a meowcaller AudioSource. The
// engine pulls a frame every 60 ms; with nothing buffered it sends silence
// (an empty frame), so this must never block.
type liveSource struct {
	mu  sync.Mutex
	buf []float32
}

// Most audio kept waiting: beyond this the oldest is dropped, so a stall in
// the browser's sending does not turn into a lasting delay.
const maxBacklog = meowcaller.SampleRate * 400 / 1000

func (s *liveSource) push(pcm []byte) {
	n := len(pcm) / 2
	s.mu.Lock()
	defer s.mu.Unlock()
	for i := range n {
		s.buf = append(s.buf, float32(int16(binary.LittleEndian.Uint16(pcm[2*i:])))/32768)
	}
	if over := len(s.buf) - maxBacklog; over > 0 {
		s.buf = append(s.buf[:0], s.buf[over:]...)
	}
}

func (s *liveSource) ReadFrame() ([]float32, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.buf) < meowcaller.FrameSamples {
		return []float32{}, nil
	}
	frame := make([]float32, meowcaller.FrameSamples)
	copy(frame, s.buf)
	s.buf = append(s.buf[:0], s.buf[meowcaller.FrameSamples:]...)
	return frame, nil
}

func (s *liveSource) Close() error { return nil }

// recordedSource passes the microphone on and keeps a copy for the recorder.
type recordedSource struct {
	src meowcaller.AudioSource
	rec *recorder
}

func (s recordedSource) ReadFrame() ([]float32, error) {
	frame, err := s.src.ReadFrame()
	if len(frame) > 0 {
		s.rec.addMine(frame)
	}
	return frame, err
}

func (s recordedSource) Close() error { return s.src.Close() }

// pcm16 turns a decoded frame into 16-bit little-endian PCM for the browser.
func pcm16(frame []float32) []byte {
	out := make([]byte, 2*len(frame))
	for i, v := range frame {
		v = max(-1, min(1, v))
		binary.LittleEndian.PutUint16(out[2*i:], uint16(int16(v*32767)))
	}
	return out
}

// controlJSON is a control message to the browser.
func controlJSON(m map[string]any) []byte {
	b, _ := json.Marshal(m)
	return b
}

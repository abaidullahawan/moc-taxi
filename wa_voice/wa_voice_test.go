package main

import (
	"context"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	meowcaller "github.com/purpshell/meowcaller"
)

func testServer() *server {
	return &server{cfg: config{secret: "test-secret-0123456789abcdef0123456789"}, nonces: &usedNonces{seen: map[string]time.Time{}}}
}

// makeTicket signs like WaVoice.ticket (Rails).
func makeTicket(secret string, t ticket) string {
	body, _ := json.Marshal(t)
	payload := base64.RawURLEncoding.EncodeToString(body)
	return payload + "." + base64.RawURLEncoding.EncodeToString(sign(secret, []byte(payload)))
}

func TestTicketOnceAndInDate(t *testing.T) {
	s := testServer()
	good := ticket{Op: "dial", Line: 3, To: "923001234567", User: 7, Exp: time.Now().Add(time.Minute).Unix(), Nonce: "n1"}
	raw := makeTicket(s.cfg.secret, good)

	got, err := s.readTicket(raw)
	if err != nil || got.Line != 3 || got.To != "923001234567" || got.User != 7 {
		t.Fatalf("good ticket: %+v, %v", got, err)
	}
	if _, err := s.readTicket(raw); err == nil {
		t.Fatal("a ticket works once")
	}
	if _, err := s.readTicket(makeTicket("another-secret-0123456789abcdef012", ticket{Op: "dial", Exp: good.Exp, Nonce: "n2"})); err == nil {
		t.Fatal("wrong signature accepted")
	}
	if _, err := s.readTicket(makeTicket(s.cfg.secret, ticket{Op: "dial", Exp: time.Now().Add(-time.Second).Unix(), Nonce: "n3"})); err == nil {
		t.Fatal("expired ticket accepted")
	}
}

// The same signature Rails checks (OpenSSL::HMAC.hexdigest('SHA256', 'k' * 32, body)).
func TestWebhookSignatureMatchesRails(t *testing.T) {
	got := bodySignature("kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk", []byte(`{"event":"linked","line":3}`))
	if want := "8407e305851d932686f84fbdb155abe7513b7b5e41a3cd773759fab3349edf42"; got != want {
		t.Fatalf("signature %s, Rails makes %s", got, want)
	}
}

func pcmOf(n int, v int16) []byte {
	b := make([]byte, 2*n)
	for i := range n {
		binary.LittleEndian.PutUint16(b[2*i:], uint16(v))
	}
	return b
}

// The engine pulls a frame every 60 ms and must never wait on the browser.
func TestLiveSourceNeverBlocksAndCutsWholeFrames(t *testing.T) {
	src := &liveSource{}
	if f, err := src.ReadFrame(); err != nil || len(f) != 0 {
		t.Fatalf("empty source: %d samples, %v (want silence now)", len(f), err)
	}
	src.push(pcmOf(500, 16384))
	if f, _ := src.ReadFrame(); len(f) != 0 {
		t.Fatal("a part frame must wait for the rest")
	}
	src.push(pcmOf(500, 16384))
	f, _ := src.ReadFrame()
	if len(f) != meowcaller.FrameSamples || f[0] != 0.5 {
		t.Fatalf("frame: %d samples, first %v", len(f), f[0])
	}
	if len(src.buf) != 1000-meowcaller.FrameSamples {
		t.Fatalf("left %d", len(src.buf))
	}
}

func TestLiveSourceDropsOldAudioPastTheBacklog(t *testing.T) {
	src := &liveSource{}
	src.push(pcmOf(maxBacklog, 0))
	src.push(pcmOf(1000, 32767))
	if len(src.buf) != maxBacklog {
		t.Fatalf("kept %d samples, cap %d", len(src.buf), maxBacklog)
	}
	if last := src.buf[len(src.buf)-1]; last < 0.99 {
		t.Fatalf("the newest audio is kept, got %v", last)
	}
}

func TestPCM16RoundTrip(t *testing.T) {
	out := pcm16([]float32{0, 0.5, -1, 2})
	want := []int16{0, 16383, -32767, 32767}
	for i, w := range want {
		if got := int16(binary.LittleEndian.Uint16(out[2*i:])); got != w {
			t.Fatalf("sample %d: %d, want %d", i, got, w)
		}
	}
}

func TestRecorderMixesBothSidesIntoAWav(t *testing.T) {
	dir := t.TempDir()
	r, err := newRecorder(dir, "CALL1")
	if err != nil {
		t.Fatal(err)
	}
	// Before the call is answered nothing is kept.
	r.addPeer(make([]float32, meowcaller.FrameSamples))
	r.start()
	peer := make([]float32, meowcaller.FrameSamples)
	mine := make([]float32, meowcaller.FrameSamples)
	for i := range peer {
		peer[i], mine[i] = 0.25, 0.5
	}
	for range 5 {
		r.addPeer(peer)
		r.addMine(mine)
	}
	path, _ := r.finish()
	if path != filepath.Join(dir, "CALL1.wav") {
		t.Fatalf("path %q", path)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(data[0:4]) != "RIFF" || string(data[8:12]) != "WAVE" || string(data[36:40]) != "data" {
		t.Fatalf("not a WAV header: %q", data[:44])
	}
	n := int(binary.LittleEndian.Uint32(data[40:]))
	if n != len(data)-44 || n < 5*2*meowcaller.FrameSamples {
		t.Fatalf("data size %d for a file of %d", n, len(data))
	}
	// Both voices, added together: 0.75 of full scale.
	got := int16(binary.LittleEndian.Uint16(data[44:]))
	if want := int16(24575); got < want-2 || got > want+2 {
		t.Fatalf("mixed sample %d, want about %d", got, want)
	}
}

func TestRecorderOfAnUnansweredCallLeavesNoFile(t *testing.T) {
	dir := t.TempDir()
	r, err := newRecorder(dir, "CALL2")
	if err != nil {
		t.Fatal(err)
	}
	r.addPeer(make([]float32, meowcaller.FrameSamples))
	if path, _ := r.finish(); path != "" {
		t.Fatalf("kept %q", path)
	}
	if _, err := os.Stat(filepath.Join(dir, "CALL2.wav")); !os.IsNotExist(err) {
		t.Fatal("the empty WAV was left behind")
	}
}

func TestRecordingPathRefusesOtherFiles(t *testing.T) {
	s := &server{cfg: config{dataDir: t.TempDir()}}
	if err := os.MkdirAll(s.recordingDir(7), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(s.recordingDir(7), "ABC.m4a"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if got := s.recordingPath(7, "ABC"); !strings.HasSuffix(got, "ABC.m4a") {
		t.Fatalf("got %q", got)
	}
	for _, bad := range []string{"../line-8/ABC", "", "a/b", "ABC.m4a/.."} {
		if got := s.recordingPath(7, bad); got != "" {
			t.Fatalf("%q gave %q", bad, got)
		}
	}
	if got := s.recordingPath(8, "ABC"); got != "" {
		t.Fatalf("another line's call gave %q", got)
	}
}

func TestCompressMakesAnM4aWithFfmpeg(t *testing.T) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("no ffmpeg here")
	}
	r, err := newRecorder(t.TempDir(), "CALL3")
	if err != nil {
		t.Fatal(err)
	}
	r.start()
	for range 20 {
		r.addPeer(make([]float32, meowcaller.FrameSamples))
	}
	wav, _ := r.finish()
	out := compress(context.Background(), wav)
	if !strings.HasSuffix(out, ".m4a") {
		t.Fatalf("got %q", out)
	}
	if _, err := os.Stat(wav); !os.IsNotExist(err) {
		t.Fatal("the WAV was kept next to the m4a")
	}
}

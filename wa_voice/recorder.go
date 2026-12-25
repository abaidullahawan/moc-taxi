package main

import (
	"context"
	"encoding/binary"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	meowcaller "github.com/purpshell/meowcaller"
)

// Call recording, when the CRM has "Record calls" on (the ticket's rec).
//
// Both voices are mixed into one 16 kHz mono WAV while the call is on: the
// customer's sound as it arrives, the agent's as it is sent (muted = silent).
// A mixer ticks at the engine's frame rate and pads whichever side has
// nothing yet, so the two stay in step. When the call ends the WAV is turned
// into a small AAC .m4a with ffmpeg (about 0.25 MB a minute) if the server
// has it, and the CRM is told ("recorded"). It fetches the file from here
// (GET /lines/{id}/recordings/{call}) when someone plays it.

const (
	recFrame       = meowcaller.FrameSamples
	recTick        = time.Duration(recFrame) * time.Second / meowcaller.SampleRate // 60 ms
	recMaxSeconds  = 3 * 60 * 60                                                   // longer calls stop recording
	recMaxBacklog  = meowcaller.SampleRate                                         // 1 s of one side waiting
	wavHeaderBytes = 44
)

var safeCallID = regexp.MustCompile(`^[A-Za-z0-9._-]{1,128}$`)

func (s *server) recordingDir(line int64) string {
	return filepath.Join(s.cfg.dataDir, "recordings", fmt.Sprintf("line-%d", line))
}

// recordingPath is the call's saved recording (.m4a, else .wav), or "".
func (s *server) recordingPath(line int64, callID string) string {
	if !safeCallID.MatchString(callID) {
		return ""
	}
	for _, ext := range []string{".m4a", ".wav"} {
		p := filepath.Join(s.recordingDir(line), callID+ext)
		if st, err := os.Stat(p); err == nil && st.Mode().IsRegular() {
			return p
		}
	}
	return ""
}

type recorder struct {
	path string

	mu       sync.Mutex
	peer     []float32
	mine     []float32
	f        *os.File
	samples  int64
	started  bool
	stopping bool
	done     chan struct{}
	finished chan struct{}
}

func newRecorder(dir, callID string) (*recorder, error) {
	if !safeCallID.MatchString(callID) {
		return nil, fmt.Errorf("unusable call id for a file name")
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	path := filepath.Join(dir, callID+".wav")
	f, err := os.OpenFile(path, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return nil, err
	}
	if _, err := f.Write(make([]byte, wavHeaderBytes)); err != nil {
		f.Close()
		return nil, err
	}
	return &recorder{path: path, f: f, done: make(chan struct{}), finished: make(chan struct{})}, nil
}

func (r *recorder) add(side *[]float32, frame []float32) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if !r.started || r.stopping {
		return
	}
	*side = append(*side, frame...)
	if over := len(*side) - recMaxBacklog; over > 0 {
		*side = append((*side)[:0], (*side)[over:]...)
	}
}

func (r *recorder) addPeer(frame []float32) { r.add(&r.peer, frame) }
func (r *recorder) addMine(frame []float32) { r.add(&r.mine, frame) }

// start begins recording once both sides are on (OnReady).
func (r *recorder) start() {
	r.mu.Lock()
	if r.started {
		r.mu.Unlock()
		return
	}
	r.started = true
	r.mu.Unlock()
	go r.loop()
}

func (r *recorder) loop() {
	defer close(r.finished)
	ticker := time.NewTicker(recTick)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			r.mix(false)
		case <-r.done:
			// What is still waiting, then stop.
			for r.mix(true) {
			}
			return
		}
	}
}

// mix writes one frame of both sides together; with draining, only while
// there is something left (reports whether it wrote).
func (r *recorder) mix(draining bool) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	if draining && len(r.peer) == 0 && len(r.mine) == 0 {
		return false
	}
	if r.samples >= recMaxSeconds*meowcaller.SampleRate {
		r.peer, r.mine = r.peer[:0], r.mine[:0]
		return false
	}
	out := make([]byte, 2*recFrame)
	for i := range recFrame {
		var v float32
		if i < len(r.peer) {
			v += r.peer[i]
		}
		if i < len(r.mine) {
			v += r.mine[i]
		}
		v = max(-1, min(1, v))
		binary.LittleEndian.PutUint16(out[2*i:], uint16(int16(v*32767)))
	}
	r.peer = r.peer[min(len(r.peer), recFrame):]
	r.mine = r.mine[min(len(r.mine), recFrame):]
	if _, err := r.f.Write(out); err != nil {
		return false
	}
	r.samples += recFrame
	return true
}

// finish stops recording and completes the WAV. Returns its path and length
// in seconds, or "" when nothing was recorded (the call was never answered).
func (r *recorder) finish() (string, int) {
	r.mu.Lock()
	started := r.started
	r.stopping = true
	r.mu.Unlock()
	if started {
		close(r.done)
		<-r.finished
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.samples == 0 {
		r.f.Close()
		os.Remove(r.path)
		return "", 0
	}
	dataBytes := uint32(r.samples * 2)
	h := make([]byte, wavHeaderBytes)
	copy(h[0:], "RIFF")
	binary.LittleEndian.PutUint32(h[4:], 36+dataBytes)
	copy(h[8:], "WAVEfmt ")
	binary.LittleEndian.PutUint32(h[16:], 16)
	binary.LittleEndian.PutUint16(h[20:], 1) // PCM
	binary.LittleEndian.PutUint16(h[22:], 1) // mono
	binary.LittleEndian.PutUint32(h[24:], meowcaller.SampleRate)
	binary.LittleEndian.PutUint32(h[28:], meowcaller.SampleRate*2)
	binary.LittleEndian.PutUint16(h[32:], 2)
	binary.LittleEndian.PutUint16(h[34:], 16)
	copy(h[36:], "data")
	binary.LittleEndian.PutUint32(h[40:], dataBytes)
	_, err := r.f.WriteAt(h, 0)
	r.f.Close()
	if err != nil {
		return "", 0
	}
	return r.path, int(r.samples / meowcaller.SampleRate)
}

// compress turns the WAV into an AAC .m4a when ffmpeg is installed, and
// returns the file to keep.
func compress(ctx context.Context, wav string) string {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		return wav
	}
	m4a := strings.TrimSuffix(wav, ".wav") + ".m4a"
	ctx, cancel := context.WithTimeout(ctx, 10*time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ctx, ffmpeg, "-nostdin", "-loglevel", "error", "-y", "-i", wav,
		"-ac", "1", "-c:a", "aac", "-b:a", "32k", "-movflags", "+faststart", m4a)
	if err := cmd.Run(); err != nil {
		os.Remove(m4a)
		return wav
	}
	os.Remove(wav)
	return m4a
}

// saveRecording completes a finished call's recording and tells the CRM.
func (l *line) saveRecording(callID string, r *recorder) {
	path, seconds := r.finish()
	if path == "" {
		return
	}
	path = compress(l.srv.ctx, path)
	size := int64(0)
	if st, err := os.Stat(path); err == nil {
		size = st.Size()
	}
	format := strings.TrimPrefix(filepath.Ext(path), ".")
	l.log.Info().Str("call_id", callID).Str("format", format).Int64("bytes", size).Int("seconds", seconds).Msg("call recorded")
	l.srv.hook.send(event{Event: "recorded", Line: l.id, CallID: callID, Format: format, Size: size, Duration: seconds})
}

// pruneRecordings deletes recordings older than days (WA_VOICE_KEEP_DAYS).
func (s *server) pruneRecordings(days int) {
	if days <= 0 {
		return
	}
	cutoff := time.Now().AddDate(0, 0, -days)
	root := filepath.Join(s.cfg.dataDir, "recordings")
	_ = filepath.WalkDir(root, func(path string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		if info, err := d.Info(); err == nil && info.ModTime().Before(cutoff) {
			os.Remove(path)
		}
		return nil
	})
}

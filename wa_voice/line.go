package main

import (
	"context"
	"encoding/base64"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"sync"
	"time"

	whatsmeow "github.com/polymorfa/hypermeow"
	"github.com/polymorfa/hypermeow/proto/waCompanionReg"
	"github.com/polymorfa/hypermeow/store"
	"github.com/polymorfa/hypermeow/store/sqlstore"
	"github.com/polymorfa/hypermeow/types"
	"github.com/polymorfa/hypermeow/types/events"
	waLog "github.com/polymorfa/hypermeow/util/log"
	meowcaller "github.com/purpshell/meowcaller"
	"github.com/rs/zerolog"
	"github.com/skip2/go-qrcode"
	"google.golang.org/protobuf/proto"

	_ "modernc.org/sqlite"
)

// Line states, as GET /lines/{id} reports them.
const (
	stateUnlinked   = "unlinked"   // no session: link to show a QR
	stateQR         = "qr"         // waiting for the QR to be scanned
	stateConnecting = "connecting" // linked, (re)connecting
	stateConnected  = "connected"  // ready for calls
	stateError      = "error"      // see lastErr
)

type server struct {
	ctx     context.Context
	cfg     config
	log     zerolog.Logger
	hook    *webhook
	nonces  *usedNonces
	mu      sync.Mutex
	lines   map[int64]*line
	version sync.Once
}

func newServer(ctx context.Context, cfg config, log zerolog.Logger) *server {
	// Linked-devices list on the phone: "Google Chrome (Mac OS)", like the
	// meowcaller examples (read at pairing time).
	store.DeviceProps.Os = proto.String("Mac OS")
	store.DeviceProps.PlatformType = waCompanionReg.DeviceProps_CHROME.Enum()
	return &server{ctx: ctx, cfg: cfg, log: log, lines: map[int64]*line{},
		hook: newWebhook(ctx, cfg.webhook, cfg.secret, log), nonces: &usedNonces{seen: map[string]time.Time{}}}
}

// useCurrentWAVersion: WhatsApp refuses a stale client version ("Client
// outdated (405)"), so take the one web.whatsapp.com serves now.
func (s *server) useCurrentWAVersion() {
	s.version.Do(func() {
		ctx, cancel := context.WithTimeout(s.ctx, 15*time.Second)
		defer cancel()
		if latest, err := whatsmeow.GetLatestVersion(ctx, nil); err == nil {
			store.SetWAVersion(*latest)
			s.log.Info().Str("version", latest.String()).Msg("using the current WhatsApp Web version")
		} else {
			s.log.Warn().Err(err).Msg("could not fetch the current WhatsApp Web version")
		}
	})
}

var lineFile = regexp.MustCompile(`^line-(\d+)\.db$`)

func (s *server) dbPath(id int64) string {
	return filepath.Join(s.cfg.dataDir, fmt.Sprintf("line-%d.db", id))
}

// resumeLines reconnects every line linked before a restart.
func (s *server) resumeLines() {
	entries, err := os.ReadDir(s.cfg.dataDir)
	if err != nil {
		s.log.Error().Err(err).Msg("read data directory")
		return
	}
	for _, e := range entries {
		m := lineFile.FindStringSubmatch(e.Name())
		if m == nil {
			continue
		}
		id, _ := strconv.ParseInt(m[1], 10, 64)
		l := s.line(id)
		go func() {
			if err := l.start(false); err != nil {
				l.log.Error().Err(err).Msg("resume")
			}
		}()
	}
}

// line returns the line for id, made on first use (unlinked).
func (s *server) line(id int64) *line {
	s.mu.Lock()
	defer s.mu.Unlock()
	l := s.lines[id]
	if l == nil {
		l = &line{id: id, srv: s, state: stateUnlinked, calls: map[string]*callState{},
			log: s.log.With().Int64("line", id).Logger()}
		s.lines[id] = l
	}
	return l
}

func (s *server) closeAll() {
	s.mu.Lock()
	lines := make([]*line, 0, len(s.lines))
	for _, l := range s.lines {
		lines = append(lines, l)
	}
	s.mu.Unlock()
	for _, l := range lines {
		l.endAllCalls()
		l.disconnect()
	}
}

// line is one CRM number's own linked device, for calls only.
type line struct {
	id  int64
	srv *server
	log zerolog.Logger

	mu        sync.Mutex
	wa        *whatsmeow.Client
	mc        *meowcaller.Client
	container *sqlstore.Container
	state     string
	qr        string
	qrUntil   time.Time
	phone     string
	lastErr   string
	calls     map[string]*callState
}

type lineStatus struct {
	State     string `json:"state"`
	Phone     string `json:"phone,omitempty"`
	QR        string `json:"qr,omitempty"` // data:image/png;base64,…
	QRExpires int    `json:"qr_expires_in,omitempty"`
	Error     string `json:"error,omitempty"`
	Calls     int    `json:"calls"`
}

func (l *line) status() lineStatus {
	l.mu.Lock()
	defer l.mu.Unlock()
	st := lineStatus{State: l.state, Phone: l.phone, Error: l.lastErr, Calls: len(l.calls)}
	if l.state == stateQR && l.qr != "" {
		if png, err := qrcode.Encode(l.qr, qrcode.Medium, 280); err == nil {
			st.QR = "data:image/png;base64," + base64.StdEncoding.EncodeToString(png)
			st.QRExpires = max(0, int(time.Until(l.qrUntil).Seconds()))
		}
	}
	return st
}

func (l *line) setState(state, errText string) {
	l.mu.Lock()
	l.state = state
	l.lastErr = errText
	if state != stateQR {
		l.qr = ""
	}
	l.mu.Unlock()
}

// start opens the line's session and connects. With link, a line with no
// session starts pairing (QR); without, it stays unlinked.
func (l *line) start(link bool) error {
	l.mu.Lock()
	if l.wa != nil {
		l.mu.Unlock()
		return nil // already running (or showing a QR)
	}
	l.state = stateConnecting
	l.lastErr = ""
	l.mu.Unlock()

	l.srv.useCurrentWAVersion()
	ctx := l.srv.ctx
	waLogger := l.log.Level(zerolog.WarnLevel)
	container, err := sqlstore.New(ctx, "sqlite",
		"file:"+l.srv.dbPath(l.id)+"?_pragma=foreign_keys(1)&_pragma=busy_timeout(5000)",
		waLog.Zerolog(waLogger).Sub("db"))
	if err != nil {
		l.setState(stateError, "could not open the session store")
		return fmt.Errorf("open store: %w", err)
	}
	device, err := container.GetFirstDevice(ctx)
	if err != nil {
		container.Close()
		l.setState(stateError, "could not read the session store")
		return fmt.Errorf("load device: %w", err)
	}
	if device.ID == nil && !link {
		container.Close()
		_ = os.Remove(l.srv.dbPath(l.id))
		l.setState(stateUnlinked, "")
		return nil
	}

	wa := whatsmeow.NewClient(device, waLog.Zerolog(waLogger).Sub("wa"))
	// meowcaller installs its call handlers before the first connect.
	mc := meowcaller.NewClient(wa, meowcaller.WithLogger(l.log.Level(zerolog.InfoLevel)))
	if err := mc.HookError(); err != nil {
		container.Close()
		l.setState(stateError, "the calling library could not start")
		return fmt.Errorf("meowcaller hooks: %w", err)
	}
	mc.OnIncomingCall(l.onIncoming)
	wa.AddEventHandler(l.onEvent)

	l.mu.Lock()
	l.wa, l.mc, l.container = wa, mc, container
	l.mu.Unlock()

	if wa.Store.ID == nil {
		qr, err := wa.GetQRChannel(ctx)
		if err != nil {
			l.drop("could not start linking")
			return fmt.Errorf("qr channel: %w", err)
		}
		if err := wa.Connect(); err != nil {
			l.drop("could not reach WhatsApp")
			return fmt.Errorf("connect: %w", err)
		}
		go l.watchQR(qr)
		return nil
	}
	if err := wa.Connect(); err != nil {
		// whatsmeow retries on its own once connected; a first failure is
		// reported and the line stays for a retry from Settings.
		l.drop("could not reach WhatsApp")
		return fmt.Errorf("connect: %w", err)
	}
	return nil
}

func (l *line) watchQR(qr <-chan whatsmeow.QRChannelItem) {
	for item := range qr {
		switch item.Event {
		case "code":
			l.mu.Lock()
			l.state = stateQR
			l.qr = item.Code
			l.qrUntil = time.Now().Add(item.Timeout)
			l.mu.Unlock()
		case "success":
			l.setState(stateConnecting, "")
			l.log.Info().Msg("linked")
		case "timeout":
			l.log.Info().Msg("QR not scanned in time")
			l.drop("")
			l.forget()
			return
		default:
			l.log.Warn().Str("event", item.Event).Msg("linking failed")
			msg := "linking failed"
			if item.Error != nil {
				msg = "linking failed: " + item.Error.Error()
			}
			l.drop(msg)
			l.forget()
			return
		}
	}
}

func (l *line) onEvent(evt any) {
	switch e := evt.(type) {
	case *events.Connected:
		l.mu.Lock()
		wa := l.wa
		l.mu.Unlock()
		if wa == nil {
			return
		}
		phone := ""
		if wa.Store.ID != nil {
			phone = wa.Store.ID.User
		}
		l.mu.Lock()
		l.state = stateConnected
		l.lastErr = ""
		l.qr = ""
		first := l.phone == ""
		l.phone = phone
		l.mu.Unlock()
		// A device with no push name cannot send presence, and WhatsApp
		// delivers call offers to devices that are available.
		if wa.Store.PushName == "" {
			wa.Store.PushName = "CRM"
		}
		if err := wa.SendPresence(l.srv.ctx, types.PresenceAvailable); err != nil {
			l.log.Warn().Err(err).Msg("send presence failed")
		}
		if first {
			l.srv.hook.send(event{Event: "linked", Line: l.id, Phone: phone})
		}
		l.log.Info().Str("phone", phone).Msg("connected")
	case *events.Disconnected:
		l.mu.Lock()
		if l.state == stateConnected {
			l.state = stateConnecting
		}
		l.mu.Unlock()
	case *events.LoggedOut:
		l.log.Warn().Str("reason", e.Reason.String()).Msg("logged out from the phone")
		l.endAllCalls()
		l.drop("")
		l.forget()
		l.srv.hook.send(event{Event: "logged_out", Line: l.id})
	case *events.StreamReplaced:
		l.setState(stateError, "this session was opened somewhere else; link it again")
	case *events.TemporaryBan:
		l.setState(stateError, "WhatsApp temporarily banned this device: "+e.String())
	case *events.ConnectFailure:
		l.setState(stateError, "WhatsApp refused the connection ("+e.Reason.String()+")")
	}
}

// drop disconnects and closes the session store, keeping the file.
func (l *line) drop(errText string) {
	l.mu.Lock()
	wa, container := l.wa, l.container
	l.wa, l.mc, l.container = nil, nil, nil
	l.qr = ""
	l.phone = ""
	if errText != "" {
		l.state, l.lastErr = stateError, errText
	} else {
		l.state, l.lastErr = stateUnlinked, ""
	}
	l.mu.Unlock()
	if wa != nil {
		wa.Disconnect()
	}
	if container != nil {
		container.Close()
	}
}

// forget deletes the session file (unlinked for good).
func (l *line) forget() {
	path := l.srv.dbPath(l.id)
	for _, p := range []string{path, path + "-wal", path + "-shm", path + "-journal"} {
		_ = os.Remove(p)
	}
}

func (l *line) disconnect() {
	l.mu.Lock()
	wa := l.wa
	l.mu.Unlock()
	if wa != nil {
		wa.Disconnect()
	}
}

// unlink logs the device out on WhatsApp (it leaves the phone's Linked
// devices) and deletes the session.
func (l *line) unlink() {
	l.endAllCalls()
	l.mu.Lock()
	wa := l.wa
	l.mu.Unlock()
	if wa != nil && wa.IsLoggedIn() {
		ctx, cancel := context.WithTimeout(l.srv.ctx, 10*time.Second)
		if err := wa.Logout(ctx); err != nil {
			l.log.Warn().Err(err).Msg("logout")
		}
		cancel()
	}
	l.drop("")
	l.forget()
}

func (l *line) ready() (*meowcaller.Client, *whatsmeow.Client, bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.mc, l.wa, l.mc != nil && l.state == stateConnected
}

// peerPhone is the caller's phone digits. Calls often come from a LID
// (WhatsApp's private address); the session's LID map usually knows its phone.
func (l *line) peerPhone(peer types.JID) string {
	if peer.Server == types.DefaultUserServer {
		return peer.User
	}
	_, wa, _ := l.ready()
	if peer.Server == types.HiddenUserServer && wa != nil {
		ctx, cancel := context.WithTimeout(l.srv.ctx, 3*time.Second)
		defer cancel()
		if pn, err := wa.Store.LIDs.GetPNForLID(ctx, peer); err == nil && !pn.IsEmpty() {
			return pn.User
		}
	}
	return ""
}

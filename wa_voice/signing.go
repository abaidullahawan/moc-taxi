package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strings"
	"sync"
	"time"
)

// ticket is what Rails signs for a browser to open one call's audio socket:
//
//	op "answer": take incoming call Call on line Line (Rails claimed it first)
//	op "dial":   call To (digits, with country code) from line Line
//
// base64url(JSON) + "." + base64url(HMAC-SHA256(secret, base64url(JSON))).
// Good until Exp (unix seconds), and only once (Nonce).
type ticket struct {
	Op    string `json:"op"`
	Line  int64  `json:"line"`
	Call  string `json:"call,omitempty"`
	To    string `json:"to,omitempty"`
	User  int64  `json:"user"`
	Name  string `json:"name,omitempty"`
	Rec   bool   `json:"rec,omitempty"` // record the call (Settings → WhatsApp → Record calls)
	Exp   int64  `json:"exp"`
	Nonce string `json:"nonce"`
}

func sign(secret string, data []byte) []byte {
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write(data)
	return mac.Sum(nil)
}

// bodySignature is the X-Wa-Voice-Signature of a webhook body.
func bodySignature(secret string, body []byte) string {
	return hex.EncodeToString(sign(secret, body))
}

// usedNonces keeps tickets from being replayed while they are still in date.
type usedNonces struct {
	mu   sync.Mutex
	seen map[string]time.Time
}

func (u *usedNonces) take(nonce string, until time.Time) bool {
	u.mu.Lock()
	defer u.mu.Unlock()
	now := time.Now()
	for k, exp := range u.seen {
		if now.After(exp) {
			delete(u.seen, k)
		}
	}
	if _, ok := u.seen[nonce]; ok {
		return false
	}
	u.seen[nonce] = until
	return true
}

func (s *server) readTicket(raw string) (ticket, error) {
	var t ticket
	payload, mac, ok := strings.Cut(raw, ".")
	if !ok {
		return t, errors.New("bad ticket")
	}
	got, err := base64.RawURLEncoding.DecodeString(mac)
	if err != nil || !hmac.Equal(got, sign(s.cfg.secret, []byte(payload))) {
		return t, errors.New("bad ticket signature")
	}
	body, err := base64.RawURLEncoding.DecodeString(payload)
	if err != nil {
		return t, errors.New("bad ticket")
	}
	if err := json.Unmarshal(body, &t); err != nil {
		return t, errors.New("bad ticket")
	}
	exp := time.Unix(t.Exp, 0)
	if time.Now().After(exp) {
		return t, errors.New("this call link expired; try again")
	}
	if t.Nonce == "" || !s.nonces.take(t.Nonce, exp.Add(time.Minute)) {
		return t, errors.New("this call link was already used")
	}
	return t, nil
}

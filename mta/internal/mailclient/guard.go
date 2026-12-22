package mailclient

import (
	"net"
	"strings"
	"sync"
	"time"
)

// Failed sign-ins, shared by IMAP and submission. Two counts per
// loginFailWindow, both refused without a call to the backend once full:
//
//   - per client IP and login (loginFailLimit): other people behind the same
//     office address keep their sign-in, and nobody can lock a person out from
//     elsewhere;
//   - per client IP across all logins (ipFailLimit): one address cannot walk
//     through usernames, and it holds at most ipFailLimit+1 entries here.
//
// The table is capped at maxGuardEntries; when it is full a new address is
// refused until windows end.
const (
	loginFailLimit  = 10
	ipFailLimit     = 100
	loginFailWindow = 15 * time.Minute
	maxGuardEntries = 200_000
)

type failWindow struct {
	start time.Time
	count int
}

type loginGuard struct {
	mu        sync.Mutex
	fails     map[string]*failWindow
	lastSweep time.Time
}

// reservation is one try held against its two windows. Refunding goes to
// these windows, never to a newer one under the same key.
type reservation struct{ ip, pair *failWindow }

func newLoginGuard() *loginGuard { return &loginGuard{fails: map[string]*failWindow{}} }

// remoteIP is the address without its port; the whole string if it has none.
func remoteIP(addr net.Addr) string {
	host, _, err := net.SplitHostPort(addr.String())
	if err != nil {
		return addr.String()
	}
	return host
}

func guardKey(ip, login string) string { return ip + "\x00" + strings.ToLower(strings.TrimSpace(login)) }

// window returns the live window of a key, or nil when the table is full.
// Caller holds the lock.
func (g *loginGuard) window(key string, now time.Time) *failWindow {
	w := g.fails[key]
	if w == nil || now.Sub(w.start) >= loginFailWindow {
		if w == nil && len(g.fails) >= maxGuardEntries {
			return nil
		}
		w = &failWindow{start: now}
		g.fails[key] = w
	}
	return w
}

// attempt reserves one try and reports whether it may go on. The try counts
// as failed until refund is called, so parallel tries cannot pass a limit
// together.
func (g *loginGuard) attempt(ip, login string) (reservation, bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	now := time.Now()
	if now.Sub(g.lastSweep) > loginFailWindow || len(g.fails) >= maxGuardEntries && now.Sub(g.lastSweep) > time.Minute {
		for k, w := range g.fails { // drop ended windows
			if now.Sub(w.start) >= loginFailWindow {
				delete(g.fails, k)
			}
		}
		g.lastSweep = now
	}
	ipw := g.window(ip, now)
	if ipw == nil || ipw.count >= ipFailLimit {
		return reservation{}, false
	}
	pw := g.window(guardKey(ip, login), now)
	if pw == nil || pw.count >= loginFailLimit {
		return reservation{}, false
	}
	ipw.count++
	pw.count++
	return reservation{ip: ipw, pair: pw}, true
}

// refund gives the try back: the password was right, or the backend failed
// for another reason.
func (g *loginGuard) refund(r reservation) {
	g.mu.Lock()
	defer g.mu.Unlock()
	for _, w := range []*failWindow{r.ip, r.pair} {
		if w != nil && w.count > 0 {
			w.count--
		}
	}
}

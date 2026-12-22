package smtpd

import (
	"context"
	"fmt"
	"testing"
	"time"

	"github.com/inbox2/mta/internal/queue"
	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"
)

func limitBackend() *Backend {
	cfg := DefaultConfig()
	cfg.MaxConnsPerIP = 2
	cfg.RcptFailLimit = 3
	cfg.RcptFailWindow = 10 * time.Minute
	return &Backend{
		config:     cfg,
		connsPerIP: make(map[string]int),
		rcptFails:  make(map[string]*rcptFailWindow),
	}
}

func TestPerIPConnCap(t *testing.T) {
	b := limitBackend()

	if !b.acquireConn("1.2.3.4") || !b.acquireConn("1.2.3.4") {
		t.Fatal("first two connections should be admitted")
	}
	if b.acquireConn("1.2.3.4") {
		t.Fatal("third concurrent connection should be refused")
	}
	if !b.acquireConn("5.6.7.8") {
		t.Fatal("other IPs must be unaffected")
	}

	b.releaseConn("1.2.3.4")
	if !b.acquireConn("1.2.3.4") {
		t.Fatal("slot should free up after release")
	}

	// Full drain self-cleans the map entry.
	b.releaseConn("1.2.3.4")
	b.releaseConn("1.2.3.4")
	if _, ok := b.connsPerIP["1.2.3.4"]; ok {
		t.Fatal("zeroed IP should be deleted from the map")
	}
}

func TestRcptFailureBudget(t *testing.T) {
	b := limitBackend()
	ip := "1.2.3.4"

	for i := 0; i < 3; i++ {
		if b.rcptBudgetExhausted(ip) {
			t.Fatalf("budget exhausted after only %d failures", i)
		}
		b.recordRcptFailure(ip)
	}
	if !b.rcptBudgetExhausted(ip) {
		t.Fatal("budget should be exhausted after RcptFailLimit failures")
	}
	if b.rcptBudgetExhausted("5.6.7.8") {
		t.Fatal("other IPs must be unaffected")
	}

	// Window rollover resets the budget.
	b.rcptFails[ip].start = time.Now().Add(-11 * time.Minute)
	if b.rcptBudgetExhausted(ip) {
		t.Fatal("expired window should reset the budget")
	}

	// A failure after expiry starts a fresh window and sweeps stale entries.
	b.rcptFails["9.9.9.9"] = &rcptFailWindow{start: time.Now().Add(-11 * time.Minute), count: 3}
	b.lastSweep = time.Now().Add(-11 * time.Minute)
	b.recordRcptFailure(ip)
	if b.rcptFails[ip].count != 1 {
		t.Fatalf("fresh window count = %d, want 1", b.rcptFails[ip].count)
	}
	if _, ok := b.rcptFails["9.9.9.9"]; ok {
		t.Fatal("sweep should drop expired windows")
	}
}

func TestPublishErrorTooLargeIsPermanent(t *testing.T) {
	for _, e := range []error{
		&jetstream.APIError{Code: 503, ErrorCode: 10077, Description: "message too large"},
		&jetstream.APIError{Code: 400, ErrorCode: 10054},
		queue.ErrPayloadTooLarge,
	} {
		if got := publishError(fmt.Errorf("publish to x: %w", e), 0); got.Code != 552 {
			t.Fatalf("%v gave %d, want 552", e, got.Code)
		}
	}
	// After an earlier domain was queued, too large stays temporary.
	if got := publishError(queue.ErrPayloadTooLarge, 1); got.Code != 451 {
		t.Fatalf("late too-large gave %d, want 451", got.Code)
	}
	// Any other store failure is temporary.
	if got := publishError(&jetstream.APIError{Code: 503, ErrorCode: 10077, Description: "insufficient resources"}, 0); got.Code != 451 {
		t.Fatalf("store failure gave %d, want 451", got.Code)
	}
	if got := publishError(nats.ErrMaxPayload, 0); got.Code != 552 {
		t.Fatalf("max payload gave %d, want 552", got.Code)
	}
	if got := publishError(context.DeadlineExceeded, 0); got.Code != 451 {
		t.Fatalf("timeout gave %d, want 451", got.Code)
	}
}

func TestLargeSlotAdmitsOneAtATime(t *testing.T) {
	if !acquireLargeSlot(time.Second) {
		t.Fatal("free slot should be taken at once")
	}
	if acquireLargeSlot(20 * time.Millisecond) {
		t.Fatal("second large message must wait while the slot is held")
	}
	<-largeSlot
	if !acquireLargeSlot(time.Second) {
		t.Fatal("slot should free up after release")
	}
	<-largeSlot
}

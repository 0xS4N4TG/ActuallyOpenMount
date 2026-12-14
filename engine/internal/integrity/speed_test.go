package integrity

import (
	"context"
	"errors"
	"fmt"
	"testing"
	"time"
)

// slowStore is a Store where every read and write takes as long as a
// Google Drive round trip.
type slowStore struct {
	*memStore
	delay time.Duration
}

func (s slowStore) Get(ctx context.Context, name string) ([]byte, error) {
	time.Sleep(s.delay)
	return s.memStore.Get(ctx, name)
}

func (s slowStore) Put(ctx context.Context, name string, b []byte) error {
	time.Sleep(s.delay)
	return s.memStore.Put(ctx, name, b)
}

// TestOpenAndFlushSpeed is the "signed file list" step of unlocking (31 to
// 35 s in the real log) with a 50 ms round trip, reading the shards one
// at a time as before and 8 at a time.
func TestOpenAndFlushSpeed(t *testing.T) {
	run := func(readers int) (openTook, flushTook time.Duration) {
		defer func(n int) { shardReaders = n }(shardReaders)
		shardReaders = readers
		st := slowStore{newMem(), 50 * time.Millisecond}
		state := t.TempDir()
		m := open(t, opts(t, st, state, "a"))
		for i := 0; i < 400; i++ {
			upload(m, fmt.Sprintf("dir/file-%d", i), header(), int64(i))
		}
		start := time.Now()
		flush(t, m)
		flushTook = time.Since(start)

		start = time.Now()
		m2 := open(t, opts(t, st, t.TempDir(), "b"))
		openTook = time.Since(start)
		for i := 0; i < 400; i++ {
			if _, ok := m2.entries[fmt.Sprintf("dir/file-%d", i)]; !ok {
				t.Fatalf("entry %d missing after open", i)
			}
		}
		return
	}
	o1, f1 := run(1)
	o8, f8 := run(8)
	t.Logf("open the signed list (index + 16 shards, 50ms per round trip): before %v, after %v (%.1fx)",
		o1.Round(time.Millisecond), o8.Round(time.Millisecond), float64(o1)/float64(o8))
	t.Logf("write 16 changed shards: before %v, after %v (%.1fx)",
		f1.Round(time.Millisecond), f8.Round(time.Millisecond), float64(f1)/float64(f8))
	if o8*2 > o1 || f8*2 > f1 {
		t.Fatalf("not 2x faster: open %v -> %v, flush %v -> %v", o1, o8, f1, f8)
	}
}

// A shard that was changed must still be reported as tampering when the
// shards are read side by side, whatever else fails at the same moment.
func TestParallelOpenStillCatchesTampering(t *testing.T) {
	st := newMem()
	m := open(t, opts(t, st, t.TempDir(), "a"))
	for i := 0; i < 200; i++ {
		upload(m, fmt.Sprintf("f%d", i), header(), 10)
	}
	flush(t, m)
	n := 0
	for name := range st.snapshot() {
		if validShardName(name) {
			n++
			if n == 3 {
				b, _ := st.Get(ctx, name)
				b[len(b)/2] ^= 0xff
				_ = st.Put(ctx, name, b)
			}
		}
	}
	if n < 8 {
		t.Fatalf("expected many shards, got %d", n)
	}
	if _, err := Open(ctx, opts(t, st, t.TempDir(), "b")); !errors.Is(err, ErrTampered) {
		t.Fatalf("changed shard: %v", err)
	}
}

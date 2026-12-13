package mount

import (
	"context"
	"net"
	"testing"
)

func TestAllowOwners(t *testing.T) {
	self := 100
	cases := []struct {
		name     string
		owners   []Owner
		mounting bool
		want     bool
	}{
		{"kernel holds the socket", nil, false, true},
		{"only our own end", []Owner{{PID: self}}, false, true},
		{"another program", []Owner{{PID: 7, Exec: "/Users/me/evil"}}, false, false},
		{"another program while mounting", []Owner{{PID: 7, Exec: "/tmp/mount_nfs"}}, true, false},
		{"mount_nfs while mounting", []Owner{{PID: 8, Exec: mountNFS}}, true, true},
		{"mount_nfs after mounting", []Owner{{PID: 8, Exec: mountNFS}}, false, false},
		{"unknown executable", []Owner{{PID: 9}}, true, false},
		{"mount_nfs plus another", []Owner{{PID: 8, Exec: mountNFS}, {PID: 9, Exec: "/bin/x"}}, true, false},
	}
	for _, c := range cases {
		if got := allowOwners(c.owners, self, c.mounting); got != c.want {
			t.Errorf("%s: got %v, want %v", c.name, got, c.want)
		}
	}
}

func TestParseLsof(t *testing.T) {
	out := []byte("p100\nf5\nn127.0.0.1:2049->127.0.0.1:600\np200\nf3\nn127.0.0.1:600->127.0.0.1:2049\np300\nf4\nn127.0.0.1:6000->127.0.0.1:2049\n")
	got := parseLsof(out, 600)
	if len(got) != 1 || got[0] != 200 {
		t.Fatalf("got %v, want [200]", got)
	}
}

type fakeConn struct {
	net.Conn
	remote net.Addr
}

func (f fakeConn) RemoteAddr() net.Addr { return f.remote }

func TestAllowConnUsesOwners(t *testing.T) {
	old := PeerOwners
	defer func() { PeerOwners = old }()
	reserved := fakeConn{remote: &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 700}}
	high := fakeConn{remote: &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 50000}}

	PeerOwners = func(context.Context, int) ([]Owner, error) { return nil, nil }
	if !allowConn(reserved) {
		t.Error("kernel connection from a reserved port was refused")
	}
	if allowConn(high) {
		t.Error("connection from a high port was allowed")
	}
	PeerOwners = func(context.Context, int) ([]Owner, error) {
		return []Owner{{PID: 4242, Exec: "/Users/me/Downloads/tool"}}, nil
	}
	if allowConn(reserved) {
		t.Error("connection held by another program was allowed")
	}
	PeerOwners = func(context.Context, int) ([]Owner, error) { return nil, errNoLsof }
	if !allowConn(reserved) {
		t.Error("without lsof the reserved-port check alone should decide")
	}
}

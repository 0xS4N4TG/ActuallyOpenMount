package mount

import (
	"context"
	"errors"
	"net"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/rclone/rclone/backend/local"
	"github.com/rclone/rclone/fs/config/configmap"
	"github.com/rclone/rclone/vfs"
	gonfs "github.com/willscott/go-nfs"
)

type fakeInfo struct{ os.FileInfo }

func (fakeInfo) Name() string       { return "a" }
func (fakeInfo) Size() int64        { return 1 << 30 }
func (fakeInfo) Mode() os.FileMode  { return 0o644 }
func (fakeInfo) ModTime() time.Time { return time.Unix(0, 0) }
func (fakeInfo) IsDir() bool        { return false }
func (fakeInfo) Sys() any           { return nil }

func TestUsedHookDefault(t *testing.T) {
	SetUsedFunc(nil)
	a := gonfs.ToFileAttribute(fakeInfo{}, "a")
	if a.Used != 1<<30 || a.Filesize != 1<<30 {
		t.Fatalf("default used = %d", a.Used)
	}
	// Non-VFS nodes report 0 once the hook is set.
	SetUsedFunc(func(vfs.Node) uint64 { return 42 })
	defer SetUsedFunc(nil)
	a = gonfs.ToFileAttribute(fakeInfo{}, "a")
	if a.Used != 0 || a.Filesize != 1<<30 {
		t.Fatalf("hooked used = %d size = %d", a.Used, a.Filesize)
	}
}

func TestPrepare(t *testing.T) {
	d := t.TempDir()
	if err := prepare(d + "/Drive"); err != nil {
		t.Fatal(err)
	}
	_ = os.WriteFile(d+"/Drive/x", nil, 0o644)
	if err := prepare(d + "/Drive"); err == nil {
		t.Fatal("non-empty folder accepted")
	}
}

func TestAllowPeer(t *testing.T) {
	cases := []struct {
		addr net.Addr
		ok   bool
	}{
		{&net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 1001}, true},
		{&net.TCPAddr{IP: net.IPv6loopback, Port: 900}, true},
		{&net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 50123}, false},
		{&net.TCPAddr{IP: net.IPv4(192, 168, 1, 5), Port: 800}, false},
		{&net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 0}, false},
		{&net.UnixAddr{Name: "/tmp/x"}, false},
		{nil, false},
	}
	for _, c := range cases {
		if got := AllowPeer(c.addr); got != c.ok {
			t.Errorf("AllowPeer(%v) = %v", c.addr, got)
		}
	}
}

// A program connecting from a normal (high) port is cut off before it can
// send a request; a connection from a reserved port is served.
func TestServerRefusesHighPorts(t *testing.T) {
	f, err := local.NewFs(context.Background(), "t", t.TempDir(), configmap.Simple{})
	if err != nil {
		t.Fatal(err)
	}
	v := vfs.New(context.Background(), f, nil)
	defer v.Shutdown()
	m, err := Serve(context.Background(), v)
	if err != nil {
		t.Fatal(err)
	}
	defer m.Close()
	addr := "127.0.0.1:" + m.Port

	open := func(d net.Dialer) bool {
		var c net.Conn
		var err error
		for try := 0; try < 50; try++ {
			if la, ok := d.LocalAddr.(*net.TCPAddr); ok {
				la.Port = 600 + (os.Getpid()+try*7)%400 // a free reserved port
			}
			if c, err = d.Dial("tcp", addr); err == nil {
				break
			}
		}
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		defer c.Close()
		_ = c.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
		_, err = c.Read(make([]byte, 1))
		var ne net.Error
		return errors.As(err, &ne) && ne.Timeout() // still open, waiting for a request
	}
	if open(net.Dialer{}) {
		t.Fatal("connection from a high port was served")
	}
	if os.Geteuid() != 0 {
		t.Skip("binding a reserved port needs root on this system")
	}
	low := net.Dialer{LocalAddr: &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 600}}
	if !open(low) {
		t.Fatal("connection from a reserved port was refused")
	}
}

func TestCheckPoint(t *testing.T) {
	home, _ := os.UserHomeDir()
	if p, err := CheckPoint(""); err != nil || p != filepath.Join(home, "Sealdrive") {
		t.Fatalf("default: %q %v", p, err)
	}
	if p, err := CheckPoint(home + "/Drives/../Sealdrive/"); err != nil || p != filepath.Join(home, "Sealdrive") {
		t.Fatalf("cleaned: %q %v", p, err)
	}
	for _, bad := range []string{"Sealdrive", "force", home, "/tmp/x", home + "/../other", home + "/-o"} {
		if _, err := CheckPoint(bad); err == nil {
			t.Errorf("accepted %q", bad)
		}
	}
}

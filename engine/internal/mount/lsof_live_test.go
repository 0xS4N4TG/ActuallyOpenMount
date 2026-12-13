package mount

import (
	"context"
	"net"
	"os"
	"os/exec"
	"strconv"
	"testing"
	"time"
)

// Checks lsofOwners against a real connection held by another process.
func TestLsofOwnersLive(t *testing.T) {
	if _, err := exec.LookPath("lsof"); err != nil {
		t.Skip("no lsof")
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	port := l.Addr().(*net.TCPAddr).Port
	// Re-run this test binary as the client, in a process of its own.
	cmd := exec.Command(os.Args[0], "-test.run=TestHelperClient")
	cmd.Env = append(os.Environ(), "SEALDRIVE_TEST_DIAL=127.0.0.1:"+strconv.Itoa(port))
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer cmd.Process.Kill()
	c, err := l.Accept()
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	peer := c.RemoteAddr().(*net.TCPAddr).Port
	owners, err := lsofOwners(context.Background(), peer)
	if err != nil {
		t.Fatal(err)
	}
	if len(owners) != 1 || owners[0].PID != cmd.Process.Pid || owners[0].Exec == "" {
		t.Fatalf("owners %+v, want client pid %d", owners, cmd.Process.Pid)
	}
	if allowOwners(owners, os.Getpid(), true) {
		t.Fatal("another process's connection was allowed")
	}
	// Our own client end.
	c2, err := net.DialTimeout("tcp", l.Addr().String(), time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer c2.Close()
	own, err := lsofOwners(context.Background(), c2.LocalAddr().(*net.TCPAddr).Port)
	if err != nil {
		t.Fatal(err)
	}
	if !allowOwners(own, os.Getpid(), false) {
		t.Fatalf("our own connection was refused: %+v", own)
	}
	// A port nobody holds: lsof finds nothing.
	none, err := lsofOwners(context.Background(), 1)
	if err != nil || len(none) != 0 {
		t.Fatalf("free port: %v %v", none, err)
	}
	t.Logf("client exec %q", owners[0].Exec)
}

// TestHelperClient is the client process for TestLsofOwnersLive.
func TestHelperClient(t *testing.T) {
	addr := os.Getenv("SEALDRIVE_TEST_DIAL")
	if addr == "" {
		t.Skip("helper process only")
	}
	c, err := net.Dial("tcp", addr)
	if err != nil {
		os.Exit(1)
	}
	defer c.Close()
	time.Sleep(5 * time.Second)
}

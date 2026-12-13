package mount

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"log"
	"net"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync/atomic"
	"time"
)

// The second check on who talks to the NFS server.
//
// The reserved-port check in AllowPeer stops ordinary programs, but since
// macOS 10.14 any program may bind a port below 1024 on the wildcard
// address, so it isn't enough by itself. The Mac's NFS client lives in the
// kernel: its socket belongs to no process. So for every connection that
// passes the port check, Sealdrive asks lsof which processes hold the other
// end. If a program does, the connection is refused, unless it is Apple's
// /sbin/mount_nfs while Sealdrive itself is mounting the drive (mount_nfs
// asks for the drive's handle from user space before the kernel takes
// over).
//
// lsof run without root only sees this user's own processes, so a program
// run by another account on the Mac is not caught here. Those accounts
// are kept out of the files by the drive's 0700 folder permissions, but
// could still reach the server over the network socket. See
// docs/security.md.

// Owner is a process that holds one end of a TCP connection.
type Owner struct {
	PID  int
	Exec string // the program's executable, as the kernel knows it
}

// mountNFS is Apple's NFS mount helper. It sits on the sealed system
// volume, so another program can't be put in its place.
const mountNFS = "/sbin/mount_nfs"

// mounting is set while MountAt runs mount_nfs.
var mounting atomic.Bool

// PeerOwners finds the processes holding the client end of a loopback
// connection from port. It is a variable so tests can replace it.
var PeerOwners = lsofOwners

// CheckOwners turns the peer check off when SEALDRIVE_NFS_NO_PEER_CHECK=1
// is set in the engine's environment. Only for troubleshooting.
var CheckOwners = os.Getenv("SEALDRIVE_NFS_NO_PEER_CHECK") != "1"

var warnedNoLsof atomic.Bool

// allowOwners decides from the owners of a connection's client end.
func allowOwners(owners []Owner, self int, mountingNow bool) bool {
	for _, o := range owners {
		if o.PID == self {
			continue // the server's own end of the connection
		}
		if mountingNow && o.Exec == mountNFS {
			continue
		}
		return false
	}
	return true
}

// allowConn runs both checks on a new connection.
func allowConn(c net.Conn) bool {
	if !AllowPeer(c.RemoteAddr()) {
		return false
	}
	if !CheckOwners {
		return true
	}
	port := c.RemoteAddr().(*net.TCPAddr).Port
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	owners, err := PeerOwners(ctx, port)
	if err != nil {
		// Without lsof we can't tell; the reserved-port check still holds.
		if !warnedNoLsof.Swap(true) {
			log.Printf("mount: can't check which program opened an NFS connection: %v", err)
		}
		return true
	}
	ok := allowOwners(owners, os.Getpid(), mounting.Load())
	if !ok {
		log.Printf("mount: refused an NFS connection from port %d held by %v", port, owners)
	}
	return ok
}

var errNoLsof = errors.New("lsof not found")

// lsofOwners asks lsof which of this user's processes hold a TCP socket
// whose local end is 127.0.0.1:port.
func lsofOwners(ctx context.Context, port int) ([]Owner, error) {
	lsof := "/usr/sbin/lsof"
	if _, err := os.Stat(lsof); err != nil {
		p, err := exec.LookPath("lsof")
		if err != nil {
			return nil, errNoLsof
		}
		lsof = p
	}
	// -i matches either end, so this also lists the server's own end;
	// parseLsof keeps only sockets whose local end is the port.
	out, err := exec.CommandContext(ctx, lsof, "-nP", "-w", "-a",
		"-iTCP@127.0.0.1:"+strconv.Itoa(port), "-F", "pn").Output()
	if err != nil {
		var ee *exec.ExitError
		// lsof exits 1 with no output when nothing matches: the kernel
		// holds the socket.
		if errors.As(err, &ee) && ee.ExitCode() == 1 && len(bytes.TrimSpace(out)) == 0 {
			return nil, nil
		}
		return nil, fmt.Errorf("lsof: %w", err)
	}
	pids := parseLsof(out, port)
	owners := make([]Owner, 0, len(pids))
	for _, pid := range pids {
		owners = append(owners, Owner{PID: pid, Exec: lsofExec(ctx, lsof, pid)})
	}
	return owners, nil
}

// parseLsof reads lsof -F pn output and returns the processes that hold a
// socket whose local end is on port. Names look like
// "127.0.0.1:600->127.0.0.1:49152".
func parseLsof(out []byte, port int) []int {
	var pids []int
	seen := map[int]bool{}
	pid := 0
	suffix := ":" + strconv.Itoa(port)
	sc := bufio.NewScanner(bytes.NewReader(out))
	for sc.Scan() {
		line := sc.Text()
		if line == "" {
			continue
		}
		switch line[0] {
		case 'p':
			pid, _ = strconv.Atoi(line[1:])
		case 'n':
			local, _, _ := strings.Cut(line[1:], "->")
			if strings.HasSuffix(local, suffix) && pid > 0 && !seen[pid] {
				seen[pid] = true
				pids = append(pids, pid)
			}
		}
	}
	return pids
}

// lsofExec returns the executable a process runs, from its "txt" file
// (read by the kernel from the program's file, so the program can't
// change it the way it can change its own name).
func lsofExec(ctx context.Context, lsof string, pid int) string {
	out, err := exec.CommandContext(ctx, lsof, "-nP", "-w", "-a", "-p", strconv.Itoa(pid), "-d", "txt", "-F", "n").Output()
	if err != nil {
		return ""
	}
	sc := bufio.NewScanner(bytes.NewReader(out))
	for sc.Scan() {
		if l := sc.Text(); strings.HasPrefix(l, "n") {
			return l[1:]
		}
	}
	return ""
}

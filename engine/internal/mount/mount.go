// Package mount shows the drive in Finder.
//
// It serves the rclone VFS over NFS on a random port on 127.0.0.1 and
// mounts it with the Mac's own NFS client, the same way `rclone nfsmount`
// does. That needs no kernel extension, no macFUSE and no special
// entitlement, so it works in an unsigned app.
package mount

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"

	rnfs "github.com/rclone/rclone/cmd/serve/nfs"
	"github.com/rclone/rclone/vfs"
	gonfs "github.com/willscott/go-nfs"
)

// AllowPeer decides whether a connection to the NFS server may go on. The
// Mac's NFS client (in the kernel) connects from a reserved port (below
// 1024) on the loopback address, because Sealdrive mounts with "resvport".
// An ordinary program connects from a high port, so this shuts out casual
// local access to the decrypted files. It is not a complete barrier by
// itself; allowConn adds a check on which program holds the connection
// (see peer.go and docs/security.md).
func AllowPeer(addr net.Addr) bool {
	t, ok := addr.(*net.TCPAddr)
	if !ok || t == nil {
		return false
	}
	return t.IP.IsLoopback() && t.Port > 0 && t.Port < 1024
}

// AllowAnyPort turns the reserved-port check off. Only for troubleshooting:
// set SEALDRIVE_NFS_ANY_PORT=1 in the engine's environment.
var AllowAnyPort = os.Getenv("SEALDRIVE_NFS_ANY_PORT") == "1"

func init() {
	gonfs.AcceptFunc = func(c net.Conn) bool {
		if AllowAnyPort {
			return true
		}
		return allowConn(c)
	}
}

// CheckPoint cleans and checks a mount location. It must be an absolute
// path inside the home folder (or the default ~/Sealdrive when empty), and
// not the home folder itself.
func CheckPoint(point string) (string, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	if point == "" {
		return filepath.Join(home, "Sealdrive"), nil
	}
	if !filepath.IsAbs(point) {
		return "", errors.New("the drive location must be a full path")
	}
	p := filepath.Clean(point)
	rel, err := filepath.Rel(home, p)
	if err != nil || rel == "." || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", errors.New("pick a folder inside your home folder for the drive")
	}
	for _, part := range strings.Split(rel, string(filepath.Separator)) {
		if strings.HasPrefix(part, "-") {
			return "", errors.New("folder names in the drive location can't start with -")
		}
	}
	return p, nil
}

// Mount is a running NFS server and, optionally, its OS mount.
type Mount struct {
	Point string
	Port  string

	srv     *rnfs.Server
	mounted bool
	mu      sync.Mutex
	done    chan error
}

// SetUsedFunc installs the hook that tells Finder how much of each file is
// on this Mac. Pass nil to report full sizes.
func SetUsedFunc(fn func(v vfs.Node) uint64) {
	if fn == nil {
		gonfs.UsedFunc = nil
		return
	}
	gonfs.UsedFunc = func(info os.FileInfo, _ string) uint64 {
		n, ok := info.(vfs.Node)
		if !ok || info.IsDir() {
			return 0
		}
		return fn(n)
	}
}

// Serve starts the NFS server for v without mounting it.
func Serve(ctx context.Context, v *vfs.VFS) (*Mount, error) {
	opt := rnfs.Opt
	opt.ListenAddr = "127.0.0.1:0"
	srv, err := rnfs.NewServer(ctx, v, &opt)
	if err != nil {
		return nil, err
	}
	_, port, err := net.SplitHostPort(srv.Addr().String())
	if err != nil {
		return nil, err
	}
	m := &Mount{srv: srv, Port: port, done: make(chan error, 1)}
	go func() { m.done <- srv.Serve() }()
	return m, nil
}

// Options returns the mount options for this OS.
func (m *Mount) options() []string {
	o := []string{
		"-o", "port=" + m.Port,
		"-o", "mountport=" + m.Port,
		"-o", "tcp",
	}
	if runtime.GOOS == "darwin" {
		// The NFS server has no lock manager, so keep locks on the Mac.
		// Apps that lock files (Office, Pages, many editors) need this.
		o = append(o, "-o", "locallocks")
		// Connect from a reserved port; AllowPeer refuses anything else.
		// This is macOS's default, but say it so nobody drops it.
		o = append(o, "-o", "resvport")
	}
	return o
}

// MountAt mounts the served drive at point (an empty folder the user owns).
func (m *Mount) MountAt(point string) error {
	if err := prepare(point); err != nil {
		return err
	}
	args := append(m.options(), "localhost:/", point)
	mounting.Store(true)
	defer mounting.Store(false)
	out, err := exec.Command("mount", append([]string{"-t", "nfs"}, args...)...).CombinedOutput()
	if err != nil {
		return fmt.Errorf("mount failed: %s: %w", bytes.TrimSpace(out), err)
	}
	m.mu.Lock()
	m.Point, m.mounted = point, true
	m.mu.Unlock()
	rnfs.OnUnmountFunc = func() {
		// Ejected from Finder.
		m.mu.Lock()
		m.mounted = false
		m.mu.Unlock()
	}
	return nil
}

// Mounted reports whether the OS mount is in place.
func (m *Mount) Mounted() bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.mounted
}

// Close unmounts (if mounted) and stops the server.
func (m *Mount) Close() error {
	m.mu.Lock()
	mounted, point := m.mounted, m.Point
	m.mounted = false
	m.mu.Unlock()
	var errs []error
	if mounted {
		var out []byte
		var err error
		if runtime.GOOS == "darwin" {
			out, err = exec.Command("diskutil", "unmount", point).CombinedOutput()
			if err != nil {
				out, err = exec.Command("diskutil", "unmount", "force", point).CombinedOutput()
			}
		} else {
			out, err = exec.Command("umount", point).CombinedOutput()
			if err != nil {
				out, err = exec.Command("umount", "-f", point).CombinedOutput()
			}
		}
		if err != nil {
			errs = append(errs, fmt.Errorf("unmount: %s: %w", bytes.TrimSpace(out), err))
		}
	}
	if err := m.srv.Shutdown(); err != nil && !errors.Is(err, net.ErrClosed) {
		errs = append(errs, err)
	}
	return errors.Join(errs...)
}

// prepare makes sure point is an empty folder that is not already mounted.
func prepare(point string) error {
	if point == "" || point == "/" {
		return errors.New("no mount location set")
	}
	if err := os.MkdirAll(point, 0o755); err != nil {
		return err
	}
	if isMounted(point) {
		return fmt.Errorf("%s is already in use; eject it in Finder first", point)
	}
	entries, err := os.ReadDir(point)
	if err != nil {
		return err
	}
	for _, e := range entries {
		if e.Name() == ".DS_Store" || e.Name() == ".localized" {
			_ = os.Remove(point + "/" + e.Name())
			continue
		}
		return fmt.Errorf("%s is not empty; pick an empty folder for the drive", point)
	}
	return nil
}

func isMounted(point string) bool {
	out, err := exec.Command("mount").Output()
	if err != nil {
		return false
	}
	for _, line := range strings.Split(string(out), "\n") {
		if strings.Contains(line, " on "+point+" ") || strings.HasSuffix(line, " on "+point) {
			return true
		}
	}
	return false
}

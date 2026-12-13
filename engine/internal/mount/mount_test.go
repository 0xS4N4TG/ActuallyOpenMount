package mount

import (
	"os"
	"testing"
	"time"

	gonfs "github.com/willscott/go-nfs"
	"github.com/rclone/rclone/vfs"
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

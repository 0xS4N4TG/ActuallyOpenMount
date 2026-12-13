# Local patch to go-nfs v0.1.0

This is a copy of github.com/willscott/go-nfs v0.1.0 (Apache-2.0, see LICENSE).
Sealdrive changes one thing: `file.go` gains a `UsedFunc` hook so the NFS
"space used" attribute can report the bytes cached on the Mac rather than
the full file size. That is what makes Finder's Get Info show
"Zero bytes on disk" for files that are only in the cloud.

The `example` folder was removed. Nothing else is changed.

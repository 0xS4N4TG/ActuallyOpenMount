# Third-party software

The Sealdrive engine (`engine/`) is built on these projects. Their licences
travel with the app.

| Project | Used for | Licence |
|---|---|---|
| [rclone](https://github.com/rclone/rclone) v1.76.1 | Google Drive backend, crypt encryption, VFS cache, NFS server | MIT, Copyright (C) 2012 by Nick Craig-Wood |
| [go-nfs](https://github.com/willscott/go-nfs) v0.1.0 | NFSv3 server that Finder mounts. A patched copy lives in `engine/third_party/go-nfs` (see `SEALDRIVE_PATCH.md` there) | Apache License 2.0 |
| [golang.org/x/crypto](https://pkg.go.dev/golang.org/x/crypto) | Argon2id, HKDF | BSD 3-Clause |
| [golang.org/x/oauth2](https://pkg.go.dev/golang.org/x/oauth2) | Google sign-in | BSD 3-Clause |
| [google.golang.org/api](https://pkg.go.dev/google.golang.org/api) | Drive API (trash, versions, account) | BSD 3-Clause |
| [trustelem/zxcvbn](https://github.com/trustelem/zxcvbn) v1.0.1 | Password strength scoring (a Go port of Dropbox's zxcvbn) | MIT |
| [dlclark/regexp2](https://github.com/dlclark/regexp2) v1.12.0 | Pattern matching used by zxcvbn | MIT |

rclone pulls in more Go modules. To list every module and its licence, run
`go list -m all` in `engine/`, or use a tool such as
[go-licenses](https://github.com/google/go-licenses).

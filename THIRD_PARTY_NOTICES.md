# Third-party software

The Lockling engine (`engine/`) is built on these projects. Their licences
travel with the app.

| Project | Used for | Licence |
|---|---|---|
| [rclone](https://github.com/rclone/rclone) v1.76.1 | Google Drive, Dropbox and Backblaze B2 backends, crypt encryption, VFS cache | MIT, Copyright (C) 2012 by Nick Craig-Wood |
| [dropbox-sdk-go-unofficial](https://github.com/dropbox/dropbox-sdk-go-unofficial) v6.6.2 | Dropbox API calls inside rclone | MIT |
| [golang.org/x/crypto](https://pkg.go.dev/golang.org/x/crypto) | Argon2id, HKDF | BSD 3-Clause |
| [AWS SDK for Go v2](https://github.com/aws/aws-sdk-go-v2) and [Smithy Go](https://github.com/aws/smithy-go) | R2 S3 requests and multipart uploads | Apache 2.0 |
| [golang.org/x/oauth2](https://pkg.go.dev/golang.org/x/oauth2) | Google, Cloudflare and Dropbox sign-in | BSD 3-Clause |
| [google.golang.org/api](https://pkg.go.dev/google.golang.org/api) | Drive API (trash, versions, account) | BSD 3-Clause |
| [trustelem/zxcvbn](https://github.com/trustelem/zxcvbn) v1.0.1 | Password strength scoring (a Go port of Dropbox's zxcvbn) | MIT |
| [dlclark/regexp2](https://github.com/dlclark/regexp2) v1.12.0 | Pattern matching used by zxcvbn | MIT |

rclone pulls in more Go modules. To list every module and its licence, run
`go list -m all` in `engine/`, or use a tool such as
[go-licenses](https://github.com/google/go-licenses).

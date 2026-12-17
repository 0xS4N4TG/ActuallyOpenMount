package engine

import (
	"context"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/cloud"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/storage"
)

// accountOps is the cloud API for providers with no bin, no version
// history and no share links (Cloudflare R2, Backblaze B2, Dropbox). It
// only knows the account. Capabilities in package storage says which
// features a provider has.
type accountOps struct {
	cloud.Local
	account *cloud.Account
	// backend is set for providers that must clean up old copies of the
	// sealed key when it changes.
	backend *storage.Backend
}

func (o accountOps) Account(context.Context) (*cloud.Account, error) {
	return o.account, nil
}

// PruneRevisions removes older copies of the key file where the provider
// lets Lockling do that. B2 keeps every version of a replaced file until
// it is deleted by version, and an old sealed key must not stay readable
// under the old password. Dropbox and R2 give Lockling no way to remove
// old versions; see docs/dropbox-setup.md.
func (o accountOps) PruneRevisions(ctx context.Context, _ string) error {
	if o.backend == nil || o.backend.Provider() != storage.Backblaze {
		return nil
	}
	base, err := o.backend.AppData(ctx)
	if err != nil {
		return err
	}
	return o.backend.TidyB2(ctx, base)
}

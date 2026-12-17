package storage

// Provider says which cloud keeps the encrypted files.
type Provider string

// The storage providers Lockling can use.
const (
	Google     Provider = "google"
	Cloudflare Provider = "cloudflare"
	Backblaze  Provider = "backblaze"
	Dropbox    Provider = "dropbox"
)

// Name is what people see in the app.
func (p Provider) Name() string {
	switch p {
	case Cloudflare:
		return "Cloudflare R2"
	case Backblaze:
		return "Backblaze B2"
	case Dropbox:
		return "Dropbox"
	}
	return "Google Drive"
}

// Capabilities are the features a provider has beyond plain storage.
// The app keeps the same table (AppModel.StorageProvider.capabilities);
// change both together.
type Capabilities struct {
	// RecentlyDeleted: deleted items wait in a bin and can be restored,
	// for 30 days. Google Drive has its own bin; the other providers
	// keep one in a folder inside the person's own storage (trash.go).
	RecentlyDeleted bool `json:"recentlyDeleted"`
	// Versions: earlier versions of a file can be listed and restored.
	Versions bool `json:"versions"`
	// ShareLinks: expiring share links (they need Google Drive's public
	// file links).
	ShareLinks bool `json:"shareLinks"`
}

// Capabilities returns what the provider supports.
func (p Provider) Capabilities() Capabilities {
	if p == Google {
		return Capabilities{RecentlyDeleted: true, Versions: true, ShareLinks: true}
	}
	return Capabilities{RecentlyDeleted: true}
}

// Provider returns which cloud this backend talks to.
func (b *Backend) Provider() Provider {
	switch {
	case b.R2 != nil:
		return Cloudflare
	case b.B2Bucket != "":
		return Backblaze
	case b.DropboxAppKey != "":
		return Dropbox
	}
	return Google
}

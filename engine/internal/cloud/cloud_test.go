package cloud

import (
	"reflect"
	"strings"
	"testing"
)

// Sealdrive asks only for app-only access: files it made, and its hidden
// app folder. Both are non-sensitive scopes, so the Google client needs only
// basic verification. Full Drive access must never be added.
func TestScopesAreAppOnly(t *testing.T) {
	want := []string{
		"https://www.googleapis.com/auth/drive.file",
		"https://www.googleapis.com/auth/drive.appdata",
	}
	if !reflect.DeepEqual(Scopes, want) {
		t.Fatalf("Scopes = %v, want %v", Scopes, want)
	}
	for _, s := range Scopes {
		if strings.HasSuffix(s, "/auth/drive") || strings.Contains(s, "drive.readonly") || strings.Contains(s, "drive.metadata") {
			t.Fatalf("restricted scope requested: %s", s)
		}
	}
}

func TestMissingScopes(t *testing.T) {
	both := strings.Join(Scopes, " ")
	if m := MissingScopes(both + " openid"); len(m) != 0 {
		t.Fatalf("both granted, got missing %v", m)
	}
	if m := MissingScopes("https://www.googleapis.com/auth/drive.appdata"); len(m) != 1 || m[0] != Scopes[0] {
		t.Fatalf("drive.file left out, got %v", m)
	}
	if m := MissingScopes(""); len(m) != 2 {
		t.Fatalf("nothing granted, got %v", m)
	}
}

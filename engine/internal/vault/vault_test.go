package vault

import (
	"encoding/base64"
	"strings"
	"testing"
)

func TestRecoveryKeyFormat(t *testing.T) {
	r := NewRecoveryKey()
	s := r.String()
	groups := strings.Split(s, "-")
	if len(groups) != 8 {
		t.Fatalf("want 8 groups, got %q", s)
	}
	for _, g := range groups {
		if len(g) != 4 {
			t.Fatalf("group %q is not 4 chars", g)
		}
	}
	for _, typed := range []string{s, strings.ToLower(s), strings.ReplaceAll(s, "-", ""), strings.ReplaceAll(s, "-", " ")} {
		got, err := ParseRecoveryKey(typed)
		if err != nil || got != r {
			t.Fatalf("parse %q: %v", typed, err)
		}
	}
}

func TestRecoveryKeyLookalikes(t *testing.T) {
	var r RecoveryKey // all zero -> "0000-..."
	s := r.String()
	if !strings.HasPrefix(s, "0000-") {
		t.Fatalf("zero key = %q", s)
	}
	got, err := ParseRecoveryKey(strings.ReplaceAll(s, "0", "o"))
	if err != nil || got != r {
		t.Fatalf("O should read as 0: %v", err)
	}
	if _, err := ParseRecoveryKey(strings.Repeat("U", 32)); err != ErrBadRecoveryKey {
		t.Fatalf("U must be rejected, got %v", err)
	}
	if _, err := ParseRecoveryKey("ABCD"); err != ErrBadRecoveryKey {
		t.Fatalf("short key must be rejected, got %v", err)
	}
}

func TestSealRecover(t *testing.T) {
	m := NewMasterKey()
	r := NewRecoveryKey()
	f, err := New(m, r, "user-123", "correct horse battery")
	if err != nil {
		t.Fatal(err)
	}
	b, _ := base64.StdEncoding.DecodeString(f.SealedMasterKey)
	if len(b) != 61 {
		t.Fatalf("sealed key is %d bytes", len(b))
	}
	raw, _ := f.Marshal()
	f2, err := Unmarshal(raw)
	if err != nil {
		t.Fatal(err)
	}
	got, err := f2.Recover(r)
	if err != nil || got != m {
		t.Fatalf("recover: %v", err)
	}
	if err := f2.Check(m); err != nil {
		t.Fatal(err)
	}
	if err := f2.Check(NewMasterKey()); err != ErrWrongMasterKey {
		t.Fatalf("wrong key passed check: %v", err)
	}
	if _, err := f2.Recover(NewRecoveryKey()); err != ErrWrongRecoveryKey {
		t.Fatalf("wrong recovery key: %v", err)
	}
	// The user id is part of the key derivation.
	f2.UserID = "someone-else"
	if _, err := f2.Recover(r); err != ErrWrongRecoveryKey {
		t.Fatalf("other user id should fail: %v", err)
	}
}

func TestReseal(t *testing.T) {
	m := NewMasterKey()
	r1, r2 := NewRecoveryKey(), NewRecoveryKey()
	f, _ := New(m, r1, "u", "correct horse battery")
	if err := f.Reseal(m, r2); err != nil {
		t.Fatal(err)
	}
	if _, err := f.Recover(r1); err == nil {
		t.Fatal("old recovery key still works")
	}
	if got, err := f.Recover(r2); err != nil || got != m {
		t.Fatal("new recovery key failed")
	}
}

func TestCryptSecretsStable(t *testing.T) {
	m, _ := ParseMasterKey(base64.StdEncoding.EncodeToString(make([]byte, 32)))
	p1, s1 := m.CryptSecrets()
	p2, s2 := m.CryptSecrets()
	if p1 != p2 || s1 != s2 || p1 == s1 {
		t.Fatal("crypt secrets must be stable and distinct")
	}
	// Golden values: changing the derivation would lock people out of their files.
	if p1 != "iUkquW9viNF_LRe1Cphe6eiY58c5M4hQ9r3PE4E8QnE" {
		t.Fatalf("password derivation changed: %s", p1)
	}
}

func init() {
	// Keep tests fast; real vaults use DefaultKDF.
	DefaultKDF = KDFParams{Time: 1, Memory: 8 * 1024, Threads: 1}
}

func TestPassword(t *testing.T) {
	m := NewMasterKey()
	r := NewRecoveryKey()
	if _, err := New(m, r, "u", "short"); err != ErrWeakPassword {
		t.Fatalf("short password allowed: %v", err)
	}
	f, err := New(m, r, "u", "correct horse battery")
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := f.Marshal()
	f, _ = Unmarshal(raw)
	got, err := f.Unlock("correct horse battery")
	if err != nil || got != m {
		t.Fatalf("unlock: %v", err)
	}
	if _, err := f.Unlock("wrong horse battery"); err != ErrWrongPassword {
		t.Fatalf("wrong password: %v", err)
	}
	if err := f.ChangePassword(m, "a brand new password"); err != nil {
		t.Fatal(err)
	}
	if _, err := f.Unlock("correct horse battery"); err != ErrWrongPassword {
		t.Fatal("old password still works")
	}
	if got, err := f.Unlock("a brand new password"); err != nil || got != m {
		t.Fatalf("new password: %v", err)
	}
	// The recovery key still works after a password change.
	if got, err := f.Recover(r); err != nil || got != m {
		t.Fatalf("recovery after password change: %v", err)
	}
	// Tampering with the cost settings is caught.
	f.PasswordKDF.Memory *= 2
	if _, err := f.Unlock("a brand new password"); err != ErrWrongPassword {
		t.Fatalf("tampered settings: %v", err)
	}
}

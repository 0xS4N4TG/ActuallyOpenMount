// Package vault holds Sealdrive's key handling.
//
// Every account has one random 32-byte master key. It is made on the Mac,
// kept in the macOS Keychain and never leaves the Mac in the clear. A
// recovery key (32 characters, shown once) can unseal a copy of the master
// key that is stored, sealed, in the user's own Google Drive. All file
// encryption keys are derived from the master key.
package vault

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hkdf"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"strings"
	"time"
	"unicode"

	"github.com/trustelem/zxcvbn"
	"github.com/trustelem/zxcvbn/match"

	"golang.org/x/crypto/argon2"
)

// Sizes and labels. Changing any of these breaks existing vaults.
const (
	MasterKeySize   = 32
	recoveryBytes   = 20 // 160 bits -> 32 base32 characters
	sealedVersion   = 1
	sealedSize      = 1 + 12 + MasterKeySize + 16 // 61 bytes
	infoRecoveryKEK = "sealdrive recovery v1"
	infoKeyCheck    = "sealdrive key check v1"
	infoCryptPass   = "sealdrive rclone password v1"
	infoCryptSalt   = "sealdrive rclone salt v1"
	infoManifest    = "sealdrive manifest hmac v1"
	aadSealed       = "sealdrive sealed master key v1"
	FileName        = "vault.json"
)

var (
	// ErrBadRecoveryKey means the recovery key could not be read.
	ErrBadRecoveryKey = errors.New("that recovery key isn't in the right format")
	// ErrWrongRecoveryKey means the key was well formed but did not unseal the vault.
	ErrWrongRecoveryKey = errors.New("that recovery key doesn't match this drive")
	// ErrWrongMasterKey means a master key does not match the vault's key check.
	ErrWrongMasterKey = errors.New("the key on this Mac doesn't match this drive")
	// ErrWrongPassword means the password did not unseal the vault.
	ErrWrongPassword = errors.New("that password doesn't match this drive")
	// ErrWeakPassword means the password is too short to protect the key.
	ErrWeakPassword = errors.New("use a password of at least 12 characters")
	// ErrCommonPassword means the password is long enough but easy to guess.
	ErrCommonPassword = errors.New("that password is too easy to guess.")
)

// MinPasswordLength is the shortest password Sealdrive accepts. Anyone who
// controls the Google account can copy vault.json and guess offline, so
// the floor is higher than a typical sign-in password.
const MinPasswordLength = 12

// MinGuessesLog10 is how many guesses (as a power of ten) a password must
// take by zxcvbn's estimate: 10^10, zxcvbn's top score. Anyone who controls
// the Google account can copy vault.json and guess offline, so the bar is
// higher than for a sign-in password.
const MinGuessesLog10 = 10

// maxScored is how much of a password is scored. zxcvbn gets slow on very
// long input, and the start of a password shows its patterns.
const maxScored = 72

// baseInputs are words zxcvbn should treat as known to an attacker.
var baseInputs = []string{"sealdrive", "google", "drive", "gmail", "openmount", "mount", "encrypt", "vault"}

// Strength is how hard a password is to guess.
type Strength struct {
	Score   int     `json:"score"` // 0 (weakest) to 4, as zxcvbn scores it
	Log10   float64 `json:"log10"` // estimated guesses, as a power of ten
	OK      bool    `json:"ok"`
	Warning string  `json:"warning,omitempty"`
}

// PasswordStrength estimates a password with zxcvbn. userInputs are words
// an attacker would try first, such as the person's name and email.
func PasswordStrength(password string, userInputs ...string) Strength {
	r := []rune(password)
	scored := password
	if len(r) > maxScored {
		scored = string(r[:maxScored])
	}
	inputs := append([]string{}, baseInputs...)
	for _, in := range userInputs {
		in = strings.ToLower(strings.TrimSpace(in))
		if in == "" {
			continue
		}
		inputs = append(inputs, in)
		// "sanat.kumar@gmail.com" -> "sanat.kumar", "sanat", "kumar"
		local, _, _ := strings.Cut(in, "@")
		inputs = append(inputs, local)
		inputs = append(inputs, strings.FieldsFunc(local, func(c rune) bool { return !unicode.IsLetter(c) && !unicode.IsDigit(c) })...)
	}
	res := zxcvbn.PasswordStrength(scored, inputs)
	st := Strength{Score: res.Score}
	if res.Guesses > 0 {
		st.Log10 = math.Round(math.Log10(res.Guesses)*10) / 10
	}
	switch {
	case len(r) < MinPasswordLength:
		st.Warning = fmt.Sprintf("Use at least %d characters.", MinPasswordLength)
	case st.Log10 < MinGuessesLog10:
		st.Warning = weakness(res.Sequence)
	default:
		st.OK = true
	}
	return st
}

// weakness names the pattern that makes a password easy to guess.
func weakness(seq []*match.Match) string {
	for _, m := range seq {
		switch m.Pattern {
		case "dictionary":
			switch {
			case m.DictionaryName == "user_inputs":
				return "Leave out your name, your email and the app's name."
			case m.DictionaryName == "passwords":
				return "Part of this is a very common password."
			case m.L33t:
				return "Swapping letters for symbols (like @ for a) doesn't help much."
			case strings.HasSuffix(m.DictionaryName, "names"):
				return "Names are easy to guess, add more unrelated words."
			}
		case "spatial":
			return "Rows of keys like qwerty are easy to guess."
		case "repeat":
			return "Repeated letters or words are easy to guess."
		case "sequence":
			return "Runs like abc or 1234 are easy to guess."
		case "date", "regex":
			return "Dates and years are easy to guess."
		}
	}
	return "Make it longer: a few unrelated words work well."
}

// CheckPassword reports whether a password is strong enough to seal the key.
func CheckPassword(password string, userInputs ...string) error {
	if len([]rune(password)) < MinPasswordLength {
		return ErrWeakPassword
	}
	if st := PasswordStrength(password, userInputs...); !st.OK {
		return fmt.Errorf("%w %s", ErrCommonPassword, st.Warning)
	}
	return nil
}

// Argon2id settings for the password-sealed key. They are stored with the
// sealed key so they can be raised later without breaking old vaults.
type KDFParams struct {
	Time    uint32 `json:"t"`
	Memory  uint32 `json:"m"` // KiB
	Threads uint8  `json:"p"`
	Salt    string `json:"salt"` // base64, 16 bytes
}

// DefaultKDF costs about half a second on a recent Mac.
var DefaultKDF = KDFParams{Time: 3, Memory: 256 * 1024, Threads: 4}

const (
	infoPasswordAAD = "sealdrive password sealed master key v1"
)

// Upper limits for settings read from Drive, so a damaged or crafted
// vault.json can't make unlocking hang or run the Mac out of memory.
const (
	maxKDFTime    = 10
	maxKDFMemory  = 2 * 1024 * 1024 // KiB = 2 GiB
	maxKDFThreads = 16
)

func (p KDFParams) valid() bool {
	salt, err := base64.StdEncoding.DecodeString(p.Salt)
	return err == nil && len(salt) >= 16 && len(salt) <= 64 &&
		p.Time >= 1 && p.Time <= maxKDFTime &&
		p.Memory >= 8*1024 && p.Memory <= maxKDFMemory &&
		p.Threads >= 1 && p.Threads <= maxKDFThreads
}

func (p KDFParams) key(password string) ([]byte, error) {
	salt, err := base64.StdEncoding.DecodeString(p.Salt)
	if err != nil || !p.valid() {
		return nil, errors.New("vault.json has bad password settings")
	}
	return argon2.IDKey([]byte(password), salt, p.Time, p.Memory, p.Threads, 32), nil
}

// MasterKey is the account's root secret.
type MasterKey [MasterKeySize]byte

// NewMasterKey makes a fresh random master key.
func NewMasterKey() (k MasterKey) {
	if _, err := rand.Read(k[:]); err != nil {
		panic(err) // crypto/rand never fails on supported systems
	}
	return k
}

// ParseMasterKey reads a base64 master key.
func ParseMasterKey(s string) (k MasterKey, err error) {
	b, err := base64.StdEncoding.DecodeString(strings.TrimSpace(s))
	if err != nil || len(b) != MasterKeySize {
		return k, errors.New("master key must be 32 bytes of base64")
	}
	copy(k[:], b)
	return k, nil
}

// String returns the key as base64 (for the Keychain).
func (k MasterKey) String() string { return base64.StdEncoding.EncodeToString(k[:]) }

func (k MasterKey) derive(info string, n int) []byte {
	out, err := hkdf.Key(sha256.New, k[:], nil, info, n)
	if err != nil {
		panic(err)
	}
	return out
}

// KeyCheck is a short value that shows whether a master key belongs to a
// vault without revealing anything about the key.
func (k MasterKey) KeyCheck() string {
	mac := hmac.New(sha256.New, k.derive(infoKeyCheck, 32))
	mac.Write([]byte("sealdrive"))
	return hex.EncodeToString(mac.Sum(nil)[:16])
}

// CryptSecrets returns the password and salt handed to rclone's crypt
// backend. Both are 256-bit values derived from the master key.
func (k MasterKey) CryptSecrets() (password, salt string) {
	enc := base64.RawURLEncoding
	return enc.EncodeToString(k.derive(infoCryptPass, 32)), enc.EncodeToString(k.derive(infoCryptSalt, 32))
}

// ManifestKey signs the list of files kept in Drive (package integrity).
func (k MasterKey) ManifestKey() []byte { return k.derive(infoManifest, 32) }

// RecoveryKey is the human-readable backup of the master key's sealing key.
type RecoveryKey [recoveryBytes]byte

// NewRecoveryKey makes a fresh random recovery key.
func NewRecoveryKey() (r RecoveryKey) {
	if _, err := rand.Read(r[:]); err != nil {
		panic(err)
	}
	return r
}

// Crockford base32 alphabet: no I, L, O or U.
const crockford = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

// String formats the key as 8 groups of 4 characters.
func (r RecoveryKey) String() string {
	var bits uint64
	var nbits uint
	var sb strings.Builder
	n := 0
	for _, b := range r {
		bits = bits<<8 | uint64(b)
		nbits += 8
		for nbits >= 5 {
			nbits -= 5
			if n > 0 && n%4 == 0 {
				sb.WriteByte('-')
			}
			sb.WriteByte(crockford[(bits>>nbits)&31])
			n++
		}
	}
	return sb.String()
}

// ParseRecoveryKey reads a recovery key the way people type it: any case,
// dashes and spaces optional, O read as 0 and I or L read as 1.
func ParseRecoveryKey(s string) (r RecoveryKey, err error) {
	var bits uint64
	var nbits uint
	i := 0
	count := 0
	for _, c := range strings.ToUpper(s) {
		switch c {
		case '-', ' ', '\t', '\n', '\r':
			continue
		case 'O':
			c = '0'
		case 'I', 'L':
			c = '1'
		}
		v := strings.IndexRune(crockford, c)
		if v < 0 {
			return r, ErrBadRecoveryKey
		}
		count++
		if count > 32 {
			return r, ErrBadRecoveryKey
		}
		bits = bits<<5 | uint64(v)
		nbits += 5
		for nbits >= 8 {
			nbits -= 8
			r[i] = byte(bits >> nbits)
			i++
		}
	}
	if count != 32 {
		return r, ErrBadRecoveryKey
	}
	return r, nil
}

func (r RecoveryKey) kek(userID string) []byte {
	out, err := hkdf.Key(sha256.New, r[:], []byte(userID), infoRecoveryKEK, 32)
	if err != nil {
		panic(err)
	}
	return out
}

// File is what is stored in the user's Drive as vault.json. Nothing in it
// is secret without the recovery key.
type File struct {
	Version         int       `json:"version"`
	VaultID         string    `json:"vaultId"`
	UserID          string    `json:"userId"`
	CreatedAt       time.Time `json:"createdAt"`
	SealedMasterKey string    `json:"sealedMasterKey"`         // base64, 61 bytes, opened by the recovery key
	PasswordSealed  string    `json:"passwordSealedMasterKey"` // base64, 61 bytes, opened by the password
	PasswordKDF     KDFParams `json:"passwordKdf"`
	KeyCheck        string    `json:"keyCheck"`
	Cipher          string    `json:"cipher"` // describes the file format
}

// CipherDescription names the on-disk format so a future version can
// migrate.
const CipherDescription = "rclone-crypt-v1 (XSalsa20-Poly1305, 64 KiB blocks, EME filenames)"

func seal(master MasterKey, rec RecoveryKey, userID string) ([]byte, error) {
	return sealWith(master, rec.kek(userID), aadSealed)
}

func sealWith(master MasterKey, kek []byte, aad string) ([]byte, error) {
	block, err := aes.NewCipher(kek)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	out := make([]byte, 1+gcm.NonceSize(), sealedSize)
	out[0] = sealedVersion
	if _, err := rand.Read(out[1:]); err != nil {
		return nil, err
	}
	out = gcm.Seal(out, out[1:], master[:], []byte(aad))
	if len(out) != sealedSize {
		return nil, fmt.Errorf("sealed key is %d bytes, want %d", len(out), sealedSize)
	}
	return out, nil
}

// New makes a vault file for a brand new master key, sealed twice: once
// with the user's password (so a new Mac can open it after Google sign-in)
// and once with the recovery key (for a forgotten password).
func New(master MasterKey, rec RecoveryKey, userID, password string) (*File, error) {
	if userID == "" {
		return nil, errors.New("vault needs the account's user id")
	}
	if len([]rune(password)) < MinPasswordLength {
		return nil, ErrWeakPassword
	}
	sealed, err := seal(master, rec, userID)
	if err != nil {
		return nil, err
	}
	var id [16]byte
	if _, err := rand.Read(id[:]); err != nil {
		return nil, err
	}
	f := &File{
		Version:         1,
		VaultID:         hex.EncodeToString(id[:]),
		UserID:          userID,
		CreatedAt:       time.Now().UTC().Truncate(time.Second),
		SealedMasterKey: base64.StdEncoding.EncodeToString(sealed),
		KeyCheck:        master.KeyCheck(),
		Cipher:          CipherDescription,
	}
	if err := f.setPassword(master, password, chooseKDF()); err != nil {
		return nil, err
	}
	return f, nil
}

func (f *File) passwordAAD() []byte {
	b := []byte(infoPasswordAAD + "|" + f.VaultID + "|")
	return binary.BigEndian.AppendUint32(b, f.PasswordKDF.Memory)
}

// KDFTarget is about how long unlocking should take on the Mac that sets
// the password. Setup measures Argon2id there and raises the cost until it
// takes that long. 0 skips the measurement and uses DefaultKDF (tests).
var KDFTarget = time.Second

// TuneKDF measures Argon2id on this machine and returns settings that take
// about target, never weaker than floor and within the limits every Mac
// accepts. More memory is tried first, since it slows guessing hardware
// most; then passes are added until the target is reached.
func TuneKDF(target time.Duration, floor KDFParams) KDFParams {
	p := floor
	p.Salt = ""
	measure := func(q KDFParams) time.Duration {
		q.Time = 1
		q.Salt = base64.StdEncoding.EncodeToString(make([]byte, 16))
		start := time.Now()
		if _, err := q.key("benchmark password"); err != nil {
			return 0
		}
		return time.Since(start)
	}
	// 512 MiB when one pass is quick enough here; slower or smaller Macs
	// that unlock later also have to run it.
	big := p
	big.Memory = max(p.Memory, 512*1024)
	per := measure(big)
	if per > 0 && per*4 <= target {
		p.Memory = big.Memory
	} else {
		per = measure(p)
	}
	if per <= 0 {
		return floor
	}
	passes := uint32(target / per)
	p.Time = min(max(passes, floor.Time), 8)
	if !p.withSalt().valid() {
		return floor
	}
	return p
}

func (p KDFParams) withSalt() KDFParams {
	p.Salt = base64.StdEncoding.EncodeToString(make([]byte, 16))
	return p
}

func chooseKDF() KDFParams {
	if KDFTarget <= 0 {
		return DefaultKDF
	}
	return TuneKDF(KDFTarget, DefaultKDF)
}

func (f *File) setPassword(master MasterKey, password string, params KDFParams) error {
	if err := CheckPassword(password); err != nil {
		return err
	}
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return err
	}
	params.Salt = base64.StdEncoding.EncodeToString(salt)
	kek, err := params.key(password)
	if err != nil {
		return err
	}
	f.PasswordKDF = params
	sealed, err := sealWith(master, kek, string(f.passwordAAD()))
	if err != nil {
		return err
	}
	f.PasswordSealed = base64.StdEncoding.EncodeToString(sealed)
	return nil
}

// ChangePassword re-seals the master key with a new password.
func (f *File) ChangePassword(master MasterKey, newPassword string) error {
	if err := f.Check(master); err != nil {
		return err
	}
	return f.setPassword(master, newPassword, chooseKDF())
}

// Unlock opens the master key with the user's password.
func (f *File) Unlock(password string) (MasterKey, error) {
	var master MasterKey
	if f.PasswordSealed == "" {
		return master, errors.New("this drive has no password set; use the recovery key")
	}
	kek, err := f.PasswordKDF.key(password)
	if err != nil {
		return master, err
	}
	master, err = openWith(f.PasswordSealed, kek, string(f.passwordAAD()))
	if err != nil {
		return master, ErrWrongPassword
	}
	if err := f.Check(master); err != nil {
		return master, ErrWrongPassword
	}
	return master, nil
}

func openWith(sealedB64 string, kek []byte, aad string) (MasterKey, error) {
	var master MasterKey
	sealed, err := base64.StdEncoding.DecodeString(sealedB64)
	if err != nil || len(sealed) != sealedSize || sealed[0] != sealedVersion {
		return master, errors.New("vault.json is damaged")
	}
	block, err := aes.NewCipher(kek)
	if err != nil {
		return master, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return master, err
	}
	plain, err := gcm.Open(nil, sealed[1:1+gcm.NonceSize()], sealed[1+gcm.NonceSize():], []byte(aad))
	if err != nil {
		return master, err
	}
	copy(master[:], plain)
	return master, nil
}

// Reseal replaces the recovery key, keeping the same master key and vault id.
func (f *File) Reseal(master MasterKey, rec RecoveryKey) error {
	if err := f.Check(master); err != nil {
		return err
	}
	sealed, err := seal(master, rec, f.UserID)
	if err != nil {
		return err
	}
	f.SealedMasterKey = base64.StdEncoding.EncodeToString(sealed)
	return nil
}

// Check reports whether master belongs to this vault.
func (f *File) Check(master MasterKey) error {
	if subtle.ConstantTimeCompare([]byte(master.KeyCheck()), []byte(f.KeyCheck)) != 1 {
		return ErrWrongMasterKey
	}
	return nil
}

// Recover unseals the master key with a recovery key.
func (f *File) Recover(rec RecoveryKey) (MasterKey, error) {
	master, err := openWith(f.SealedMasterKey, rec.kek(f.UserID), aadSealed)
	if err != nil {
		if err.Error() == "vault.json is damaged" {
			return master, err
		}
		return master, ErrWrongRecoveryKey
	}
	if err := f.Check(master); err != nil {
		return master, ErrWrongRecoveryKey
	}
	return master, nil
}

// Marshal encodes the vault file.
func (f *File) Marshal() ([]byte, error) { return json.MarshalIndent(f, "", "  ") }

// Unmarshal decodes a vault file.
func Unmarshal(b []byte) (*File, error) {
	var f File
	if err := json.Unmarshal(b, &f); err != nil {
		return nil, fmt.Errorf("vault.json is damaged: %w", err)
	}
	if f.Version != 1 {
		return nil, fmt.Errorf("vault.json version %d needs a newer Sealdrive", f.Version)
	}
	sealedOK := func(s string) bool {
		b, err := base64.StdEncoding.DecodeString(s)
		return err == nil && len(b) == sealedSize
	}
	if !sealedOK(f.SealedMasterKey) || (f.PasswordSealed != "" && !sealedOK(f.PasswordSealed)) {
		return nil, errors.New("vault.json is damaged: a sealed key has the wrong size")
	}
	if f.PasswordSealed != "" && !f.PasswordKDF.valid() {
		return nil, errors.New("vault.json is damaged: bad password settings")
	}
	if f.VaultID == "" || len(f.VaultID) > 64 {
		return nil, errors.New("vault.json is damaged: bad vault id")
	}
	return &f, nil
}

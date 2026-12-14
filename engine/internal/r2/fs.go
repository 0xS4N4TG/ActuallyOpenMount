package r2

import (
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path"
	"strings"
	"time"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/hash"
)

// Directory markers let Finder keep empty folders in an object store.
const directoryMarker = ".lockling-dir"

type filesystem struct {
	client   *Client
	endpoint string
	name     string
	root     string
	features *fs.Features
}

func (c *Client) Fs(account, bucket, name, root string) fs.Fs {
	f := &filesystem{
		client: c, endpoint: "/accounts/" + account + "/r2/buckets/" + bucket + "/objects",
		name: name, root: root,
	}
	f.features = (&fs.Features{CanHaveEmptyDirectories: true}).Fill(context.Background(), f)
	return f
}

func (f *filesystem) Name() string             { return f.name }
func (f *filesystem) Root() string             { return f.root }
func (f *filesystem) String() string           { return "Cloudflare R2: " + f.root }
func (f *filesystem) Precision() time.Duration { return fs.ModTimeNotSupported }
func (f *filesystem) Hashes() hash.Set         { return hash.Set(hash.MD5) }
func (f *filesystem) Features() *fs.Features   { return f.features }

type objectInfo struct {
	Key      string    `json:"key"`
	ETag     string    `json:"etag"`
	Size     int64     `json:"size"`
	Modified time.Time `json:"last_modified"`
}

func (f *filesystem) list(ctx context.Context, query url.Values, visit func(response[[]objectInfo])) error {
	for {
		res, err := f.client.request(ctx, http.MethodGet, f.endpoint+"?"+query.Encode(), nil, 0, nil)
		if err != nil {
			return err
		}
		out, err := readJSON[[]objectInfo](res)
		if err != nil {
			return err
		}
		visit(out)
		if !out.Info.Truncated {
			return nil
		}
		if out.Info.Cursor == "" || out.Info.Cursor == query.Get("cursor") {
			return errors.New("Cloudflare R2 returned an invalid listing cursor")
		}
		query.Set("cursor", out.Info.Cursor)
	}
}

func (f *filesystem) List(ctx context.Context, dir string) (fs.DirEntries, error) {
	prefix := path.Join(f.root, dir) + "/"
	var entries fs.DirEntries
	dirs := make(map[string]bool)
	exists := dir == ""
	err := f.list(ctx, url.Values{"prefix": {prefix}, "delimiter": {"/"}}, func(out response[[]objectInfo]) {
		for _, key := range out.Info.Delimited {
			name, ok := strings.CutPrefix(strings.TrimSuffix(key, "/"), prefix)
			if ok && name != "" && !strings.Contains(name, "/") && !dirs[name] {
				dirs[name] = true
				entries = append(entries, fs.NewDir(path.Join(dir, name), time.Time{}))
				exists = true
			}
		}
		for _, item := range out.Result {
			name, ok := strings.CutPrefix(item.Key, prefix)
			if !ok || name == "" || strings.Contains(name, "/") {
				continue
			}
			exists = true
			if name != directoryMarker {
				entries = append(entries, &object{f: f, remote: path.Join(dir, name), info: item})
			}
		}
	})
	if err == nil && !exists {
		err = fs.ErrorDirNotFound
	}
	return entries, err
}

func (f *filesystem) NewObject(ctx context.Context, remote string) (fs.Object, error) {
	key := path.Join(f.root, remote)
	res, err := f.client.request(ctx, http.MethodGet, f.endpoint+"?"+url.Values{
		"prefix": {key}, "per_page": {"1"},
	}.Encode(), nil, 0, nil)
	if err != nil {
		return nil, err
	}
	out, err := readJSON[[]objectInfo](res)
	if err != nil {
		return nil, err
	}
	if len(out.Result) == 0 || out.Result[0].Key != key {
		return nil, fs.ErrorObjectNotFound
	}
	return &object{f: f, remote: remote, info: out.Result[0]}, nil
}

func (f *filesystem) objectURL(remote string) string {
	// Cloudflare expects path separators literally, with reserved key bytes escaped.
	key := url.URL{Path: "/" + path.Join(f.root, remote)}
	return f.endpoint + key.EscapedPath()
}

func (f *filesystem) Put(ctx context.Context, in io.Reader, src fs.ObjectInfo, options ...fs.OpenOption) (fs.Object, error) {
	o := &object{f: f, remote: src.Remote()}
	if err := o.Update(ctx, in, src, options...); err != nil {
		return nil, err
	}
	return o, nil
}

func (f *filesystem) Mkdir(ctx context.Context, dir string) error {
	res, err := f.upload(ctx, path.Join(dir, directoryMarker), strings.NewReader(""), 0)
	if err != nil {
		return err
	}
	_, err = readJSON[jsonUpload](res)
	return err
}

func (f *filesystem) Rmdir(ctx context.Context, dir string) error {
	entries, err := f.List(ctx, dir)
	if err != nil {
		return err
	}
	if len(entries) != 0 {
		return fs.ErrorDirectoryNotEmpty
	}
	err = f.remove(ctx, path.Join(dir, directoryMarker))
	if errors.Is(err, fs.ErrorObjectNotFound) {
		return nil
	}
	return err
}

func (f *filesystem) upload(ctx context.Context, remote string, in io.Reader, size int64) (*http.Response, error) {
	if size < 0 || size > MaxObjectSize {
		return nil, ErrObjectTooLarge
	}
	return f.client.request(ctx, http.MethodPut, f.objectURL(remote), in, size,
		http.Header{"Content-Type": {"application/octet-stream"}})
}

func (f *filesystem) remove(ctx context.Context, remote string) error {
	res, err := f.client.request(ctx, http.MethodDelete, f.objectURL(remote), nil, 0, nil)
	if err != nil {
		return objectError(err)
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusNoContent {
		return nil
	}
	_, err = readJSON[any](res)
	return err
}

func objectError(err error) error {
	var failure *apiError
	if errors.As(err, &failure) && failure.status == http.StatusNotFound {
		return fs.ErrorObjectNotFound
	}
	return err
}

type object struct {
	f      *filesystem
	remote string
	info   objectInfo
}

func (o *object) Remote() string                              { return o.remote }
func (o *object) String() string                              { return o.remote }
func (o *object) Fs() fs.Info                                 { return o.f }
func (o *object) Size() int64                                 { return o.info.Size }
func (o *object) ModTime(context.Context) time.Time           { return o.info.Modified }
func (o *object) Storable() bool                              { return true }
func (o *object) SetModTime(context.Context, time.Time) error { return fs.ErrorCantSetModTime }

func (o *object) Hash(_ context.Context, typ hash.Type) (string, error) {
	if typ != hash.MD5 {
		return "", hash.ErrUnsupported
	}
	sum, err := hex.DecodeString(o.info.ETag)
	if err != nil || len(sum) != 16 {
		return "", nil
	}
	return strings.ToLower(o.info.ETag), nil
}

func (o *object) Open(ctx context.Context, options ...fs.OpenOption) (io.ReadCloser, error) {
	options = append([]fs.OpenOption(nil), options...)
	fs.FixRangeOption(options, o.Size())
	headers := make(http.Header)
	var start int64
	limit := int64(-1)
	for _, option := range options {
		if key, value := option.Header(); key != "" {
			headers.Set(key, value)
		}
		if r, ok := option.(*fs.RangeOption); ok {
			start, limit = r.Decode(o.Size())
		}
	}
	if limit == 0 || (o.Size() > 0 && start >= o.Size()) {
		return io.NopCloser(strings.NewReader("")), nil
	}
	res, err := o.f.client.request(ctx, http.MethodGet, o.f.objectURL(o.remote), nil, 0, headers)
	if err != nil {
		return nil, objectError(err)
	}
	// The REST API may send the full object even when asked for a range.
	if res.StatusCode == http.StatusOK && start != 0 {
		if _, err := io.CopyN(io.Discard, res.Body, start); err != nil {
			res.Body.Close()
			return nil, err
		}
	}
	if res.StatusCode == http.StatusPartialContent &&
		!strings.HasPrefix(res.Header.Get("Content-Range"), fmt.Sprintf("bytes %d-", start)) {
		res.Body.Close()
		return nil, errors.New("Cloudflare R2 returned the wrong byte range")
	}
	if limit < 0 {
		return res.Body, nil
	}
	return struct {
		io.Reader
		io.Closer
	}{io.LimitReader(res.Body, limit), res.Body}, nil
}

type jsonUpload struct {
	ETag     string    `json:"etag"`
	Uploaded time.Time `json:"uploaded"`
}

func (o *object) Update(ctx context.Context, in io.Reader, src fs.ObjectInfo, _ ...fs.OpenOption) error {
	res, err := o.f.upload(ctx, o.remote, in, src.Size())
	if err != nil {
		return err
	}
	out, err := readJSON[jsonUpload](res)
	if err != nil {
		return err
	}
	o.info = objectInfo{Size: src.Size(), ETag: out.Result.ETag, Modified: out.Result.Uploaded}
	return nil
}

func (o *object) Remove(ctx context.Context) error { return o.f.remove(ctx, o.remote) }

var _ fs.Fs = (*filesystem)(nil)
var _ fs.Object = (*object)(nil)

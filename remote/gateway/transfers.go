package main

import (
	"bytes"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

var titleTag = regexp.MustCompile("(?is)<title[^>]*>.*?</title>")
var iconTag = regexp.MustCompile("(?i)<link[^>]*rel=[\"'](?:shortcut )?(?:apple-touch-)?icon[\"'][^>]*>")

func brandHTML(b []byte) []byte {
	b = titleTag.ReplaceAllLiteral(b, []byte("<title>CǐD · Claude-in-Docker</title>"))
	b = iconTag.ReplaceAllLiteral(b, nil)
	return bytes.Replace(b, []byte("<head>"), []byte("<head><meta name=\"google\" content=\"notranslate\"><link rel=\"icon\" type=\"image/png\" href=\"/cid-icon.png\"><script src=\"/cid/frontend.js\"></script><script src=\"/cid-sidebar.js\"></script>"), 1)
}

type downloadPass struct {
	target string
	expiry time.Time
}

func isTransferPath(p string) bool {
	return strings.HasPrefix(p, "/api/files/") || p == "/api/file-manager/zip"
}
func cleanFilePath(path string) bool {
	if path == "" || len(path) > 4096 || !utf8.ValidString(path) || strings.ContainsAny(path, "\\\x00\r\n") {
		return false
	}
	for _, part := range strings.Split(path, "/") {
		if part == "" || part == "." || part == ".." || len(part) > 255 {
			return false
		}
	}
	return true
}
func downloadName(u *url.URL) string {
	if u == nil || u.IsAbs() || u.Host != "" || u.User != nil || u.Fragment != "" || !isTransferPath(u.Path) {
		return ""
	}
	q, err := url.ParseQuery(u.RawQuery)
	if err != nil {
		return ""
	}
	if u.Path == "/api/file-manager/zip" {
		if len(q) != 1 || len(q["path"]) != 1 || !cleanFilePath(q.Get("path")) {
			return ""
		}
	} else if len(q) != 0 || !cleanFilePath(strings.TrimPrefix(u.Path, "/api/files/")) {
		return ""
	}
	return u.EscapedPath() + "?" + q.Encode()
}
func (s *session) issueDownload(target string) (string, int) {
	if len(target) > 12288 {
		return "", 400
	}
	u, err := url.ParseRequestURI(target)
	if err != nil {
		return "", 400
	}
	name := downloadName(u)
	if name == "" {
		return "", 400
	}
	now := time.Now()
	for k, v := range s.downloads {
		if !now.Before(v.expiry) {
			delete(s.downloads, k)
		}
	}
	if len(s.downloads) >= 16 {
		return "", 429
	}
	key := randomKey()
	s.downloads[key] = downloadPass{name, now.Add(30 * time.Second)}
	return key, 200
}
func (s *session) redeemDownload(u *url.URL) bool {
	q, err := url.ParseQuery(u.RawQuery)
	if err != nil || len(q["cid_dl"]) != 1 {
		return false
	}
	key := q.Get("cid_dl")
	pass, ok := s.downloads[key]
	delete(s.downloads, key)
	q.Del("cid_dl")
	u.RawQuery = q.Encode()
	return ok && time.Now().Before(pass.expiry) && downloadName(u) == pass.target
}
func validUpload(r *http.Request) bool {
	h := r.Header
	if len(h.Values("X-Upload-Path")) != 1 || h.Get("Content-Type") != "application/octet-stream" {
		return false
	}
	rel, err := url.PathUnescape(h.Get("X-Upload-Path"))
	if err != nil || !cleanFilePath(rel) {
		return false
	}
	if h.Get("X-Upload-Total") != "" {
		n, err := strconv.ParseInt(h.Get("X-Upload-Total"), 10, 64)
		if err != nil || n <= 0 || n > 4<<30 {
			return false
		}
	}
	return true
}

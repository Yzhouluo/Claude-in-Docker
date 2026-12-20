package main

import (
	"context"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

// No keyboard shortcuts or program control on this endpoint. It is available
// only inside the normal desktop authorization and origin checks.
func inputRequest(w http.ResponseWriter, r *http.Request) {
	if !strings.EqualFold(strings.TrimSpace(strings.Split(r.Header.Get("Content-Type"), ";")[0]), "text/plain") {
		w.WriteHeader(415)
		return
	}
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 8225))
	if err != nil || !validCommit(raw) {
		w.WriteHeader(400)
		return
	}
	// AF_UNIX datagrams preserve the entire commit or deliver nothing.
	// Do not retry if an acknowledgement goes missing.
	reply, err := imeExchange(r.Context(), raw)
	if err != nil {
		w.WriteHeader(503)
		return
	}
	if string(reply) == "-" {
		w.WriteHeader(409)
		return
	}
	if string(raw) == "?" && validFocus(reply) {
		w.Header().Set("Content-Type", "text/plain")
		w.Write(reply)
	} else if string(raw) != "?" && string(reply) == "+" {
		w.WriteHeader(204)
	} else {
		w.WriteHeader(502)
	}
}

func imeExchange(ctx context.Context, raw []byte) ([]byte, error) {
	const root = "/tmp/cid-runtime/"
	key := root + "reply-" + randomKey()
	c, e := net.DialUnix("unixgram", &net.UnixAddr{Name: key, Net: "unixgram"}, &net.UnixAddr{Name: root + "cid-ime.sock", Net: "unixgram"})
	if e != nil {
		return nil, e
	}
	defer os.Remove(key)
	defer c.Close()
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if e = c.SetDeadline(time.Now().Add(600 * time.Millisecond)); e != nil {
		return nil, e
	}
	if _, e = c.Write(raw); e != nil {
		return nil, e
	}
	buf := make([]byte, 64)
	n, e := c.Read(buf)
	return buf[:n], e
}

func validFocus(s []byte) bool {
	if len(s) != 32 {
		return false
	}
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

func validCommit(b []byte) bool {
	if string(b) == "?" {
		return true
	}
	if len(b) < 34 || len(b) > 8225 || b[32] != '\n' || !validFocus(b[:32]) || !utf8.Valid(b[33:]) {
		return false
	}
	for _, c := range string(b[33:]) {
		if unicode.IsControl(c) || c == '\u2028' || c == '\u2029' {
			return false
		}
	}
	return true
}

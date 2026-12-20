package main

import (
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"time"
)

// Only behind the existing origin + authenticated interactive session policy.
// Never forward HTTP headers, paths, credentials or a network address to GTK.
var clipboardSlots = make(chan struct{}, 3)

func clipboardRequest(w http.ResponseWriter, r *http.Request) {
	if r.ContentLength <= 0 || r.ContentLength > 850000 {
		w.WriteHeader(http.StatusRequestEntityTooLarge)
		return
	}
	select {
	case clipboardSlots <- struct{}{}:
		defer func() { <-clipboardSlots }()
	default:
		w.WriteHeader(429)
		return
	}
	b, err := io.ReadAll(io.LimitReader(r.Body, 850001))
	if err != nil || int64(len(b)) != r.ContentLength {
		w.WriteHeader(400)
		return
	}
	c, err := net.DialTimeout("unix", "/tmp/cid-runtime/clipboard.sock", 750*time.Millisecond)
	if err != nil {
		w.WriteHeader(503)
		return
	}
	defer c.Close()
	if err = c.SetDeadline(time.Now().Add(7 * time.Second)); err != nil {
		w.WriteHeader(503)
		return
	}
	if err = binary.Write(c, binary.BigEndian, uint32(len(b))); err != nil {
		w.WriteHeader(502)
		return
	}
	if _, err = c.Write(b); err != nil {
		w.WriteHeader(502)
		return
	}
	var n uint32
	if err = binary.Read(c, binary.BigEndian, &n); err != nil || n == 0 || n > 12<<20 {
		w.WriteHeader(502)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "private, no-store")
	w.WriteHeader(200)
	_, _ = io.CopyN(w, c, int64(n))
}

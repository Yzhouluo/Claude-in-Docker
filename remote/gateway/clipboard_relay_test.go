package main

import (
	"bytes"
	"context"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"strings"
	"testing"
	"time"
)

// Both gateway policies and the real proxy rewrite run in memory or on
// loopback. Never contact the production service or require an OTP seed.
func TestClipboardRelayBoundary(t *testing.T) {
	desktop, gateway := mock(false, time.Minute), mock(true, time.Minute)
	const content = "application/vnd.cid.clip+json"
	payload := []byte(`{"op":"put","part":"` + strings.Repeat("x", 365000) + `"}`)
	desktop.desktop = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Cookie") != "" || r.Header.Get("X-Cid-Bind") != "" ||
			r.Header.Get("X-Forwarded-For") != "" || r.Header.Get("Origin") != desktop.origin ||
			r.Header.Get("Content-Type") != content || r.Header.Get("Authorization") != "Bearer machine" {
			t.Error("unexpected cross-boundary headers")
		}
		body, err := io.ReadAll(r.Body)
		if err != nil || !bytes.Equal(body, payload) {
			t.Error("clipboard content changed in transit")
		}
		w.Header().Set("Set-Cookie", "demo=blocked")
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"kind":"ok"}`))
	})
	srv := httptest.NewServer(desktop)
	defer srv.Close()
	proxy := newProxy(true, "machine", "").(*httputil.ReverseProxy)
	tr := proxy.Transport.(*http.Transport)
	tr.DialContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "tcp", srv.Listener.Addr().String())
	}
	defer tr.CloseIdleConnections()
	gateway.upstream = proxy
	cookie, proof := doLogin(t, gateway)
	send := func(origin, token string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/api/cid-desktop", bytes.NewReader(payload))
		req.Host = gateway.host
		req.Header.Set("Content-Type", content)
		req.Header.Set("X-Cid-Bind", token)
		req.Header.Set("Origin", origin)
		req.AddCookie(cookie)
		w := httptest.NewRecorder()
		gateway.ServeHTTP(w, req)
		return w
	}
	verify(t, send(gateway.origin, proof), 409)
	gateway.cur.sockets = 1
	verify(t, send(gateway.origin, "missing"), 403)
	verify(t, send("https://example.org", proof), 403)
	resp := send(gateway.origin, proof)
	verify(t, resp, 200)
	if resp.Body.String() != `{"kind":"ok"}` || resp.Header().Get("Set-Cookie") != "" ||
		resp.Header().Get("Access-Control-Allow-Origin") != "" {
		t.Fatal("relay response policy")
	}
	sidebar := ask(gateway, "/cid-sidebar.js", "GET", gateway.origin, nil, cookie, nil)
	verify(t, sidebar, 200)
	if !strings.Contains(sidebar.Body.String(), "window.cid.clipboard=") || !strings.Contains(sidebar.Body.String(), "cid-clipboard") {
		t.Fatal("missing remote clipboard/controls")
	}
	verify(t, ask(gateway, "/cid/logout", "POST", gateway.origin, nil, cookie, map[string]string{"X-Cid-Bind": proof}), 204)
	verify(t, send(gateway.origin, proof), 401)
}

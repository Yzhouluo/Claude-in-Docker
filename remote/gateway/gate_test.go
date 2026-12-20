package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"github.com/pquerna/otp/totp"
	"net"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestLoopbackAuthority(t *testing.T) {
	for _, p := range []string{"13300", "20000", "48999"} {
		if loopbackAuthority(p) != "127.0.0.1:"+p {
			t.Fatal("valid port rejected")
		}
	}
	for _, p := range []string{"", "3000", "49000", "020000", "+20000", "0.0.0.0:20000"} {
		if loopbackAuthority(p) != "" {
			t.Fatal("invalid authority accepted")
		}
	}
}

func mock(secure bool, d time.Duration) *gate {
	g := &gate{remote: secure, host: "127.0.0.1:13300", origin: "http://127.0.0.1:13300", cookie: "cid", password: fingerprint("test-only"), backend: fingerprint("machine"), expires: d}
	if secure {
		g.host = "desktop.example.org:14443"
		g.origin = "https://" + g.host
		g.password = fingerprint("test-only")
		g.checkOTP = func(code string) bool { return code == "123456" }
	}
	g.upstream = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(202) })
	return g
}
func ask(g *gate, path, method, origin string, values url.Values, cookie *http.Cookie, headers map[string]string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, strings.NewReader(values.Encode()))
	r.Host = g.host
	r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	if origin != "" {
		r.Header.Set("Origin", origin)
	}
	if cookie != nil {
		r.AddCookie(cookie)
	}
	for k, v := range headers {
		r.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	g.ServeHTTP(w, r)
	return w
}
func verify(t *testing.T, w *httptest.ResponseRecorder, want int) {
	t.Helper()
	if w.Code != want {
		t.Fatalf("want status %d got %d", want, w.Code)
	}
}
func doLogin(t *testing.T, g *gate) (*http.Cookie, string) {
	t.Helper()
	w := ask(g, "/cid/auth", "POST", g.origin, url.Values{"password": {"test-only"}, "otp": {"123456"}, "replace": {"yes"}}, nil, nil)
	verify(t, w, 200)
	c := w.Result().Cookies()[0]
	if !c.HttpOnly || c.Secure != g.remote || c.SameSite != http.SameSiteStrictMode {
		t.Fatal("cookie policy")
	}
	var reply map[string]string
	if json.NewDecoder(w.Body).Decode(&reply) != nil || len(reply["bind"]) != 43 {
		t.Fatal("bad proof")
	}
	return c, reply["bind"]
}
func TestAuthentication(t *testing.T) {
	for _, secure := range []bool{false, true} {
		g := mock(secure, time.Hour)
		for _, path := range []string{"/", "/api/websockets", "/cid/frontend.js", "/assets/a.js", "/api/session", "/api/pelorus", "/icon.png"} {
			verify(t, ask(g, path, "GET", "", nil, nil, map[string]string{"X-Forwarded-User": "desktop", "X-Original-URL": "/", "Authorization": "Bearer wrong"}), 401)
		}
		verify(t, ask(g, "/cid/auth", "POST", "https://untrusted.invalid", url.Values{"password": {"test-only"}}, nil, nil), 403)
		if secure {
			verify(t, ask(g, "/cid/auth", "POST", g.origin, url.Values{"password": {"test-only"}}, nil, nil), 401)
			verify(t, ask(g, "/", "GET", "", nil, nil, map[string]string{"Authorization": "Bearer machine"}), 401)
		}
		c, b := doLogin(t, g)
		verify(t, ask(g, "/", "GET", "", nil, c, nil), 202)
		verify(t, ask(g, "/api/session", "GET", "", nil, c, nil), 403)
		verify(t, ask(g, "/api/pelorus", "GET", "", nil, c, map[string]string{"X-Cid-Bind": b}), 404)
		ws := map[string]string{"Upgrade": "websocket", "Connection": "Upgrade", "Sec-WebSocket-Protocol": "cid-v1, cid." + b}
		verify(t, ask(g, "/api/websockets", "GET", "", nil, c, ws), 403)
		verify(t, ask(g, "/api/websockets", "GET", "https://untrusted.invalid", nil, c, ws), 403)
		verify(t, ask(g, "/api/websockets", "GET", g.origin, nil, c, ws), 202)
		verify(t, ask(g, "/cid/auth", "POST", g.origin, url.Values{"password": {"test-only"}, "otp": {"123456"}}, nil, nil), 409)
		c2, b2 := doLogin(t, g)
		verify(t, ask(g, "/", "GET", "", nil, c, nil), 401)
		verify(t, ask(g, "/cid/logout", "POST", g.origin, nil, c2, map[string]string{"X-Cid-Bind": b2}), 204)
		verify(t, ask(g, "/", "GET", "", nil, c2, nil), 401)
	}
}

func TestVerifiersCannotAuthenticate(t *testing.T) {
	g := mock(false, time.Hour)
	verify(t, ask(g, "/cid/auth", "POST", g.origin, url.Values{"password": {g.password}}, nil, nil), 401)
	verify(t, ask(g, "/cid/ticket", "POST", "", nil, nil, map[string]string{"Authorization": "Bearer " + g.password}), 403)
	verify(t, ask(g, "/cid/probe", "GET", "", nil, nil, map[string]string{"Authorization": "Bearer " + g.backend}), 401)
	verify(t, ask(g, "/cid/probe", "GET", "", nil, nil, map[string]string{"Authorization": "Bearer machine"}), 204)
	g.backend = ""
	verify(t, ask(g, "/cid/probe", "GET", "", nil, nil, map[string]string{"Authorization": "Bearer machine"}), 401)
}
func TestCommitPolicy(t *testing.T) {
	for _, remote := range []bool{false, true} {
		g := mock(remote, time.Hour)
		g.input = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(202) })
		path := "/api/cid-input"
		verify(t, ask(g, path, "POST", g.origin, nil, nil, nil), 401)
		c, b := doLogin(t, g)
		h := map[string]string{"X-Cid-Bind": b}
		verify(t, ask(g, path, "POST", g.origin, nil, c, h), 409)
		g.cur.sockets = 1
		verify(t, ask(g, path, "POST", g.origin, nil, c, nil), 403)
		verify(t, ask(g, path, "POST", "https://example.com", nil, c, h), 403)
		verify(t, ask(g, path, "POST", "", nil, c, h), 403)
		verify(t, ask(g, path, "GET", g.origin, nil, c, h), 403)
		verify(t, ask(g, path+"?unexpected=true", "POST", g.origin, nil, c, h), 403)
		verify(t, ask(g, path, "POST", g.origin, nil, c, h), 202)
		verify(t, ask(g, "/cid/logout", "POST", g.origin, nil, c, h), 204)
		verify(t, ask(g, path, "POST", g.origin, nil, c, h), 401)
	}
}
func TestDesktopPolicy(t *testing.T) {
	for _, remote := range []bool{false, true} {
		g := mock(remote, time.Hour)
		g.desktop = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(202) })
		path := "/api/cid-desktop"
		verify(t, ask(g, path, "POST", g.origin, nil, nil, nil), 401)
		c, b := doLogin(t, g)
		h := map[string]string{"X-Cid-Bind": b}
		verify(t, ask(g, path, "POST", g.origin, nil, c, h), 409)
		g.cur.sockets = 1
		verify(t, ask(g, path, "POST", g.origin, nil, c, nil), 403)
		verify(t, ask(g, path, "POST", "https://example.org", nil, c, h), 403)
		verify(t, ask(g, path+"?x=stop", "POST", g.origin, nil, c, h), 403)
		verify(t, ask(g, path, "GET", g.origin, nil, c, h), 403)
		verify(t, ask(g, path, "POST", g.origin, nil, c, h), 202)
	}
}
func TestRateLimit(t *testing.T) {
	g := mock(true, time.Hour)
	for i := 0; i < 10; i++ {
		verify(t, ask(g, "/cid/auth", "POST", g.origin, url.Values{"password": {"invalid"}}, nil, nil), 401)
	}
	verify(t, ask(g, "/cid/auth", "POST", g.origin, url.Values{"password": {"test-only"}, "otp": {"123456"}}, nil, nil), 429)
}
func TestOneTime(t *testing.T) {
	g := mock(false, time.Hour)
	w := ask(g, "/cid/ticket", "POST", "", nil, nil, map[string]string{"Authorization": "Bearer test-only"})
	verify(t, w, 200)
	payload := url.Values{"ticket": {w.Body.String()}}
	verify(t, ask(g, "/cid/auth", "POST", g.origin, payload, nil, nil), 200)
	verify(t, ask(g, "/cid/auth", "POST", g.origin, payload, nil, nil), 401)
	dir := t.TempDir()
	seed := "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP"
	now := time.Now()
	code, e := totp.GenerateCode(seed, now)
	if e != nil {
		t.Fatal(e)
	}
	recovery := "00112233445566778899"
	for _, v := range []string{code, recovery} {
		if !checkCode(v, seed, fingerprint(recovery), dir, now, true) || checkCode(v, seed, fingerprint(recovery), dir, now, true) {
			t.Fatal("replay")
		}
	}
	if checkCode(code, seed, "", t.TempDir(), now, false) {
		t.Fatal("unsynced TOTP accepted")
	}
}
func TestLiveRevoke(t *testing.T) {
	for _, mode := range []string{"logout", "expire", "replace"} {
		t.Run(mode, func(t *testing.T) {
			g := mock(true, time.Hour)
			if mode == "expire" {
				g.expires = 500 * time.Millisecond
			}
			c, b := doLogin(t, g)
			upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Header.Get("Authorization") != "Bearer machine" || r.Header.Get("Cookie") != "" || r.Header.Get("X-Forwarded-User") != "" || r.Header.Get("X-Cid-Bind") != "" || r.Header.Get("Sec-Websocket-Protocol") != "cid-v1" {
					t.Error("identity leak")
				}
				conn, _, _ := w.(http.Hijacker).Hijack()
				defer conn.Close()
				fmt.Fprint(conn, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
				conn.SetReadDeadline(time.Now().Add(4 * time.Second))
				conn.Read(make([]byte, 1))
			}))
			defer upstream.Close()
			g.upstream = newProxy(true, "machine", "")
			tr := g.upstream.(*httputil.ReverseProxy).Transport.(*http.Transport)
			tr.DialContext = func(ctx context.Context, _, _ string) (net.Conn, error) {
				return (&net.Dialer{}).DialContext(ctx, "tcp", upstream.Listener.Addr().String())
			}
			gateway := httptest.NewServer(g)
			defer gateway.Close()
			conn, e := net.DialTimeout("tcp", gateway.Listener.Addr().String(), time.Second)
			if e != nil {
				t.Fatal(e)
			}
			defer conn.Close()
			conn.SetDeadline(time.Now().Add(2200 * time.Millisecond))
			fmt.Fprintf(conn, "GET /api/websockets HTTP/1.1\r\nHost: %s\r\nOrigin: %s\r\nCookie: %s=%s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nX-Forwarded-User: spoof\r\nSec-WebSocket-Protocol: cid-v1, cid.%s\r\n\r\n", g.host, g.origin, c.Name, c.Value, b)
			reader := bufio.NewReader(conn)
			res, e := http.ReadResponse(reader, nil)
			if e != nil || res.StatusCode != 101 || res.Header.Get("Sec-Websocket-Protocol") != "cid-v1" {
				t.Fatal("upgrade failed", e)
			}
			switch mode {
			case "logout":
				verify(t, ask(g, "/cid/logout", "POST", g.origin, nil, c, map[string]string{"X-Cid-Bind": b}), 204)
			case "replace":
				doLogin(t, g)
			}
			_, e = reader.ReadByte()
			if e == nil {
				t.Fatal("connection not revoked")
			}
			if n, ok := e.(net.Error); ok && n.Timeout() {
				t.Fatal("still connected")
			}
		})
	}
}

func TestFileLease(t *testing.T) {
	for _, remote := range []bool{false, true} {
		g := mock(remote, time.Hour)
		c, proof := doLogin(t, g)
		hdr := map[string]string{"X-Cid-Bind": proof}
		ticket := func(path string, code int) string {
			result := ask(g, "/cid/download?to="+url.QueryEscape(path), "POST", g.origin, nil, c, hdr)
			verify(t, result, code)
			return result.Body.String()
		}
		p := "/api/files/%E6%B5%8B%E8%AF%95%20file.txt"
		key := ticket(p, 200)
		path := p + "?cid_dl=" + key
		verify(t, ask(g, path, "GET", "", nil, nil, nil), 401)
		verify(t, ask(g, path, "GET", "https://example.org", nil, c, nil), 403)
		verify(t, ask(g, path, "GET", "", nil, c, nil), 202)
		verify(t, ask(g, path, "GET", "", nil, c, nil), 403)
		key = ticket(p, 200)
		verify(t, ask(g, "/api/files/other?cid_dl="+key, "GET", "", nil, c, nil), 403)
		key = ticket(p, 200)
		g.cur.downloads[key] = downloadPass{target: p + "?", expiry: time.Now().Add(-time.Minute)}
		verify(t, ask(g, p+"?cid_dl="+key, "GET", "", nil, c, nil), 403)
		folder := "/api/file-manager/zip?path=folder%2Fchild"
		verify(t, ask(g, folder+"&cid_dl="+ticket(folder, 200), "GET", "", nil, c, nil), 202)
		for _, bad := range []string{"https://example.org/api/files/a", "/api/websockets", "/api/files/../x", "/api/files/%2e%2e/x", "/api/files//bad", "/api/files/x?foo=1", "/api/files/", "/api/file-manager/zip?path=.."} {
			ticket(bad, 400)
		}
		hdr["Content-Type"] = "application/octet-stream"
		hdr["X-Upload-Path"] = "folder%2F中文.txt"
		verify(t, ask(g, "/api/upload", "POST", g.origin, nil, c, hdr), 202)
		hdr["X-Upload-Path"] = "%2e%2e%2ffile"
		verify(t, ask(g, "/api/upload", "POST", g.origin, nil, c, hdr), 400)
		verify(t, ask(g, "/api/upload", "POST", g.origin, nil, c, nil), 403)
	}
}
func TestBrand(t *testing.T) {
	v := string(brandHTML([]byte("<head><title>Selkies</title><link rel=\"icon\" href=\"old.png\"></head>")))
	if !strings.Contains(v, "CǐD · Claude-in-Docker") || strings.Contains(v, "old.png") || !strings.Contains(v, "/cid-icon.png") || !strings.Contains(v, "/cid/frontend.js") {
		t.Fatal("Unexpected HTML branding")
	}
}

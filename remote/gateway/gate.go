package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/subtle"
	_ "embed"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Relay builds pin this to the installation. Legacy desktops use the default.
var localAuthority = "127.0.0.1:13300"

func loopbackAuthority(port string) string {
	n, err := strconv.Atoi(port)
	if err != nil || strconv.Itoa(n) != port || (n != 13300 && (n < 20000 || n >= 49000)) {
		return ""
	}
	return "127.0.0.1:" + port
}

//go:embed login.html
var loginHTML []byte

//go:embed icon.png
var brandIcon []byte

//go:embed sidebar.js
var sidebarBase []byte

//go:embed clipboard.js
var clipboardJS []byte

var sidebar = bytes.Join([][]byte{clipboardJS, sidebarBase}, []byte("\n"))

//go:embed frontend.js
var frontBase []byte

//go:embed adaptive.js
var adaptive []byte

//go:embed input.js
var inputJS []byte
var front = bytes.Join([][]byte{frontBase, adaptive, inputJS}, []byte("\n"))

type session struct {
	id, bind  string
	expires   time.Time
	done      chan struct{}
	sockets   int
	downloads map[string]downloadPass
}
type gate struct {
	sync.Mutex
	remote                                  bool
	host, origin, cookie, password, backend string
	cur                                     *session
	expires                                 time.Duration
	checkOTP                                func(string) bool
	failed                                  []time.Time
	tickets                                 map[string]time.Time
	upstream                                http.Handler
	ready                                   func() bool
	desktop                                 http.Handler
	input                                   http.Handler
}

func randomKey() string {
	b := make([]byte, 32)
	if _, e := rand.Read(b); e != nil {
		panic(e)
	}
	return base64.RawURLEncoding.EncodeToString(b)
}
func secret(dir, name string) string {
	b, e := os.ReadFile(filepath.Join(dir, name))
	if e != nil {
		log.Fatalf("credential unavailable: %s", name)
	}
	s := strings.TrimSpace(string(b))
	if len(s) < 28 || len(s) > 256 {
		log.Fatalf("invalid credential length: %s", name)
	}
	return s
}
func equal(a, b string) bool { return a != "" && subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1 }

// Only 192+ bit machine-generated secrets are accepted. A leaked verifier is
// never a bearer credential, including for ticket and relay requests.
func validBearer(verifier, h string) bool {
	raw, ok := strings.CutPrefix(h, "Bearer ")
	return ok && raw != "" && equal(verifier, fingerprint(raw))
}
func (g *gate) invalidate(s *session) {
	if s != nil && g.cur == s {
		close(s.done)
		g.cur = nil
	}
}
func (g *gate) current(r *http.Request) *session {
	if g.cur == nil {
		return nil
	}
	if !time.Now().Before(g.cur.expires) {
		g.invalidate(g.cur)
		return nil
	}
	c, e := r.Cookie(g.cookie)
	if e == nil && equal(g.cur.id, c.Value) {
		return g.cur
	}
	return nil
}
func (g *gate) login(w http.ResponseWriter, r *http.Request) {
	if r.Method != "POST" || r.Header.Get("Origin") != g.origin {
		w.WriteHeader(403)
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 4096)
	if r.ParseForm() != nil {
		w.WriteHeader(400)
		return
	}
	g.Lock()
	defer g.Unlock()
	now := time.Now()
	for len(g.failed) > 0 && now.Sub(g.failed[0]) > time.Minute {
		g.failed = g.failed[1:]
	}
	if len(g.failed) >= 10 {
		w.Header().Set("Retry-After", "60")
		w.WriteHeader(429)
		return
	}
	candidate := fingerprint(r.PostForm.Get("password"))
	ok := equal(g.password, candidate)
	if g.remote {
		ok = ok && g.checkOTP != nil && g.checkOTP(r.PostForm.Get("otp"))
	} else if ticket := r.PostForm.Get("ticket"); ticket != "" {
		ok = now.Before(g.tickets[ticket])
		delete(g.tickets, ticket)
	}
	if !ok {
		g.failed = append(g.failed, now)
		w.WriteHeader(401)
		return
	}
	if g.cur != nil && now.Before(g.cur.expires) && r.PostForm.Get("replace") != "yes" && g.current(r) == nil {
		w.WriteHeader(409)
		return
	}
	g.invalidate(g.cur)
	s := &session{id: randomKey(), bind: randomKey(), expires: now.Add(g.expires), done: make(chan struct{}), downloads: make(map[string]downloadPass)}
	g.cur = s
	time.AfterFunc(g.expires, func() { g.Lock(); g.invalidate(s); g.Unlock() })
	http.SetCookie(w, &http.Cookie{Name: g.cookie, Value: s.id, Path: "/", HttpOnly: true, Secure: g.remote, SameSite: http.SameSiteStrictMode, MaxAge: int(g.expires.Seconds())})
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]string{"bind": s.bind})
}
func (g *gate) ticket(w http.ResponseWriter, r *http.Request) {
	if g.remote || r.Method != "POST" || r.Header.Get("Origin") != "" || !validBearer(g.password, r.Header.Get("Authorization")) {
		w.WriteHeader(403)
		return
	}
	g.Lock()
	defer g.Unlock()
	t := randomKey()
	g.tickets = map[string]time.Time{t: time.Now().Add(time.Minute)}
	fmt.Fprint(w, t)
}
func (g *gate) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Set("Cache-Control", "private, no-store")
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "no-referrer")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=(), usb=()")
	if g.remote {
		h.Set("Strict-Transport-Security", "max-age=86400")
	}
	if r.Host != g.host || r.URL.IsAbs() || r.URL.RawPath != "" || strings.Contains(r.URL.Path, "..") || strings.ContainsAny(r.URL.Path, "\\\x00") || strings.HasPrefix(r.URL.Path, "//") {
		w.WriteHeader(400)
		return
	}
	if g.ready != nil && !g.ready() {
		w.WriteHeader(503)
		return
	}
	ws := strings.EqualFold(r.Header.Get("Upgrade"), "websocket")
	origin := r.Header.Get("Origin")
	if (origin != "" && origin != g.origin) || (ws && origin != g.origin) || (r.Header.Get("Upgrade") != "" && !ws) ||
		(r.Method != "GET" && r.Method != "HEAD" && r.Method != "POST") {
		w.WriteHeader(403)
		return
	}
	if r.Header.Get("Sec-Fetch-Site") == "cross-site" && !(r.URL.Path == "/" && !ws && r.Method == "GET") {
		w.WriteHeader(403)
		return
	}
	path := r.URL.Path
	if !ws {
		switch path {
		case "/cid-icon.png", "/favicon.ico":
			if r.Method != "GET" && r.Method != "HEAD" {
				w.WriteHeader(405)
				return
			}
			h.Set("Content-Type", "image/png")
			h.Set("Cache-Control", "public, max-age=3600")
			w.Write(brandIcon)
			return
		case "/cid/auth":
			g.login(w, r)
			return
		case "/cid/ticket":
			g.ticket(w, r)
			return
		}
	}
	// Only the independent loopback relay can use this machine credential.
	backend := !g.remote && g.backend != "" && validBearer(g.backend, r.Header.Get("Authorization"))
	if backend && path == "/cid/probe" && !ws && r.Method == "GET" {
		w.WriteHeader(204)
		return
	}
	if !backend {
		g.Lock()
		s := g.current(r)
		if s == nil || path == "/cid/login" {
			g.Unlock()
			if !ws && r.Method == "GET" && (path == "/" || path == "/index.html" || path == "/cid/login") {
				h.Set("Content-Type", "text/html; charset=utf-8")
				h.Set("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'")
				if path != "/cid/login" {
					w.WriteHeader(401)
				}
				w.Write(bytes.ReplaceAll(loginHTML, []byte("{{REMOTE}}"), []byte(fmt.Sprint(g.remote))))
			} else {
				w.WriteHeader(401)
			}
			return
		}
		// Cookies have no port scope. Bind interactive operations to an additional
		// per-login secret kept in the browser's origin-scoped session storage.
		proof := r.Header.Get("X-Cid-Bind")
		if ws {
			protocols := []string{}
			for _, line := range r.Header.Values("Sec-WebSocket-Protocol") {
				for _, p := range strings.Split(line, ",") {
					p = strings.TrimSpace(p)
					if strings.HasPrefix(p, "cid.") {
						proof = p[4:]
					} else if p != "" {
						protocols = append(protocols, p)
					}
				}
			}
			if len(protocols) == 0 && proof != "" {
				protocols = append(protocols, "cid-v1")
			}
			r.Header.Del("Sec-WebSocket-Protocol")
			if len(protocols) > 0 {
				r.Header.Set("Sec-WebSocket-Protocol", strings.Join(protocols, ", "))
			}
		}
		// A file link cannot send a request header. Allow a per-file, single-use
		// pass on GET only, validated in addition to the session cookie.
		if !ws && r.Method == "GET" && isTransferPath(path) && r.URL.Query().Has("cid_dl") {
			if !s.redeemDownload(r.URL) {
				g.Unlock()
				w.WriteHeader(403)
				return
			}
			proof = s.bind
		}
		if (ws || r.Method == "POST" || strings.HasPrefix(path, "/api/")) && !equal(s.bind, proof) {
			g.Unlock()
			w.WriteHeader(403)
			return
		}
		if (path == "/api/cid-input" || path == "/api/cid-desktop") && s.sockets == 0 {
			g.Unlock()
			w.WriteHeader(409)
			return
		}
		if path == "/cid/download" {
			if ws || r.Method != "POST" || origin != g.origin {
				g.Unlock()
				w.WriteHeader(403)
				return
			}
			key, code := s.issueDownload(r.URL.Query().Get("to"))
			g.Unlock()
			h.Set("Content-Type", "text/plain; charset=utf-8")
			w.WriteHeader(code)
			if code == 200 {
				fmt.Fprint(w, key)
			}
			return
		}
		if path == "/cid/logout" {
			if r.Method != "POST" || origin != g.origin {
				g.Unlock()
				w.WriteHeader(403)
				return
			}
			g.invalidate(s)
			g.Unlock()
			http.SetCookie(w, &http.Cookie{Name: g.cookie, Value: "", Path: "/", Secure: g.remote, HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
			w.WriteHeader(204)
			return
		}
		if ws {
			if s.sockets >= 8 {
				g.Unlock()
				w.WriteHeader(429)
				return
			}
			s.sockets++
			defer func() { g.Lock(); s.sockets--; g.Unlock() }()
			ctx, cancel := context.WithCancel(r.Context())
			defer cancel()
			go func() {
				select {
				case <-s.done:
					cancel()
				case <-ctx.Done():
				}
			}()
			r = r.WithContext(ctx)
		}
		g.Unlock()
	}
	if path == "/cid-sidebar.js" && !g.remote && !ws && r.Method == "GET" {
		h.Set("Content-Type", "text/javascript; charset=utf-8")
		w.Write(sidebar)
		return
	}
	if path == "/api/cid-input" || path == "/api/cid-desktop" {
		if ws || r.Method != "POST" || origin != g.origin || r.URL.RawQuery != "" {
			w.WriteHeader(403)
			return
		}
		if !g.remote {
			handler := g.input
			if path == "/api/cid-desktop" {
				handler = g.desktop
			}
			if handler == nil {
				w.WriteHeader(503)
				return
			}
			handler.ServeHTTP(w, r)
			return
		}
	}
	if path == "/cid/frontend.js" && !ws && r.Method == "GET" {
		h.Set("Content-Type", "text/javascript; charset=utf-8")
		w.Write(front)
		return
	}
	if strings.HasPrefix(path, "/cid/") || strings.HasPrefix(path, "/pelorus") || strings.HasPrefix(path, "/api/pelorus") || strings.HasPrefix(path, "/share/") {
		w.WriteHeader(404)
		return
	}
	if path == "/api/upload" && r.Method == "POST" && !ws {
		if origin != g.origin || !validUpload(r) {
			w.WriteHeader(400)
			return
		}
		// The 2.3 uploader sends at most 64 MiB at a time. Stream directly.
		if r.ContentLength > 64<<20 {
			w.WriteHeader(413)
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, 64<<20)
		_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(15 * time.Minute))
	} else {
		r.Body = http.MaxBytesReader(w, r.Body, 1<<20)
	}
	if path == "/api/recording" || path == "/api/screenshot" || strings.HasPrefix(path, "/api/print/") {
		w.WriteHeader(404)
		return
	}
	g.upstream.ServeHTTP(w, r)
}

func newProxy(remote bool, backend, socket string) http.Handler {
	tr := &http.Transport{Proxy: nil, DisableCompression: true, MaxIdleConnsPerHost: 12, ResponseHeaderTimeout: 20 * time.Second, IdleConnTimeout: time.Minute}
	target, _ := url.Parse("http://" + localAuthority)
	if !remote {
		target, _ = url.Parse("http://localhost")
		tr.DialContext = func(ctx context.Context, _, _ string) (net.Conn, error) {
			return (&net.Dialer{Timeout: 3 * time.Second}).DialContext(ctx, "unix", socket)
		}
	}
	return &httputil.ReverseProxy{
		Transport: tr, ErrorLog: log.New(io.Discard, "", 0),
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, e error) { w.WriteHeader(502) },
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.SetURL(target)
			h := pr.Out.Header
			for name := range h {
				switch http.CanonicalHeaderKey(name) {
				case "X-Upload-Path", "X-Upload-Id", "X-Upload-Offset", "X-Upload-Total", "X-Upload-Final":
					if pr.In.URL.Path == "/api/upload" && pr.In.Method == "POST" {
						continue
					}
				case "Accept", "Accept-Language", "Content-Type", "Range", "If-Range", "User-Agent", "Connection", "Upgrade", "Sec-Websocket-Key", "Sec-Websocket-Version", "Sec-Websocket-Protocol", "Sec-Websocket-Extensions":
					continue
				}
				h.Del(name)
			}
			if remote {
				h.Set("Authorization", "Bearer "+backend)
			}
			if pr.In.Header.Get("Origin") != "" {
				h.Set("Origin", target.String())
			}
			h.Set("Accept-Encoding", "identity")
		},
		ModifyResponse: func(res *http.Response) error {
			h := res.Header
			h.Del("Set-Cookie")
			h.Del("Access-Control-Allow-Origin")
			h.Del("Access-Control-Allow-Credentials")
			h.Del("Cache-Control")
			h.Del("X-Frame-Options")
			if res.StatusCode == 101 && res.Request.Header.Get("Sec-WebSocket-Protocol") == "cid-v1" && h.Get("Sec-WebSocket-Protocol") == "" {
				h.Set("Sec-WebSocket-Protocol", "cid-v1")
			}
			if isTransferPath(res.Request.URL.Path) && (res.StatusCode == 200 || res.StatusCode == 206) {
				// Nothing from a user-writable directory may run as this origin.
				h.Set("Content-Type", "application/octet-stream")
				if !strings.HasPrefix(strings.ToLower(h.Get("Content-Disposition")), "attachment") {
					h.Set("Content-Disposition", "attachment")
				}
				h.Set("Content-Security-Policy", "default-src 'none'; sandbox")
				return nil
			}
			if remote || res.StatusCode != 200 || res.Request.Method != "GET" || !strings.HasPrefix(h.Get("Content-Type"), "text/html") {
				return nil
			}
			defer res.Body.Close()
			b, e := io.ReadAll(io.LimitReader(res.Body, 2<<20))
			if e != nil {
				return e
			}
			if len(b) >= 2<<20 {
				return errors.New("HTML too large")
			}
			b = brandHTML(b)
			res.Body = io.NopCloser(bytes.NewReader(b))
			res.ContentLength = int64(len(b))
			h.Set("Content-Length", fmt.Sprint(len(b)))
			h.Del("ETag")
			h.Del("Last-Modified")
			return nil
		},
	}
}

func server(addr string, h http.Handler) *http.Server {
	return &http.Server{Addr: addr, Handler: h, ReadTimeout: 25 * time.Second, ReadHeaderTimeout: 7 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 32768, ErrorLog: log.New(io.Discard, "", 0)}
}

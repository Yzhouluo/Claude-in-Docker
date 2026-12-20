//go:build windows

package main

import (
	"bytes"
	"context"
	"encoding/json"
	"encoding/pem"
	"net"
	"net/http/httptest"
	"net/http/httputil"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// All identities are ephemeral. This opt-in fixture starts the real Windows
// reverse proxy on a TLS loopback listener targeting the isolated UX session.
func TestIsolatedClipboardDesktop(t *testing.T) {
	if os.Getenv("CID_QA_DESKTOP") != "cid-ux-lab" {
		t.Skip("run Test-RelayClipboard.ps1")
	}
	py := os.Getenv("CID_QA_PYTHON")
	if !filepath.IsAbs(py) || !strings.EqualFold(filepath.Base(py), "python.exe") {
		t.Fatal("test Python required")
	}
	root, err := filepath.Abs("../..")
	if err != nil {
		t.Fatal("test directory unavailable")
	}
	engine := exec.Command("docker", "--context", "desktop-linux", "inspect", "--format", `{{index .Config.Labels "cid.test"}} {{.State.Running}}`, "cid-ux-lab")
	if info, err := engine.Output(); err != nil || strings.TrimSpace(string(info)) != "ux true" {
		t.Fatal("missing isolated lab")
	}
	backend := secret(filepath.Join(root, "local", "qa"), "backend")
	if len(backend) != 48 {
		t.Fatal("invalid lab settings")
	}
	pass, otp := randomKey(), randomKey()
	g := mock(true, time.Minute*3)
	g.password = fingerprint(pass)
	g.cookie = "__Host-cid_session"
	used := false
	g.checkOTP = func(v string) bool {
		if used || v != otp {
			return false
		}
		used = true
		return true
	}
	proxy := newProxy(true, backend, "").(*httputil.ReverseProxy)
	rewrite := proxy.Rewrite
	proxy.Rewrite = func(r *httputil.ProxyRequest) {
		rewrite(r)
		r.Out.URL.Host = "127.0.0.1:13301"
		if r.Out.Header.Get("Origin") != "" {
			r.Out.Header.Set("Origin", "http://127.0.0.1:13301")
		}
	}
	g.upstream = proxy
	server := httptest.NewUnstartedServer(g)
	defer server.Close()
	addr := server.Listener.Addr().(*net.TCPAddr)
	if !addr.IP.IsLoopback() || addr.IP.String() != "127.0.0.1" {
		t.Fatal("loopback test required")
	}
	g.host = addr.String()
	g.origin = "https://" + g.host
	server.StartTLS()
	cert := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: server.Certificate().Raw})
	data, _ := json.Marshal(map[string]any{"port": addr.Port, "cert": string(cert), "password": pass, "otp": otp})
	ctx, cancel := context.WithTimeout(context.Background(), 110*time.Second)
	defer cancel()
	run := exec.CommandContext(ctx, py, "-B", filepath.Join(root, "tests", "access.py"), "relay-lab")
	run.Stdin = bytes.NewReader(data)
	run.Env = append(os.Environ(), "CID_CLIP_PROBE=synthetic-only", "CID_TEST_CLIP=1", "PYTHONUTF8=1")
	out, err := run.CombinedOutput()
	t.Log(string(out))
	if err != nil {
		t.Fatal("two-tier clipboard check failed")
	}
}

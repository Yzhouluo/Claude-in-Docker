package main

import (
	"io"
	"net/http"
	"os"
	"os/exec"
	"sync"
	"time"
)

// Linux-only actions, never shell commands, host operations or user-supplied arguments.
var actions = map[string][]string{
	"quick":    {"/usr/local/bin/cid-quick"},
	"transfer": {"/usr/local/bin/cid-transfer"},
	"settings": {"/usr/bin/xfce4-settings-manager"},
	"light":    {"/usr/local/bin/cid-display", "light"},
	"dark":     {"/usr/local/bin/cid-display", "dark"},
	"standard": {"/usr/local/bin/cid-display", "standard"},
	"larger":   {"/usr/local/bin/cid-display", "larger"},
}
var desktopMu sync.Mutex
var nextAction time.Time
var running = map[string]bool{}

func desktopRequest(w http.ResponseWriter, r *http.Request) {
	if r.Header.Get("Content-Type") == "application/vnd.cid.clip+json" {
		clipboardRequest(w, r)
		return
	}
	if r.ContentLength <= 0 || r.ContentLength > 16 {
		w.WriteHeader(400)
		return
	}
	data, err := io.ReadAll(io.LimitReader(r.Body, 17))
	key := string(data)
	argv, ok := actions[key]
	if err != nil || !ok {
		w.WriteHeader(400)
		return
	}
	desktopMu.Lock()
	defer desktopMu.Unlock()
	kind := argv[0]
	if time.Now().Before(nextAction) || running[kind] {
		w.WriteHeader(429)
		return
	}
	cmd := exec.Command(argv[0], argv[1:]...)
	cmd.Dir = "/home/cid"
	cmd.Env = []string{"HOME=/home/cid", "USER=cid", "LOGNAME=cid", "LANG=en_US.UTF-8", "PATH=/home/cid/.local/bin:/usr/local/bin:/usr/bin:/bin", "DISPLAY=:0", "XAUTHORITY=/tmp/cid-session/Xauthority", "XDG_RUNTIME_DIR=/tmp/cid-session", "DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus", "XDG_CURRENT_DESKTOP=XFCE", "GTK_IM_MODULE=fcitx", "QT_IM_MODULE=fcitx", "XMODIFIERS=@im=fcitx", "DISABLE_AUTOUPDATER=1", "SHELL=/bin/bash", "CID_SUDO=" + os.Getenv("CID_SUDO"), "CID_SAME_DRIVE=" + os.Getenv("CID_SAME_DRIVE")}
	if cmd.Start() != nil {
		w.WriteHeader(503)
		return
	}
	nextAction = time.Now().Add(500 * time.Millisecond)
	running[kind] = true
	go func() { _ = cmd.Wait(); desktopMu.Lock(); delete(running, kind); desktopMu.Unlock() }()
	w.WriteHeader(202)
}

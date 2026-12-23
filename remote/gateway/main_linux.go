package main

import (
	"encoding/hex"
	"log"
	"net/http"
	"os"
	"syscall"
)

func main() {
	if port, ok := os.LookupEnv("CID_LOCAL_PORT"); ok {
		localAuthority = loopbackAuthority(port)
		if localAuthority == "" {
			log.Fatal("invalid local port")
		}
	}
	const dir = "/run/secrets"
	// PR_SET_DUMPABLE affects the process, including all Go threads.
	if _, _, e := syscall.Syscall(syscall.SYS_PRCTL, 4, 0, 0); e != 0 {
		log.Fatal("process isolation unavailable")
	}
	verifier := func(name string) string {
		h := secret(dir, name)
		if _, err := hex.DecodeString(h); len(h) != 64 || err != nil {
			log.Fatal("invalid verifier")
		}
		return h
	}
	g := &gate{host: localAuthority, origin: "http://" + localAuthority, cookie: "cid_local_v1", password: verifier("local_verify"), expires: 12 * 60 * 60 * 1e9, desktop: http.HandlerFunc(desktopRequest), input: http.HandlerFunc(inputRequest)}
	_, keyErr := os.Stat("/run/secrets/worker_key")
	shared := os.Getenv("CID_SSH_RELAY") == "1"
	if os.Getenv("CID_RELAY_SAFE") != "1" || !(os.IsNotExist(keyErr) && !shared || keyErr == nil && shared) {
		g.backend = ""
	} else {
		g.backend = verifier("relay_verify")
	}
	g.upstream = newProxy(false, "", "/tmp/cid-runtime/selkies.sock")
	log.Fatal(server("0.0.0.0:3000", g).ListenAndServe())
}

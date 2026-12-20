package main

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
)

func tunnel(ctx context.Context, dir string) (*exec.Cmd, windows.Handle, error) {
	job, e := windows.CreateJobObject(nil, nil)
	if e != nil {
		return nil, 0, e
	}
	fail := func(e error) (*exec.Cmd, windows.Handle, error) { windows.CloseHandle(job); return nil, 0, e }
	var info windows.JOBOBJECT_EXTENDED_LIMIT_INFORMATION
	info.BasicLimitInformation.LimitFlags = windows.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
	if _, e = windows.SetInformationJobObject(job, windows.JobObjectExtendedLimitInformation, uintptr(unsafe.Pointer(&info)), uint32(unsafe.Sizeof(info))); e != nil {
		return fail(e)
	}
	cmd := exec.CommandContext(ctx, filepath.Join(dir, "frpc.exe"), "-c", "frpc.toml")
	cmd.Dir = dir
	cmd.Env = []string{"SystemRoot=" + os.Getenv("SystemRoot"), "TEMP=" + filepath.Join(dir, "state"), "TMP=" + filepath.Join(dir, "state")}
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: windows.CREATE_NO_WINDOW}
	if e = cmd.Start(); e != nil {
		return fail(e)
	}
	p, e := windows.OpenProcess(windows.PROCESS_SET_QUOTA|windows.PROCESS_TERMINATE, false, uint32(cmd.Process.Pid))
	if e == nil {
		e = windows.AssignProcessToJobObject(job, p)
		windows.CloseHandle(p)
	}
	if e != nil {
		cmd.Process.Kill()
		cmd.Wait()
		return fail(e)
	}
	return cmd, job, nil
}
func listen(h *http.Server, l net.Listener, errorsCh chan<- error) {
	if e := h.Serve(l); e != nil && !errors.Is(e, http.ErrServerClosed) {
		errorsCh <- e
	}
}

func safeBackend(backend string) func() bool {
	tr := &http.Transport{Proxy: nil}
	client := http.Client{Transport: tr, Timeout: 3 * time.Second, CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse }}
	return func() bool {
		r, _ := http.NewRequest("GET", "http://"+localAuthority+"/cid/probe", nil)
		r.Header.Set("Authorization", "Bearer "+backend)
		res, e := client.Do(r)
		if e != nil {
			return false
		}
		res.Body.Close()
		return res.StatusCode == 204
	}
}

func validRelayName(name string) bool {
	return len(name) <= 253 && regexp.MustCompile(`^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$`).MatchString(name) &&
		!regexp.MustCompile(`(^|\.)(localhost|local|internal|invalid|test|onion|example|example\.(com|net|org))$`).MatchString(name)
}

func run(ctx context.Context, dir string, enroll bool) error {
	if !validRelayName(fqdn) {
		return errors.New("relay not configured: set CID_RELAY_HOST and CID_RELAY_ADDRESS and rebuild")
	}
	webHost := fqdn + ":14443"
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	state := filepath.Join(dir, "state")
	if e := os.MkdirAll(state, 0700); e != nil {
		return e
	}
	certs := &certificateStore{state: state}
	certs.load()
	if enroll && certs.current() {
		return nil
	}
	errCh := make(chan error, 5)
	challenge := server("127.0.0.1:13480", http.HandlerFunc(certs.challenge))
	listener, e := net.Listen("tcp4", challenge.Addr)
	if e != nil {
		return e
	}
	defer challenge.Close()
	go listen(challenge, listener, errCh)
	if !enroll {
		if certs.cert == nil {
			return errors.New("enroll certificate first")
		}
		otp, e := startOTP(dir, state, ctx.Done())
		if e != nil {
			return e
		}
		g := &gate{remote: true, host: webHost, origin: "https://" + webHost, cookie: "__Host-cid_session", password: secret(dir, "password.sha256"), backend: secret(dir, "relay-backend"), expires: 8 * time.Hour, checkOTP: otp}
		g.ready = safeBackend(g.backend)
		g.upstream = newProxy(true, g.backend, "")
		service := server("127.0.0.1:13443", g)
		l, e := net.Listen("tcp4", service.Addr)
		if e != nil {
			return e
		}
		tlsListener := tls.NewListener(l, &tls.Config{MinVersion: tls.VersionTLS12, GetCertificate: certs.get, NextProtos: []string{"http/1.1"}})
		defer service.Close()
		defer func() { g.Lock(); g.invalidate(g.cur); g.Unlock() }()
		go listen(service, tlsListener, errCh)
	}
	cmd, job, e := tunnel(ctx, dir)
	if e != nil {
		return e
	}
	defer windows.CloseHandle(job)
	go func() { cmd.Wait(); errCh <- errors.New("transport stopped") }()
	if enroll {
		select {
		case <-time.After(8 * time.Second):
			return certs.issue(ctx)
		case <-ctx.Done():
			return nil
		case err := <-errCh:
			return err
		}
	}
	go func() {
		first := time.NewTimer(30 * time.Second)
		defer first.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-first.C:
				if e := certs.issue(ctx); e != nil {
					log.Println("Renewal incomplete. Retrying later.")
				}
				first.Reset(6 * time.Hour)
			}
		}
	}()
	select {
	case <-ctx.Done():
		return nil
	case e := <-errCh:
		return e
	}
}

type handler struct{ dir string }

func (h handler) Execute(_ []string, changes <-chan svc.ChangeRequest, status chan<- svc.Status) (bool, uint32) {
	status <- svc.Status{State: svc.StartPending}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan error, 1)
	go func() { done <- run(ctx, h.dir, false) }()
	status <- svc.Status{State: svc.Running, Accepts: svc.AcceptStop | svc.AcceptShutdown}
	for {
		select {
		case req := <-changes:
			switch req.Cmd {
			case svc.Interrogate:
				status <- req.CurrentStatus
			case svc.Stop, svc.Shutdown:
				status <- svc.Status{State: svc.StopPending}
				cancel()
				<-done
				return false, 0
			}
		case <-done:
			return false, 1
		}
	}
}
func main() {
	path, e := os.Executable()
	if e != nil {
		panic(e)
	}
	dir := filepath.Dir(path)
	isService, e := svc.IsWindowsService()
	if e != nil {
		log.Fatal(e)
	}
	if isService {
		log.SetOutput(io.Discard)
		if svc.Run("CIDRelay", handler{dir}) != nil {
			os.Exit(2)
		}
		return
	}
	if len(os.Args) != 2 || (os.Args[1] != "enroll" && os.Args[1] != "run") {
		log.Fatal("Expected enroll or run")
	}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt)
	defer cancel()
	if e = run(ctx, dir, os.Args[1] == "enroll"); e != nil {
		log.Fatal(e)
	}
	fmt.Println("OK")
}

package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/pquerna/otp"
	"github.com/pquerna/otp/totp"
)

func fingerprint(s string) string {
	h := sha256.Sum256([]byte(s))
	return hex.EncodeToString(h[:])
}

// Do not change the PC clock. Use a monotonic base refreshed by two
// independently validated HTTPS Date values; never widen TOTP acceptance.
type clockRef struct {
	sync.RWMutex
	at, wall time.Time
}

func (c *clockRef) now() (time.Time, bool) {
	c.RLock()
	defer c.RUnlock()
	passed := time.Since(c.at)
	return c.wall.Add(passed), !c.at.IsZero() && passed >= 0 && passed < 6*time.Hour
}
func (c *clockRef) refresh() {
	tr := &http.Transport{Proxy: nil, DisableKeepAlives: true}
	client := &http.Client{Transport: tr, Timeout: 10 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	type sample struct{ start, datetime time.Time }
	dates := make(chan sample, 3)
	for _, u := range []string{"https://www.cloudflare.com/cdn-cgi/trace", "https://www.microsoft.com/", "https://acme-v02.api.letsencrypt.org/directory"} {
		go func(u string) {
			start := time.Now()
			req, _ := http.NewRequest("HEAD", u, nil)
			req.Header.Set("Cache-Control", "no-cache")
			res, e := client.Do(req)
			if e != nil {
				dates <- sample{}
				return
			}
			res.Body.Close()
			stamp, e := http.ParseTime(res.Header.Get("Date"))
			if e != nil || time.Since(start) > 9*time.Second || time.Since(stamp).Abs() > 24*time.Hour {
				dates <- sample{}
				return
			}
			dates <- sample{start.Add(time.Since(start) / 2), stamp.Add(500 * time.Millisecond)}
		}(u)
	}
	var seen []sample
	for range 3 {
		a := <-dates
		if a.start.IsZero() {
			continue
		}
		for _, b := range seen {
			at := time.Now()
			x, y := a.datetime.Add(at.Sub(a.start)), b.datetime.Add(at.Sub(b.start))
			if x.Sub(y).Abs() < 6*time.Second {
				c.Lock()
				c.at = at
				c.wall = x.Add(y.Sub(x) / 2)
				c.Unlock()
				return
			}
		}
		seen = append(seen, a)
	}
}

func checkCode(code, seed, recovery, dir string, now time.Time, synced bool) bool {
	code = strings.ToLower(strings.TrimSpace(code))
	id := ""
	if len(code) == 6 && synced {
		for _, n := range []int{0, -1, 1} {
			at := now.Add(time.Duration(n) * 30 * time.Second)
			s, e := totp.GenerateCodeCustom(seed, at, totp.ValidateOpts{Period: 30, Skew: 0, Digits: otp.DigitsSix, Algorithm: otp.AlgorithmSHA1})
			if e == nil && equal(s, code) {
				id = "totp-" + at.UTC().Truncate(30*time.Second).Format("20060102150405")
				break
			}
		}
	} else if len(code) == 20 {
		hash := fingerprint(code)
		for _, v := range strings.Fields(recovery) {
			if equal(hash, v) {
				id = "used-" + hash
			}
		}
	}
	if id == "" {
		return false
	}
	p := filepath.Join(dir, id)
	f, e := os.OpenFile(p, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if e != nil {
		return false
	}
	if f.Close() != nil {
		return false
	}
	if strings.HasPrefix(id, "totp-") {
		// Keep recent steps across restarts. Never remove a spent recovery marker.
		entries, _ := os.ReadDir(dir)
		for _, item := range entries {
			if strings.HasPrefix(item.Name(), "totp-") {
				t, e := time.Parse("20060102150405", strings.TrimPrefix(item.Name(), "totp-"))
				if e == nil && now.Sub(t) > 48*time.Hour {
					_ = os.Remove(filepath.Join(dir, item.Name()))
				}
			}
		}
	}
	return true
}
func startOTP(dir, state string, done <-chan struct{}) (func(string) bool, error) {
	c := &clockRef{}
	seed := secret(dir, "totp-secret")
	raw, e := os.ReadFile(filepath.Join(dir, "recovery.sha256"))
	if e != nil {
		return nil, e
	}
	recovery := string(raw)
	for _, v := range strings.Fields(recovery) {
		if _, e := hex.DecodeString(v); e != nil || len(v) != 64 {
			return nil, errors.New("malformed recovery hash")
		}
	}
	if len(seed) != 32 || len(strings.Fields(recovery)) != 10 {
		return nil, errors.New("MFA setup incomplete")
	}
	go func() {
		timer := time.NewTicker(30 * time.Minute)
		defer timer.Stop()
		for {
			c.refresh()
			select {
			case <-timer.C:
			case <-done:
				return
			}
		}
	}()
	return func(v string) bool { now, ok := c.now(); return checkCode(v, seed, recovery, state, now, ok) }, nil
}

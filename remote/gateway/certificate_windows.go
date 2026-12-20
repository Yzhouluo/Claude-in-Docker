//go:build windows

package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/pem"
	"errors"
	"fmt"
	"golang.org/x/crypto/acme"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Set only in the locally built Windows relay. A generic build must not
// try to enroll or serve a domain on someone else's behalf.
var fqdn string

type certificateStore struct {
	sync.RWMutex
	state       string
	cert        *tls.Certificate
	path, reply string
}

func (s *certificateStore) challenge(w http.ResponseWriter, r *http.Request) {
	s.RLock()
	defer s.RUnlock()
	w.Header().Set("Cache-Control", "no-store")
	if r.Host != fqdn || s.path == "" || s.path != r.URL.Path || (r.Method != "GET" && r.Method != "HEAD") {
		w.WriteHeader(404)
		return
	}
	w.Header().Set("Content-Type", "text/plain")
	_, _ = w.Write([]byte(s.reply))
}
func (s *certificateStore) get(hello *tls.ClientHelloInfo) (*tls.Certificate, error) {
	if !strings.EqualFold(hello.ServerName, fqdn) {
		return nil, errors.New("wrong server name")
	}
	s.RLock()
	defer s.RUnlock()
	if s.cert == nil {
		return nil, errors.New("server certificate pending")
	}
	return s.cert, nil
}
func keyData(key *ecdsa.PrivateKey) []byte {
	der, e := x509.MarshalECPrivateKey(key)
	if e != nil {
		panic(e)
	}
	return pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der})
}
func safeWrite(name string, b []byte) error {
	tmp, e := os.CreateTemp(filepath.Dir(name), "pending-")
	if e != nil {
		return e
	}
	defer os.Remove(tmp.Name())
	if _, e = tmp.Write(b); e != nil {
		tmp.Close()
		return e
	}
	if e = tmp.Sync(); e != nil {
		tmp.Close()
		return e
	}
	if e = tmp.Close(); e != nil {
		return e
	}
	return os.Rename(tmp.Name(), name)
}
func (s *certificateStore) key() (*ecdsa.PrivateKey, error) {
	f := filepath.Join(s.state, "acme-account.pem")
	data, e := os.ReadFile(f)
	if os.IsNotExist(e) {
		key, e := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if e != nil {
			return nil, e
		}
		return key, safeWrite(f, keyData(key))
	}
	if e != nil {
		return nil, e
	}
	block, _ := pem.Decode(data)
	if block == nil {
		return nil, errors.New("account key invalid")
	}
	return x509.ParseECPrivateKey(block.Bytes)
}
func loadCertificate(b []byte) (*tls.Certificate, error) {
	cert, e := tls.X509KeyPair(b, b)
	if e != nil {
		return nil, e
	}
	leaf, e := x509.ParseCertificate(cert.Certificate[0])
	if e != nil {
		return nil, e
	}
	if e = leaf.VerifyHostname(fqdn); e != nil {
		return nil, e
	}
	if time.Now().After(leaf.NotAfter) {
		return nil, errors.New("expired certificate")
	}
	cert.Leaf = leaf
	return &cert, nil
}
func (s *certificateStore) current() bool {
	s.RLock()
	defer s.RUnlock()
	return s.cert != nil && time.Until(s.cert.Leaf.NotAfter) > 21*24*time.Hour
}
func (s *certificateStore) load() {
	b, e := os.ReadFile(filepath.Join(s.state, "desktop-tls.pem"))
	if e != nil {
		return
	}
	cert, e := loadCertificate(b)
	if e != nil {
		return
	}
	s.Lock()
	s.cert = cert
	s.Unlock()
}
func (s *certificateStore) authorize(ctx context.Context, c *acme.Client, u string) error {
	a, e := c.GetAuthorization(ctx, u)
	if e != nil {
		return e
	}
	if a.Identifier.Value != fqdn || a.Identifier.Type != "dns" {
		return errors.New("unexpected identifier")
	}
	if a.Status == acme.StatusValid {
		return nil
	}
	var proof *acme.Challenge
	for _, v := range a.Challenges {
		if v.Type == "http-01" {
			proof = v
			break
		}
	}
	if proof == nil {
		return errors.New("HTTP-01 unavailable")
	}
	answer, e := c.HTTP01ChallengeResponse(proof.Token)
	if e != nil {
		return e
	}
	s.Lock()
	s.path = c.HTTP01ChallengePath(proof.Token)
	s.reply = answer
	s.Unlock()
	defer func() { s.Lock(); s.path = ""; s.reply = ""; s.Unlock() }()
	if _, e = c.Accept(ctx, proof); e != nil {
		return e
	}
	_, e = c.WaitAuthorization(ctx, u)
	return e
}
func (s *certificateStore) issue(ctx context.Context) error {
	if s.current() {
		return nil
	}
	ctx, cancel := context.WithTimeout(ctx, 6*time.Minute)
	defer cancel()
	key, e := s.key()
	if e != nil {
		return e
	}
	protocols := new(http.Protocols)
	protocols.SetHTTP1(true)
	tr := &http.Transport{Proxy: nil, Protocols: protocols, ResponseHeaderTimeout: 48 * time.Second, TLSHandshakeTimeout: 20 * time.Second}
	defer tr.CloseIdleConnections()
	c := &acme.Client{Key: key, DirectoryURL: acme.LetsEncryptURL, HTTPClient: &http.Client{Transport: tr, Timeout: 70 * time.Second}}
	if _, e = c.Register(ctx, &acme.Account{}, acme.AcceptTOS); e != nil && !errors.Is(e, acme.ErrAccountAlreadyExists) {
		return fmt.Errorf("registration: %w", e)
	}
	o, e := c.AuthorizeOrder(ctx, acme.DomainIDs(fqdn))
	if e != nil {
		return fmt.Errorf("order: %w", e)
	}
	for _, u := range o.AuthzURLs {
		if e = s.authorize(ctx, c, u); e != nil {
			return fmt.Errorf("HTTP validation: %w", e)
		}
	}
	if o, e = c.WaitOrder(ctx, o.URI); e != nil {
		return e
	}
	k, e := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if e != nil {
		return e
	}
	csr, e := x509.CreateCertificateRequest(rand.Reader, &x509.CertificateRequest{DNSNames: []string{fqdn}}, k)
	if e != nil {
		return e
	}
	chain, _, e := c.CreateOrderCert(ctx, o.FinalizeURL, csr, true)
	if e != nil {
		return e
	}
	var body []byte
	for _, der := range chain {
		body = append(body, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})...)
	}
	body = append(body, keyData(k)...)
	cert, e := loadCertificate(body)
	if e != nil {
		return e
	}
	if e = safeWrite(filepath.Join(s.state, "desktop-tls.pem"), body); e != nil {
		return e
	}
	s.Lock()
	s.cert = cert
	s.Unlock()
	return nil
}

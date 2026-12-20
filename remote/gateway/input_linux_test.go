package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestNativeInputBody(t *testing.T) {
	header := strings.Repeat("ab", 16) + "\n"
	for _, value := range []string{"?", header + "重复的字字", header + "a😀b", header + strings.Repeat("x", 8192)} {
		if !validCommit([]byte(value)) {
			t.Fatal("valid focus query or generated text was rejected")
		}
	}
	for _, value := range []string{
		"", "??", header, header[1:] + "x", strings.ToUpper(header) + "x", header + "\xff",
		header + strings.Repeat("x", 8193), header + "\x00", header + "\r", header + "\n",
		header + "\t", header + "\x1b", header + "\x7f", header + "\u0085", header + "\u2028", header + "\u2029",
	} {
		if validCommit([]byte(value)) {
			t.Fatal("invalid synthetic input accepted")
		}
		r := httptest.NewRequest("POST", "/api/cid-input", strings.NewReader(value))
		r.Header.Set("Content-Type", "text/plain; charset=utf-8")
		resp := httptest.NewRecorder()
		inputRequest(resp, r)
		verify(t, resp, 400)
	}
	r := httptest.NewRequest("POST", "/api/cid-input", strings.NewReader("?"))
	r.Header.Set("Content-Type", "application/json")
	resp := httptest.NewRecorder()
	inputRequest(resp, r)
	verify(t, resp, 415)
}

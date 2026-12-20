//go:build windows

package main

import (
	"strings"
	"testing"
)

func TestRelayNames(t *testing.T) {
	for _, bad := range []string{"", "foo", "10.0.0.1", "a.b:3", "a.b.com.", "cId.host.net", "a.1", "foo.invalid", "cid.example.org", "a.-foo.net", "a.local", "a.net\n", strings.Repeat("a", 64) + ".net"} {
		if validRelayName(bad) {
			t.Fatal("accepted an invalid public relay name")
		}
	}
	if !validRelayName("desktop-2.relay.company.net") {
		t.Fatal("valid relay rejected")
	}
}

package main

import (
	"fmt"
	"github.com/pquerna/otp"
	"image/png"
	"os"
	"path/filepath"
	"strings"
)

// Offline only. Never send an enrollment secret to a QR provider.
func main() {
	if len(os.Args) != 2 {
		panic("expected private credential directory")
	}
	dir := os.Args[1]
	data, err := os.ReadFile(filepath.Join(dir, "totp-secret"))
	if err != nil {
		panic("missing TOTP secret")
	}
	seed := strings.TrimSpace(string(data))
	if len(seed) != 32 {
		panic("unexpected secret format")
	}
	key, err := otp.NewKeyFromURL("otpauth://totp/Claude-in-Docker:cid?secret=" + seed + "&issuer=Claude-in-Docker&algorithm=SHA1&digits=6&period=30")
	if err != nil {
		panic("invalid enrollment link")
	}
	img, err := key.Image(300, 300)
	if err != nil {
		panic("QR generation failed")
	}
	f, err := os.OpenFile(filepath.Join(dir, "totp-qr.png"), os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0600)
	if err != nil {
		panic("write failed")
	}
	if png.Encode(f, img) != nil || f.Close() != nil {
		panic("save failed")
	}
	fmt.Println("Offline TOTP enrollment image saved in the private directory")
}

package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestRedactSensitiveLog(t *testing.T) {
	raw := "GET https://sub.example.com/api?token=abc123&flag=1 Authorization: Bearer topsecret\nsecret: my-ctrl-pass\npassword: p1\nhttp://user:pw@proxy.local:8080"
	got := redactSensitiveLog(raw)
	for _, leaked := range []string{"abc123", "topsecret", "my-ctrl-pass", "p1", ":pw@"} {
		if strings.Contains(got, leaked) {
			t.Fatalf("redacted output leaked %q: %s", leaked, got)
		}
	}
	if !strings.Contains(got, "flag=1") {
		t.Fatalf("redaction should preserve non-sensitive parameters: %s", got)
	}
}

func TestMRSValidationAndBundledRestore(t *testing.T) {
	root := t.TempDir()
	paths, err := resolvePaths(root, filepath.Join(root, "data"))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(paths.BundledRulesets, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(paths.Rulesets, 0o755); err != nil {
		t.Fatal(err)
	}
	validContent := append([]byte{0x28, 0xb5, 0x2f, 0xfd}, []byte("payload")...)
	if err := os.WriteFile(filepath.Join(paths.BundledRulesets, "geosite-cn.mrs"), validContent, 0o644); err != nil {
		t.Fatal(err)
	}
	// Plant a corrupted HTML error page as existing ruleset.
	target := filepath.Join(paths.Rulesets, "geosite-cn.mrs")
	if err := os.WriteFile(target, []byte("<html>502</html>"), 0o644); err != nil {
		t.Fatal(err)
	}
	if isValidMRSFile(target) {
		t.Fatal("expected HTML file to fail MRS validation")
	}
	if err := restoreBundledRulesets(paths); err != nil {
		t.Fatal(err)
	}
	if !isValidMRSFile(target) {
		t.Fatal("expected corrupted MRS file to be restored from bundled copy")
	}
}

func TestRestartBackoffCapsAndResetsAfterStableUptime(t *testing.T) {
	b := &restartBackoff{}
	want := []time.Duration{2 * time.Second, 5 * time.Second, 15 * time.Second}
	for i, w := range want {
		d, ok := b.nextDelay(10 * time.Second)
		if !ok || d != w {
			t.Fatalf("attempt %d: got (%v, %v), want (%v, true)", i, d, ok, w)
		}
	}
	if _, ok := b.nextDelay(10 * time.Second); ok {
		t.Fatal("expected backoff to stop after max rapid failures")
	}
	d, ok := b.nextDelay(crashResetUptime)
	if !ok || d != 2*time.Second {
		t.Fatalf("expected reset after stable uptime, got (%v, %v)", d, ok)
	}
}

func TestAppendBoundedLogRejectsSymlink(t *testing.T) {
	dir := t.TempDir()
	victim := filepath.Join(dir, "victim.txt")
	if err := os.WriteFile(victim, []byte("keep"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(dir, "service.log")
	if err := os.Symlink(victim, link); err != nil {
		t.Skipf("symlink unsupported in test environment: %v", err)
	}
	if err := appendBoundedLog(link, []byte("pwn\n")); err == nil {
		t.Fatal("expected appendBoundedLog to reject symlink")
	}
	got, _ := os.ReadFile(victim)
	if string(got) != "keep" {
		t.Fatalf("victim file modified: %q", got)
	}
}

package main

import (
	"os"
	"testing"
)

func TestRuntimeNetworkSettingsPreservesRunningPreferences(t *testing.T) {
	pending := map[string]any{
		"networkMode": "tun", "bypassLanEnabled": false,
		"runningNetworkMode": "proxy", "runningBypassLanEnabled": true,
	}
	current := runtimeNetworkSettings(pending)
	if current["networkMode"] != "proxy" || current["bypassLanEnabled"] != true {
		t.Fatalf("pending settings applied to running core: %v", current)
	}
	if pending["networkMode"] != "tun" || pending["bypassLanEnabled"] != false {
		t.Fatal("saved settings were modified")
	}
}

func TestRuntimeNetworkSettingsSupportsLegacyAndFalse(t *testing.T) {
	legacy := runtimeNetworkSettings(map[string]any{"networkMode": "tun", "bypassLanEnabled": true})
	if legacy["networkMode"] != "tun" || legacy["bypassLanEnabled"] != true {
		t.Fatalf("legacy settings lost: %v", legacy)
	}
	current := runtimeNetworkSettings(map[string]any{"bypassLanEnabled": true, "runningBypassLanEnabled": false})
	if current["bypassLanEnabled"] != false {
		t.Fatal("explicit runtime false was lost")
	}
}

func TestReadRuntimeNetworkSettingsUsesGeneratedTunMode(t *testing.T) {
	dir := t.TempDir()
	paths, err := resolvePaths(dir, dir)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(paths.Settings, []byte(`{"runningNetworkMode":"proxy"}`), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(paths.Config, []byte("tun: {enable: true}\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if mode := readRuntimeNetworkSettings(paths)["networkMode"]; mode != "tun" {
		t.Fatalf("boot config enables TUN, resolved mode: %v", mode)
	}
}

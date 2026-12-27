package main

import (
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func TestReadCoreResources(t *testing.T) {
	status := statusResult{MihomoPID: os.Getpid()}
	status.readCoreResources()
	if status.MemoryBytes == 0 || status.CreatedAt == 0 {
		t.Fatalf("expected working set and creation time for the current process, got %+v", status)
	}
}

func TestWithLowMemoryEnvOverridesAndPreservesExisting(t *testing.T) {
	base := []string{"FOO=bar", "GOGC=100", "GOMEMLIMIT=256MiB", "gogc=50", "GoMemLimit=512MiB", "PATH=C:\\Windows"}
	got := withLowMemoryEnv(base)
	want := []string{"FOO=bar", "PATH=C:\\Windows", "GOGC=30", "GOMEMLIMIT=64MiB"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("withLowMemoryEnv() = %v, want %v", got, want)
	}
}

func TestIsPackagedDataFileCoversMrsAndLegacyGeoData(t *testing.T) {
	for _, rel := range []string{
		"GeoSite.dat",
		"geoip.dat",
		"Country.mmdb",
		filepath.Join("ruleset", "geosite-cn.mrs"),
		"ruleset/GEOIP-CN.MRS",
	} {
		if !isPackagedDataFile(rel) {
			t.Fatalf("expected %q to be treated as packaged data", rel)
		}
	}
	for _, rel := range []string{
		"config.yaml",
		filepath.Join("profiles", "default.yaml"),
		"ruleset/custom.yaml",
	} {
		if isPackagedDataFile(rel) {
			t.Fatalf("did not expect %q to be treated as packaged data", rel)
		}
	}
}

func TestValidateMihomoConfigDoesNotRequireLegacyGeoData(t *testing.T) {
	paths, err := resolvePaths(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	if err := paths.ensureDataDirs(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(paths.MihomoExe, []byte("stub"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(paths.Config, []byte("rules: [MATCH,DIRECT]\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	err = validateMihomoConfig(paths)
	if err == nil {
		return
	}
	if strings.Contains(err.Error(), "required geodata is unavailable") {
		t.Fatalf("validateMihomoConfig should not require GeoSite.dat/GeoIP.dat/Country.mmdb: %v", err)
	}
}

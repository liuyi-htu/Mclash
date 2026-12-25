package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

const (
	serviceName        = "Mclash"
	legacyServiceName  = "MclashMihomo"
	serviceDisplayName = "Mclash Service"
	serviceDescription = "Mclash"
)

type appPaths struct {
	BaseDir         string
	DataDir         string
	ServiceExe      string
	MihomoExe       string
	Config          string
	Profiles        string
	Logs            string
	ServiceLog      string
	MihomoLog       string
	Settings        string
	RuntimeState    string
	LegacyState     string
	ProxyBackup     string
	Rulesets        string
	BundledRulesets string
}

func resolvePaths(baseDir, dataDir string) (appPaths, error) {
	if baseDir == "" {
		exe, err := os.Executable()
		if err != nil {
			return appPaths{}, fmt.Errorf("locate service executable: %w", err)
		}
		baseDir = filepath.Dir(exe)
	}
	if dataDir == "" {
		dataDir = filepath.Join(baseDir, "data")
	}
	baseDir, err := filepath.Abs(baseDir)
	if err != nil {
		return appPaths{}, fmt.Errorf("resolve base directory: %w", err)
	}
	dataDir, err = filepath.Abs(dataDir)
	if err != nil {
		return appPaths{}, fmt.Errorf("resolve data directory: %w", err)
	}
	return appPaths{
		BaseDir:         baseDir,
		DataDir:         dataDir,
		ServiceExe:      filepath.Join(baseDir, "MclashService.exe"),
		MihomoExe:       filepath.Join(baseDir, "mihomo.exe"),
		Config:          filepath.Join(dataDir, "config.yaml"),
		Profiles:        filepath.Join(dataDir, "profiles"),
		Logs:            filepath.Join(dataDir, "logs"),
		ServiceLog:      filepath.Join(dataDir, "logs", "service.log"),
		MihomoLog:       filepath.Join(dataDir, "logs", "mihomo.log"),
		Settings:        filepath.Join(dataDir, "settings.json"),
		RuntimeState:    filepath.Join(dataDir, "runtime-state.json"),
		LegacyState:     filepath.Join(dataDir, "state.json"),
		Rulesets:        filepath.Join(dataDir, "ruleset"),
		BundledRulesets: filepath.Join(baseDir, "assets", "ruleset"),
	}, nil
}

func (p appPaths) ensureDataDirs() error {
	for _, dir := range []string{p.DataDir, p.Profiles, p.Logs, p.Rulesets} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return fmt.Errorf("create %s: %w", dir, err)
		}
	}
	return nil
}

func validateRegularNonEmpty(path, requiredExt string) error {
	if isReparsePoint(path) {
		return fmt.Errorf("%s is a symbolic link or reparse point", path)
	}
	info, err := os.Lstat(path)
	if err != nil {
		return fmt.Errorf("access %s: %w", path, err)
	}
	if !info.Mode().IsRegular() {
		return fmt.Errorf("%s is not a regular file", path)
	}
	if info.Size() == 0 {
		return fmt.Errorf("%s is empty", path)
	}
	if requiredExt != "" && !strings.EqualFold(filepath.Ext(path), requiredExt) {
		return fmt.Errorf("%s must use the %s extension", path, requiredExt)
	}
	return nil
}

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
	BaseDir          string
	DataDir          string
	ServiceExe       string
	MihomoExe        string
	CoresDir         string
	SelectedCoreFile string
	Config           string
	Profiles         string
	Logs             string
	ServiceLog       string
	MihomoLog        string
	Settings         string
	RuntimeState     string
	LegacyState      string
	ProxyBackup      string
	Rulesets         string
	BundledRulesets  string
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
		BaseDir:          baseDir,
		DataDir:          dataDir,
		ServiceExe:       filepath.Join(baseDir, "MclashService.exe"),
		MihomoExe:        filepath.Join(baseDir, "mihomo.exe"),
		CoresDir:         filepath.Join(baseDir, "cores"),
		SelectedCoreFile: filepath.Join(dataDir, "selected-core"),
		Config:           filepath.Join(dataDir, "config.yaml"),
		Profiles:         filepath.Join(dataDir, "profiles"),
		Logs:             filepath.Join(dataDir, "logs"),
		ServiceLog:       filepath.Join(dataDir, "logs", "service.log"),
		MihomoLog:        filepath.Join(dataDir, "logs", "core.log"),
		Settings:         filepath.Join(dataDir, "settings.json"),
		RuntimeState:     filepath.Join(dataDir, "runtime-state.json"),
		LegacyState:      filepath.Join(dataDir, "state.json"),
		Rulesets:         filepath.Join(dataDir, "ruleset"),
		BundledRulesets:  filepath.Join(baseDir, "assets", "ruleset"),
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

func safeCoreID(raw string) (string, error) {
	id := strings.TrimSpace(raw)
	if id == "" {
		return "mihomo", nil
	}
	if id == "." || id == ".." || strings.ContainsAny(id, `/\:`+"\x00") {
		return "", fmt.Errorf("无效内核名称：%q", id)
	}
	for _, r := range id {
		if !((r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '.' || r == '_' || r == '-') {
			return "", fmt.Errorf("内核名称只能包含字母、数字、点、下划线和连字符")
		}
	}
	return id, nil
}

func activeCoreID(paths appPaths) string {
	data, err := os.ReadFile(paths.SelectedCoreFile)
	if err == nil {
		id, idErr := safeCoreID(string(data))
		if idErr == nil && id != "" && coreInstalled(paths, id) {
			return id
		}
	}
	if installed := installedCores(paths); len(installed) > 0 {
		return installed[0]
	}
	return ""
}

func coreExecutablePath(paths appPaths, coreID string) string {
	trimmed := strings.TrimSpace(coreID)
	if trimmed == "" {
		return ""
	}
	id, err := safeCoreID(trimmed)
	if err != nil {
		return ""
	}
	custom := filepath.Join(paths.CoresDir, id, "core.exe")
	if id == "mihomo" {
		if _, err := os.Stat(custom); err == nil {
			return custom
		}
		if _, err := os.Stat(paths.MihomoExe); err == nil {
			return paths.MihomoExe
		}
		return custom
	}
	return custom
}

func coreInstalled(paths appPaths, coreID string) bool {
	target := coreExecutablePath(paths, coreID)
	if target == "" {
		return false
	}
	return validateRegularNonEmpty(target, ".exe") == nil
}

func activeCoreExe(paths appPaths) string {
	return coreExecutablePath(paths, activeCoreID(paths))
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

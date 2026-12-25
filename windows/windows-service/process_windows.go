package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"sync"
	"syscall"
	"time"

	"golang.org/x/sys/windows"
)

func debugLoggingEnabled(paths appPaths) bool {
	return readSettings(paths)["debugLoggingEnabled"] == true
}

const (
	mihomoGOGC              = "30"
	mihomoGOMEMLIMIT        = "64MiB"
	configValidationTimeout = 60 * time.Second
)

func memoryProfileEnv(profile string) (string, string) {
	switch strings.ToLower(strings.TrimSpace(profile)) {
	case "balanced":
		return "50", "128MiB"
	case "performance":
		return "100", "256MiB"
	default:
		return mihomoGOGC, mihomoGOMEMLIMIT
	}
}

func withMemoryProfileEnv(base []string, profile string) []string {
	gogc, limit := memoryProfileEnv(profile)
	env := make([]string, 0, len(base)+2)
	for _, item := range base {
		key, _, hasEq := strings.Cut(item, "=")
		if hasEq && (strings.EqualFold(key, "GOGC") || strings.EqualFold(key, "GOMEMLIMIT")) {
			continue
		}
		env = append(env, item)
	}
	return append(env, "GOGC="+gogc, "GOMEMLIMIT="+limit)
}

func withLowMemoryEnv(base []string) []string {
	return withMemoryProfileEnv(base, "low")
}

func coreMemoryProfile(paths appPaths) string {
	profile, _ := readSettings(paths)["coreMemoryProfile"].(string)
	return profile
}

func startCoreProcess(paths appPaths, executable, logPath, workingDir string, args []string) (*mihomoProcess, error) {
	logWriter := &debugLogWriter{paths: paths, path: logPath}
	cmd := exec.Command(executable, args...)
	cmd.Dir, cmd.Stdout, cmd.Stderr = workingDir, logWriter, logWriter
	cmd.Env = withMemoryProfileEnv(os.Environ(), coreMemoryProfile(paths))
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	job := attachKillOnCloseJob(cmd.Process.Pid)
	p := &mihomoProcess{
		cmd:       cmd,
		exit:      make(chan error, 1),
		logWriter: logWriter,
		job:       job,
		startedAt: time.Now(),
	}
	go func() {
		err := cmd.Wait()
		_ = logWriter.Close()
		p.mu.Lock()
		handle := p.job
		p.job = 0
		p.mu.Unlock()
		closeJobHandle(handle, false)
		p.exit <- err
	}()
	return p, nil
}

type debugLogWriter struct {
	paths         appPaths
	path          string
	mu            sync.Mutex
	cached        bool
	cachedExists  bool
	cachedModTime time.Time
	cachedSize    int64
	cachedEnable  bool
}

func (w *debugLogWriter) isEnabledLocked() bool {
	info, err := os.Stat(w.paths.Settings)
	exists := err == nil
	var modTime time.Time
	var size int64
	if exists {
		modTime = info.ModTime()
		size = info.Size()
	}
	if w.cached && w.cachedExists == exists && (!exists || (w.cachedModTime.Equal(modTime) && w.cachedSize == size)) {
		return w.cachedEnable
	}
	w.cachedEnable = exists && debugLoggingEnabled(w.paths)
	w.cachedExists = exists
	w.cachedModTime = modTime
	w.cachedSize = size
	w.cached = true
	return w.cachedEnable
}

func (w *debugLogWriter) Write(data []byte) (int, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if !w.isEnabledLocked() {
		return len(data), nil
	}
	if err := w.paths.ensureDataDirs(); err != nil {
		return 0, err
	}
	if err := appendBoundedLog(w.path, data); err != nil {
		return 0, err
	}
	return len(data), nil
}

func (w *debugLogWriter) Close() error { return nil }

type mihomoProcess struct {
	cmd       *exec.Cmd
	exit      chan error
	logWriter *debugLogWriter
	startedAt time.Time
	mu        sync.Mutex
	job       windows.Handle
	stopOnce  sync.Once
}

func validateMihomoConfig(paths appPaths) error {
	if err := validateRegularNonEmpty(paths.MihomoExe, ".exe"); err != nil {
		return err
	}
	if err := validateRegularNonEmpty(paths.Config, ".yaml"); err != nil {
		return err
	}
	if err := restoreBundledRulesets(paths); err != nil {
		return fmt.Errorf("restore bundled rulesets: %w", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), configValidationTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, paths.MihomoExe, "-t", "-d", paths.DataDir, "-f", paths.Config)
	cmd.Dir = paths.DataDir
	cmd.Env = withMemoryProfileEnv(os.Environ(), coreMemoryProfile(paths))
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	output, err := cmd.CombinedOutput()
	if err != nil {
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			if cmd.Process != nil {
				_ = cmd.Process.Kill()
			}
			return fmt.Errorf("mihomo configuration check timed out after %d seconds", int(configValidationTimeout.Seconds()))
		}
		return fmt.Errorf("mihomo configuration check failed: %w: %s", err, redactSensitiveLog(string(output)))
	}
	return nil
}

func startMihomo(paths appPaths) (*mihomoProcess, error) {
	return startCoreProcess(paths, paths.MihomoExe, paths.MihomoLog, paths.DataDir, []string{"-d", paths.DataDir, "-f", paths.Config})
}

func (p *mihomoProcess) pid() int {
	if p == nil || p.cmd == nil || p.cmd.Process == nil {
		return 0
	}
	return p.cmd.Process.Pid
}

func (p *mihomoProcess) uptime() time.Duration {
	if p == nil || p.startedAt.IsZero() {
		return 0
	}
	return time.Since(p.startedAt)
}

func (p *mihomoProcess) stop() error {
	if p == nil || p.cmd == nil || p.cmd.Process == nil {
		return nil
	}
	var result error
	p.stopOnce.Do(func() {
		// Windows does not deliver os.Interrupt to hidden consoleless processes;
		// terminate via Job Object / Process.Kill directly to avoid a 5s stall.
		p.mu.Lock()
		handle := p.job
		p.job = 0
		p.mu.Unlock()
		if handle != 0 {
			closeJobHandle(handle, true)
		} else if err := p.cmd.Process.Kill(); err != nil && !errors.Is(err, os.ErrProcessDone) {
			result = fmt.Errorf("force stop mihomo: %w", err)
			return
		}
		select {
		case <-p.exit:
		case <-time.After(3 * time.Second):
			_ = p.cmd.Process.Kill()
			select {
			case <-p.exit:
			case <-time.After(2 * time.Second):
				result = fmt.Errorf("timed out waiting for mihomo to stop")
			}
		}
	})
	return result
}

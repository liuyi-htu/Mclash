package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"sync"
	"syscall"
	"time"

	"golang.org/x/sys/windows"
)

func debugLoggingEnabled(paths appPaths) bool {
	return readSettings(paths)["debugLoggingEnabled"] == true
}

const configValidationTimeout = 60 * time.Second

func startCoreProcess(paths appPaths, executable, logPath, workingDir string, args []string) (*mihomoProcess, error) {
	logWriter := &debugLogWriter{paths: paths, path: logPath}
	cmd := exec.Command(executable, args...)
	cmd.Dir, cmd.Stdout, cmd.Stderr = workingDir, logWriter, logWriter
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
	coreExe := activeCoreExe(paths)
	if coreExe == "" {
		return fmt.Errorf("尚未安装任何内核，请先在「内核管理」中下载 mihomo 或 mclash")
	}
	if err := validateRegularNonEmpty(coreExe, ".exe"); err != nil {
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
	cmd := exec.CommandContext(ctx, coreExe, "-t", "-d", paths.DataDir, "-f", paths.Config)
	cmd.Dir = paths.DataDir
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	output, err := cmd.CombinedOutput()
	if err != nil {
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			if cmd.Process != nil {
				_ = cmd.Process.Kill()
			}
			return fmt.Errorf("configuration check timed out after %d seconds", int(configValidationTimeout.Seconds()))
		}
		return fmt.Errorf("configuration check failed: %w: %s", err, redactSensitiveLog(string(output)))
	}
	return nil
}

func startMihomo(paths appPaths) (*mihomoProcess, error) {
	coreExe := activeCoreExe(paths)
	if coreExe == "" {
		return nil, fmt.Errorf("尚未安装任何内核，请先在「内核管理」中下载 mihomo 或 mclash")
	}
	return startCoreProcess(paths, coreExe, paths.MihomoLog, paths.DataDir, []string{"-d", paths.DataDir, "-f", paths.Config})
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

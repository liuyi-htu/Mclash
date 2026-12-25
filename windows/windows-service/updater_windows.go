package main

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"

	"golang.org/x/sys/windows"
)

const (
	mihomoReleaseAPI    = "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest"
	maxCoreArchiveBytes = 200 << 20
	maxCoreBinaryBytes  = 150 << 20
	versionCheckTimeout = 15 * time.Second
)

type coreUpdateInfo struct {
	CurrentVersion  string `json:"currentVersion"`
	LatestVersion   string `json:"latestVersion"`
	UpdateAvailable bool   `json:"updateAvailable"`
}

type githubRelease struct {
	TagName string `json:"tag_name"`
	Assets  []struct {
		Name               string `json:"name"`
		BrowserDownloadURL string `json:"browser_download_url"`
		Digest             string `json:"digest"`
	} `json:"assets"`
}

var versionPattern = regexp.MustCompile(`(?i)\bv?(\d+)\.(\d+)\.(\d+)\b`)

func coreUpdateHTTPClient(paths appPaths) (*http.Client, error) {
	status := queryServiceStatus(paths)
	var config []byte
	if status.State == "running" {
		var err error
		config, err = os.ReadFile(paths.Config)
		if err != nil {
			return nil, fmt.Errorf("读取运行配置：%w", err)
		}
	}
	return newCoreUpdateHTTPClient(status.State, string(config))
}

func appendUpdateLog(paths appPaths, format string, args ...any) {
	if !debugLoggingEnabled(paths) {
		return
	}
	if err := paths.ensureDataDirs(); err != nil {
		return
	}
	message := fmt.Sprintf("%s %s\n", time.Now().Format("2006-01-02 15:04:05"), fmt.Sprintf(format, args...))
	_ = appendBoundedLog(filepath.Join(paths.Logs, "update.log"), []byte(message))
}

func checkCoreUpdate(paths appPaths) (coreUpdateInfo, githubRelease, error) {
	client, err := coreUpdateHTTPClient(paths)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, err
	}
	defer client.CloseIdleConnections()
	return checkCoreRelease(paths, client)
}

func checkCoreRelease(paths appPaths, client *http.Client) (coreUpdateInfo, githubRelease, error) {
	current, err := readMihomoVersion(paths.MihomoExe)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, err
	}
	release, err := fetchLatestMihomoRelease(client)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, err
	}
	latest, err := normalizeVersion(release.TagName)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, fmt.Errorf("invalid official release version: %w", err)
	}
	comparison, err := compareVersions(current, latest)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, err
	}
	return coreUpdateInfo{
		CurrentVersion:  current,
		LatestVersion:   latest,
		UpdateAvailable: comparison < 0,
	}, release, nil
}

func acquireCoreUpdateLock(paths appPaths) (func(), error) {
	// Exclusive handle serializes core updates and service lifecycle mutations.
	lockPath, err := windows.UTF16PtrFromString(paths.MihomoExe + ".update.lock")
	if err != nil {
		return nil, err
	}
	lock, err := windows.CreateFile(lockPath, windows.GENERIC_READ|windows.GENERIC_WRITE,
		0, nil, windows.OPEN_ALWAYS, windows.FILE_ATTRIBUTE_NORMAL|windows.FILE_FLAG_DELETE_ON_CLOSE, 0)
	if err != nil {
		return nil, fmt.Errorf("cannot acquire core update lock (another operation may be running): %w", err)
	}
	return func() { _ = windows.CloseHandle(lock) }, nil
}

func updateCore(paths appPaths) error {
	releaseLock, err := acquireCoreUpdateLock(paths)
	if err != nil {
		return err
	}
	defer releaseLock()

	client, err := coreUpdateHTTPClient(paths)
	if err != nil {
		return err
	}
	defer client.CloseIdleConnections()
	info, release, err := checkCoreRelease(paths, client)
	if err != nil {
		return err
	}
	if !info.UpdateAvailable {
		appendUpdateLog(
			paths,
			"[mihomo] 当前内核已是官方最新版，无需更新：当前=%s，官方=%s",
			info.CurrentVersion,
			info.LatestVersion,
		)
		return nil
	}
	wantedName := "mihomo-windows-amd64-compatible-v" + info.LatestVersion + ".zip"
	var downloadURL, digest string
	for _, asset := range release.Assets {
		if strings.EqualFold(asset.Name, wantedName) {
			downloadURL = asset.BrowserDownloadURL
			digest = asset.Digest
			break
		}
	}
	if downloadURL == "" {
		return fmt.Errorf("official release does not contain %s", wantedName)
	}
	if !strings.HasPrefix(strings.ToLower(digest), "sha256:") {
		return fmt.Errorf("official release asset has no SHA-256 digest")
	}
	expected, err := hex.DecodeString(strings.TrimPrefix(strings.ToLower(digest), "sha256:"))
	if err != nil {
		return fmt.Errorf("decode official SHA-256 digest: %w", err)
	}

	// Keep temporary archive and binary inside admin-protected BaseDir.
	archiveFile, err := os.CreateTemp(paths.BaseDir, "mihomo-update-*.zip")
	if err != nil {
		return fmt.Errorf("create update archive temp file: %w", err)
	}
	archivePath := archiveFile.Name()
	_ = archiveFile.Close()
	defer os.Remove(archivePath)

	actual, err := downloadCoreArchiveToFile(client, downloadURL, archivePath)
	if err != nil {
		return err
	}
	if !bytes.Equal(actual, expected) {
		return fmt.Errorf("downloaded mihomo SHA-256 does not match the official digest")
	}

	temporary := paths.MihomoExe + ".update"
	_ = os.Remove(temporary)
	if err := extractMihomoExecutableToFile(archivePath, temporary); err != nil {
		_ = os.Remove(temporary)
		return err
	}
	defer os.Remove(temporary)

	// Verify candidate binary version BEFORE stopping the running service.
	candidateVersion, verifyErr := readMihomoVersion(temporary)
	if verifyErr != nil || candidateVersion != info.LatestVersion {
		return fmt.Errorf("downloaded mihomo failed pre-swap version verification: got %q: %v", candidateVersion, verifyErr)
	}
	return activateCoreUpdate(paths, "mihomo", paths.MihomoExe, temporary, info.LatestVersion, readMihomoVersion)
}

var (
	queryServiceStatus = queryStatus
	stopProxyService   = stopServiceUnlocked
	startProxyService  = startServiceUnlocked
	verifyUpdatedCore  = waitForCoreReady
)

// activateCoreUpdate is called only after the update has been fully downloaded,
// verified, extracted, and written to temporary. This keeps the proxy online
// during the slow network operation and limits downtime to the file swap.
func activateCoreUpdate(
	paths appPaths,
	name, target, temporary, latestVersion string,
	readVersion func(string) (string, error),
) error {
	status := queryServiceStatus(paths)
	if status.State == "start_pending" || status.State == "stop_pending" {
		return fmt.Errorf("cannot update %s while the Mclash service is changing state", name)
	}
	wasRunning := status.State == "running"
	if wasRunning {
		appendUpdateLog(paths, "[%s] 下载及校验完成，正在停止代理", name)
		if err := stopProxyService(); err != nil {
			return fmt.Errorf("stop proxy before replacing %s: %w", name, err)
		}
	}

	backup := target + ".backup"
	_ = os.Remove(backup)
	if err := os.Rename(target, backup); err != nil {
		return restartAfterUpdateFailure(paths, name, wasRunning, fmt.Errorf("back up current %s: %w", name, err))
	}
	if err := os.Rename(temporary, target); err != nil {
		_ = os.Rename(backup, target)
		return restartAfterUpdateFailure(paths, name, wasRunning, fmt.Errorf("activate updated %s: %w", name, err))
	}

	installed, verifyErr := readVersion(target)
	if verifyErr != nil || installed != latestVersion {
		_ = os.Remove(target)
		_ = os.Rename(backup, target)
		return restartAfterUpdateFailure(
			paths,
			name,
			wasRunning,
			fmt.Errorf("updated %s failed version verification: got %q: %v", name, installed, verifyErr),
		)
	}

	if wasRunning {
		appendUpdateLog(paths, "[%s] 内核替换完成，正在重启代理", name)
		err := startProxyService(paths)
		if err == nil {
			err = verifyUpdatedCore(paths, latestVersion)
		}
		if err != nil {
			status := queryServiceStatus(paths)
			if status.State != "stopped" && status.State != "not_installed" {
				if stopErr := stopProxyService(); stopErr != nil {
					return fmt.Errorf("new core failed readiness: %w; cannot stop for rollback: %v; backup retained at %s", err, stopErr, backup)
				}
			}
			if removeErr := os.Remove(target); removeErr != nil {
				return fmt.Errorf("updated core failed: %w; cannot remove new core: %v; backup retained at %s", err, removeErr, backup)
			}
			if restoreErr := os.Rename(backup, target); restoreErr != nil {
				return fmt.Errorf("updated core failed: %w; cannot restore backup: %v", err, restoreErr)
			}
			restartErr := startProxyService(paths)
			if restartErr != nil {
				return fmt.Errorf("start proxy with updated %s: %w; rolled back but failed to restart old core: %v", name, err, restartErr)
			}
			return fmt.Errorf("start proxy with updated %s: %w; rolled back to the previous core", name, err)
		}
	}
	_ = os.Remove(backup)
	return nil
}

func restartAfterUpdateFailure(paths appPaths, name string, wasRunning bool, updateErr error) error {
	if !wasRunning {
		return updateErr
	}
	if err := startProxyService(paths); err != nil {
		return fmt.Errorf("%w; also failed to restart proxy with the previous %s core: %v", updateErr, name, err)
	}
	return updateErr
}

func fetchLatestMihomoRelease(client *http.Client) (githubRelease, error) {
	var lastErr error
	for attempt := 1; attempt <= 3; attempt++ {
		ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, mihomoReleaseAPI, nil)
		if err != nil {
			cancel()
			return githubRelease{}, err
		}
		req.Header.Set("Accept", "application/vnd.github+json")
		req.Header.Set("User-Agent", "Mclash-Windows")
		response, err := client.Do(req)
		if err == nil && response.StatusCode == http.StatusOK {
			var release githubRelease
			decodeErr := json.NewDecoder(io.LimitReader(response.Body, 4<<20)).Decode(&release)
			response.Body.Close()
			cancel()
			if decodeErr != nil {
				return githubRelease{}, fmt.Errorf("decode official mihomo release: %w", decodeErr)
			}
			return release, nil
		}
		if response != nil {
			lastErr = fmt.Errorf("HTTP %d", response.StatusCode)
			response.Body.Close()
		} else {
			lastErr = err
		}
		cancel()
		if attempt < 3 {
			time.Sleep(time.Duration(attempt) * time.Second)
		}
	}
	return githubRelease{}, fmt.Errorf("query official mihomo release: %w", lastErr)
}

func downloadCoreArchiveToFile(client *http.Client, url, destination string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "Mclash-Windows")
	response, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("download mihomo update: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("download mihomo update: HTTP %d", response.StatusCode)
	}
	out, err := os.OpenFile(destination, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return nil, fmt.Errorf("open update archive destination: %w", err)
	}
	hasher := sha256.New()
	limited := io.LimitReader(response.Body, maxCoreArchiveBytes+1)
	written, copyErr := io.Copy(io.MultiWriter(out, hasher), limited)
	syncErr := out.Sync()
	closeErr := out.Close()
	if copyErr != nil {
		return nil, fmt.Errorf("read mihomo update: %w", copyErr)
	}
	if written > maxCoreArchiveBytes {
		return nil, fmt.Errorf("mihomo update archive exceeds maximum allowed size")
	}
	if syncErr != nil {
		return nil, fmt.Errorf("sync mihomo update archive: %w", syncErr)
	}
	if closeErr != nil {
		return nil, fmt.Errorf("close mihomo update archive: %w", closeErr)
	}
	return hasher.Sum(nil), nil
}

func extractMihomoExecutableToFile(archivePath, destination string) error {
	reader, err := zip.OpenReader(archivePath)
	if err != nil {
		return fmt.Errorf("open mihomo update archive: %w", err)
	}
	defer reader.Close()
	for _, file := range reader.File {
		if !strings.HasSuffix(strings.ToLower(filepath.Base(file.Name)), ".exe") {
			continue
		}
		stream, err := file.Open()
		if err != nil {
			return err
		}
		out, err := os.OpenFile(destination, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o755)
		if err != nil {
			stream.Close()
			return fmt.Errorf("write updated mihomo: %w", err)
		}
		written, copyErr := io.Copy(out, io.LimitReader(stream, maxCoreBinaryBytes+1))
		streamCloseErr := stream.Close()
		syncErr := out.Sync()
		outCloseErr := out.Close()
		if copyErr != nil {
			return copyErr
		}
		if streamCloseErr != nil {
			return streamCloseErr
		}
		if written == 0 {
			return fmt.Errorf("mihomo executable in update archive is empty")
		}
		if written > maxCoreBinaryBytes {
			return fmt.Errorf("mihomo executable in update archive exceeds maximum allowed size")
		}
		if syncErr != nil {
			return syncErr
		}
		if outCloseErr != nil {
			return outCloseErr
		}
		return nil
	}
	return fmt.Errorf("mihomo update archive contains no executable")
}

func readMihomoVersion(path string) (string, error) {
	if err := validateRegularNonEmpty(path, ".exe"); err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), versionCheckTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, path, "-v")
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	output, err := cmd.CombinedOutput()
	if err != nil {
		return "", fmt.Errorf("read mihomo version: %w", err)
	}
	return normalizeVersion(string(output))
}

func normalizeVersion(value string) (string, error) {
	match := versionPattern.FindStringSubmatch(value)
	if match == nil {
		return "", fmt.Errorf("version not found in %q", strings.TrimSpace(value))
	}
	return strings.Join(match[1:4], "."), nil
}

func compareVersions(left, right string) (int, error) {
	parse := func(value string) ([3]int, error) {
		var result [3]int
		parts := strings.Split(value, ".")
		if len(parts) != 3 {
			return result, fmt.Errorf("invalid semantic version %q", value)
		}
		for i, part := range parts {
			number, err := strconv.Atoi(part)
			if err != nil {
				return result, fmt.Errorf("invalid semantic version %q", value)
			}
			result[i] = number
		}
		return result, nil
	}
	l, err := parse(left)
	if err != nil {
		return 0, err
	}
	r, err := parse(right)
	if err != nil {
		return 0, err
	}
	for i := range l {
		if l[i] < r[i] {
			return -1, nil
		}
		if l[i] > r[i] {
			return 1, nil
		}
	}
	return 0, nil
}

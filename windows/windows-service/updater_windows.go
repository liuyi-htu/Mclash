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
	mihomoReleaseAPI       = "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest"
	defaultCoreDownloadURL = "https://github.com/MetaCubeX/mihomo/releases/latest"
	defaultCoreMirrorURL   = "https://v6.gh-proxy.org/"
	maxCoreArchiveBytes    = 200 << 20
	maxCoreBinaryBytes     = 150 << 20
	versionCheckTimeout    = 15 * time.Second
)

type coreUpdateOptions struct {
	CoreID      string
	DownloadURL string
	MirrorURL   string
	UseMirror   bool
}

func installedCores(paths appPaths) []string {
	result := []string{}
	if coreInstalled(paths, "mihomo") {
		result = append(result, "mihomo")
	}
	entries, err := os.ReadDir(paths.CoresDir)
	if err != nil {
		return result
	}
	for _, entry := range entries {
		if !entry.IsDir() {
			continue
		}
		id, err := safeCoreID(entry.Name())
		if err != nil || id == "mihomo" {
			continue
		}
		if coreInstalled(paths, id) {
			result = append(result, id)
		}
	}
	return result
}

func writeFileAtomic(path string, data []byte) error {
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func selectCore(paths appPaths, rawID string) error {
	id, err := safeCoreID(rawID)
	if err != nil {
		return err
	}
	if !coreInstalled(paths, id) {
		return fmt.Errorf("内核 %s 尚未安装，请先在「内核管理」中下载", id)
	}
	previous := activeCoreID(paths)
	if err := paths.ensureDataDirs(); err != nil {
		return err
	}
	status := queryServiceStatus(paths)
	if status.State == "start_pending" || status.State == "stop_pending" {
		return fmt.Errorf("代理正在启动或停止，请稍后再切换内核")
	}
	if status.State == "running" {
		return fmt.Errorf("代理运行中不允许切换内核，请先停止代理")
	}
	if err := writeFileAtomic(paths.SelectedCoreFile, []byte(id)); err != nil {
		return err
	}
	if _, statErr := os.Stat(paths.Config); statErr == nil {
		if err := validateMihomoConfig(paths); err != nil {
			_ = writeFileAtomic(paths.SelectedCoreFile, []byte(previous))
			return err
		}
	}
	return nil
}

func deleteCore(paths appPaths, rawID string) error {
	id, err := safeCoreID(rawID)
	if err != nil {
		return err
	}
	if id == activeCoreID(paths) {
		return fmt.Errorf("不能删除当前正在使用的内核")
	}
	return os.RemoveAll(filepath.Join(paths.CoresDir, id))
}

func normalizeMirrorURL(raw string) (string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		trimmed = defaultCoreMirrorURL
	}
	if !strings.HasPrefix(trimmed, "https://") {
		return "", fmt.Errorf("加速下载地址必须使用 HTTPS")
	}
	if !strings.HasSuffix(trimmed, "/") {
		trimmed += "/"
	}
	return trimmed, nil
}

func isOfficialReleaseURL(raw string) bool {
	trimmed := strings.TrimSpace(raw)
	return trimmed == "" ||
		trimmed == defaultCoreDownloadURL ||
		trimmed == defaultCoreDownloadURL+"/" ||
		trimmed == mihomoReleaseAPI
}

func applyCoreMirror(targetURL string, opts coreUpdateOptions) (string, error) {
	if !opts.UseMirror {
		return targetURL, nil
	}
	mirror, err := normalizeMirrorURL(opts.MirrorURL)
	if err != nil {
		return "", err
	}
	if strings.HasPrefix(targetURL, mirror) {
		return targetURL, nil
	}
	return mirror + targetURL, nil
}

type coreUpdateInfo struct {
	CurrentVersion  string `json:"currentVersion"`
	LatestVersion   string `json:"latestVersion"`
	UpdateAvailable bool   `json:"updateAvailable"`
	IsPrerelease    bool   `json:"isPrerelease"`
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
var prereleasePattern = regexp.MustCompile(`(?i)\d+\.\d+\.\d+-[0-9A-Za-z.-]+|(?:^|[\s._-])(?:alpha|beta|rc|pre|preview|dev|nightly|canary)(?:[\s._-]*\d*)?(?:$|[\s._-])`)

func isPrereleaseVersion(raw string) bool {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" || trimmed == "未安装" || trimmed == "unknown" {
		return false
	}
	return prereleasePattern.MatchString(trimmed)
}

func coreUpdateHTTPClient(paths appPaths, useDirect bool) (*http.Client, error) {
	status := queryServiceStatus(paths)
	var config []byte
	if status.State == "running" && !useDirect {
		var err error
		config, err = os.ReadFile(paths.Config)
		if err != nil {
			return nil, fmt.Errorf("读取运行配置：%w", err)
		}
	}
	return newCoreUpdateHTTPClientWithMode(status.State, string(config), useDirect)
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
	return checkCoreUpdateWithOptions(paths, coreUpdateOptions{UseMirror: true})
}

func checkCoreUpdateWithOptions(paths appPaths, opts coreUpdateOptions) (coreUpdateInfo, githubRelease, error) {
	client, err := coreUpdateHTTPClient(paths, opts.UseMirror)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, err
	}
	defer client.CloseIdleConnections()
	return checkCoreReleaseWithOptions(paths, client, opts)
}

func checkCoreRelease(paths appPaths, client *http.Client) (coreUpdateInfo, githubRelease, error) {
	return checkCoreReleaseWithOptions(paths, client, coreUpdateOptions{})
}

func checkCoreReleaseWithOptions(paths appPaths, client *http.Client, opts coreUpdateOptions) (coreUpdateInfo, githubRelease, error) {
	coreID, err := safeCoreID(opts.CoreID)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, err
	}
	targetExe := coreExecutablePath(paths, coreID)
	current := "未安装"
	isPre := false
	if coreInstalled(paths, coreID) {
		if raw, rErr := readMihomoVersionRaw(targetExe); rErr == nil {
			isPre = isPrereleaseVersion(raw)
			if v, vErr := normalizeVersion(raw); vErr == nil {
				current = v
			}
		}
	}
	if coreID != "mihomo" || !isOfficialReleaseURL(opts.DownloadURL) {
		customURL := strings.TrimSpace(opts.DownloadURL)
		if customURL != "" && !strings.HasPrefix(customURL, "https://") {
			return coreUpdateInfo{}, githubRelease{}, fmt.Errorf("内核下载地址必须使用 HTTPS")
		}
		latest := "未配置地址"
		if customURL != "" {
			latest = "自定义地址"
		}
		return coreUpdateInfo{
			CurrentVersion:  current,
			LatestVersion:   latest,
			UpdateAvailable: customURL != "",
			IsPrerelease:    isPre,
		}, githubRelease{}, nil
	}
	release, err := fetchLatestMihomoReleaseWithOptions(client, opts)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, err
	}
	latest, err := normalizeVersion(release.TagName)
	if err != nil {
		return coreUpdateInfo{}, githubRelease{}, fmt.Errorf("invalid official release version: %w", err)
	}
	available := current == "未安装"
	if !available {
		comparison, cmpErr := compareVersions(current, latest)
		if cmpErr != nil {
			return coreUpdateInfo{}, githubRelease{}, cmpErr
		}
		available = comparison < 0
	}
	return coreUpdateInfo{
		CurrentVersion:  current,
		LatestVersion:   latest,
		UpdateAvailable: available,
		IsPrerelease:    isPre,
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
	return updateCoreWithOptions(paths, coreUpdateOptions{UseMirror: true})
}

func updateCoreWithOptions(paths appPaths, opts coreUpdateOptions) error {
	releaseLock, err := acquireCoreUpdateLock(paths)
	if err != nil {
		return err
	}
	defer releaseLock()

	client, err := coreUpdateHTTPClient(paths, opts.UseMirror)
	if err != nil {
		return err
	}
	defer client.CloseIdleConnections()
	info, release, err := checkCoreReleaseWithOptions(paths, client, opts)
	if err != nil {
		return err
	}
	coreID, err := safeCoreID(opts.CoreID)
	if err != nil {
		return err
	}
	targetExe := coreExecutablePath(paths, coreID)
	if err := os.MkdirAll(filepath.Dir(targetExe), 0o755); err != nil {
		return fmt.Errorf("create core directory: %w", err)
	}
	isActive := coreID == activeCoreID(paths)
	official := coreID == "mihomo" && isOfficialReleaseURL(opts.DownloadURL)
	var downloadURL string
	var expected []byte
	if official {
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
		var digest string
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
		expected, err = hex.DecodeString(strings.TrimPrefix(strings.ToLower(digest), "sha256:"))
		if err != nil {
			return fmt.Errorf("decode official SHA-256 digest: %w", err)
		}
	} else {
		downloadURL = strings.TrimSpace(opts.DownloadURL)
		if !strings.HasPrefix(downloadURL, "https://") {
			return fmt.Errorf("内核下载地址必须使用 HTTPS")
		}
	}
	downloadURL, err = applyCoreMirror(downloadURL, opts)
	if err != nil {
		return err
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
	if len(expected) > 0 && !bytes.Equal(actual, expected) {
		return fmt.Errorf("downloaded mihomo SHA-256 does not match the official digest")
	}

	temporary := targetExe + ".update"
	_ = os.Remove(temporary)
	if err := extractMihomoExecutableToFile(archivePath, temporary); err != nil {
		_ = os.Remove(temporary)
		return err
	}
	defer os.Remove(temporary)

	// Verify candidate binary version BEFORE stopping the running service.
	candidateVersion, verifyErr := readMihomoVersion(temporary)
	if verifyErr != nil {
		return fmt.Errorf("downloaded core failed pre-swap version verification: got %q: %v", candidateVersion, verifyErr)
	}
	if official && candidateVersion != info.LatestVersion {
		return fmt.Errorf("downloaded core failed pre-swap version verification: got %q, want %q", candidateVersion, info.LatestVersion)
	}
	if !isActive || !coreInstalled(paths, coreID) {
		backup := targetExe + ".backup"
		_ = os.Remove(backup)
		if coreInstalled(paths, coreID) {
			if err := os.Rename(targetExe, backup); err != nil {
				return fmt.Errorf("back up %s: %w", coreID, err)
			}
		}
		if err := os.Rename(temporary, targetExe); err != nil {
			_ = os.Rename(backup, targetExe)
			return fmt.Errorf("install %s: %w", coreID, err)
		}
		_ = os.Remove(backup)
		return nil
	}
	return activateCoreUpdate(paths, coreID, targetExe, temporary, candidateVersion, readMihomoVersion)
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
	return fetchLatestMihomoReleaseWithOptions(client, coreUpdateOptions{})
}

func fetchLatestMihomoReleaseWithOptions(client *http.Client, opts coreUpdateOptions) (githubRelease, error) {
	apiURL, err := applyCoreMirror(mihomoReleaseAPI, opts)
	if err != nil {
		return githubRelease{}, err
	}
	var lastErr error
	for attempt := 1; attempt <= 3; attempt++ {
		ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, apiURL, nil)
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
	if opts.UseMirror {
		// Retry once against the official API if the mirror rejects api.github.com.
		return fetchLatestMihomoReleaseWithOptions(client, coreUpdateOptions{UseMirror: false})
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

func readMihomoVersionRaw(path string) (string, error) {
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
	return string(output), nil
}

func readMihomoVersion(path string) (string, error) {
	raw, err := readMihomoVersionRaw(path)
	if err != nil {
		return "", err
	}
	return normalizeVersion(raw)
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

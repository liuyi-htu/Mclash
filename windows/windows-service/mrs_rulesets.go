package main

import (
	"bytes"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

var mrsZstdMagic = []byte{0x28, 0xb5, 0x2f, 0xfd}

// isValidMRSFile checks that path is a non-symlink regular file starting with Zstd magic.
func isValidMRSFile(path string) bool {
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() < int64(len(mrsZstdMagic)) {
		return false
	}
	file, err := os.Open(path)
	if err != nil {
		return false
	}
	defer file.Close()
	header := make([]byte, len(mrsZstdMagic))
	if _, err := io.ReadFull(file, header); err != nil {
		return false
	}
	return bytes.Equal(header, mrsZstdMagic)
}

// restoreBundledRulesets verifies installed default .mrs rulesets against the
// read-only bundled copies and atomically restores any missing or corrupted file.
func restoreBundledRulesets(paths appPaths) error {
	if paths.BundledRulesets == "" {
		return nil
	}
	entries, err := os.ReadDir(paths.BundledRulesets)
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return fmt.Errorf("read bundled rulesets: %w", err)
	}
	if err := rejectSymlinkPath(paths.Rulesets); err != nil {
		return err
	}
	if err := os.MkdirAll(paths.Rulesets, 0o755); err != nil {
		return fmt.Errorf("create rulesets directory: %w", err)
	}
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(strings.ToLower(entry.Name()), ".mrs") {
			continue
		}
		source := filepath.Join(paths.BundledRulesets, entry.Name())
		if !isValidMRSFile(source) {
			continue
		}
		target := filepath.Join(paths.Rulesets, entry.Name())
		if isValidMRSFile(target) {
			continue
		}
		if err := rejectSymlinkPath(target); err != nil {
			return err
		}
		if err := copyFileAtomic(source, target); err != nil {
			return fmt.Errorf("restore bundled ruleset %s: %w", entry.Name(), err)
		}
	}
	return nil
}

func rejectSymlinkPath(path string) error {
	if isReparsePoint(path) {
		return fmt.Errorf("refusing to operate on symbolic link or junction: %s", path)
	}
	info, err := os.Lstat(path)
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return err
	}
	if info.Mode()&os.ModeSymlink != 0 {
		return fmt.Errorf("refusing to operate on symbolic link: %s", path)
	}
	return nil
}

func copyFileAtomic(source, destination string) error {
	if err := os.MkdirAll(filepath.Dir(destination), 0o755); err != nil {
		return err
	}
	in, err := os.Open(source)
	if err != nil {
		return err
	}
	defer in.Close()
	tmp, err := os.CreateTemp(filepath.Dir(destination), "."+filepath.Base(destination)+".tmp-*")
	if err != nil {
		return err
	}
	tmpPath := tmp.Name()
	defer os.Remove(tmpPath)
	if _, err := io.Copy(tmp, in); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return replaceFileAtomic(tmpPath, destination)
}

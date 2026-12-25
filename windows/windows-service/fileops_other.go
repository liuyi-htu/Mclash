//go:build !windows

package main

import "os"

func replaceFileAtomic(fromPath, toPath string) error {
	return os.Rename(fromPath, toPath)
}

func isReparsePoint(path string) bool {
	info, err := os.Lstat(path)
	if err != nil {
		return false
	}
	return info.Mode()&os.ModeSymlink != 0
}

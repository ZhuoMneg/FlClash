//go:build !windows

package core

import "os"

func helperPathGuardEnabled() bool { return false }

func prepareConfinedHome(path string) (string, error) { return path, nil }

func readPrivilegedFile(path string) ([]byte, error) { return os.ReadFile(path) }

func validateConfigPath(string, bool, bool) error { return nil }

func ensureConfinedDirectory(string) error { return os.ErrPermission }

func writeConfinedTemp(string, string, string, confinedWrite) (string, error) {
	return "", os.ErrPermission
}

func clearConfinedDirectory(string) {}

func clearConfinedProvider(string, string) error { return os.ErrPermission }

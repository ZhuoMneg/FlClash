package core

import (
	"os"
	"testing"

	"github.com/metacubex/mihomo/component/profile/cachefile"
	"github.com/metacubex/mihomo/constant"
)

func TestMain(m *testing.M) {
	directory, err := os.MkdirTemp("", "flclash-core-test-cache-")
	if err != nil {
		panic(err)
	}
	previous := constant.Path.HomeDir()
	constant.SetHomeDir(directory)
	cache := cachefile.Cache()
	constant.SetHomeDir(previous)
	result := m.Run()
	if cache.DB != nil {
		_ = cache.Close()
	}
	if err := os.RemoveAll(directory); err != nil {
		result = 1
	}
	os.Exit(result)
}

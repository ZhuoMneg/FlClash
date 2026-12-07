package core

import (
	"errors"
	"testing"

	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/listener"
)

func TestCheckTunStarted(t *testing.T) {
	for _, tc := range []struct {
		name       string
		requested  bool
		actual     bool
		wantFailed bool
	}{
		{name: "disabled", requested: false, actual: false},
		{name: "started", requested: true, actual: true},
		{name: "failed", requested: true, actual: false, wantFailed: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			cfg := &config.Config{General: &config.General{}}
			cfg.General.Tun.Enable = tc.requested
			err := checkTunStarted(cfg, tc.actual)
			if tc.wantFailed {
				var methodErr *MethodError
				if !errors.As(err, &methodErr) || methodErr.Code != "tun_start_failed" {
					t.Fatalf("got error %v, want tun_start_failed", err)
				}
				if cfg.General.Tun.Enable {
					t.Fatal("failed TUN remained enabled")
				}
			} else if err != nil || cfg.General.Tun.Enable != tc.requested {
				t.Fatalf("got error %v and enabled %v", err, cfg.General.Tun.Enable)
			}
		})
	}
}

type fakeInboundListener struct {
	listening bool
	closed    bool
}

func (f *fakeInboundListener) Name() string            { return "test" }
func (f *fakeInboundListener) Address() string         { return "" }
func (f *fakeInboundListener) RawAddress() string      { return "" }
func (f *fakeInboundListener) Config() C.InboundConfig { return nil }
func (f *fakeInboundListener) Listen(C.Tunnel) error   { f.listening = true; return nil }
func (f *fakeInboundListener) Close() error            { f.closed = true; return nil }

func TestStopListenerClosesCustomInbound(t *testing.T) {
	fake := &fakeInboundListener{}
	listener.PatchInboundListeners(map[string]C.InboundListener{"test": fake}, nil, true)
	if !fake.listening {
		t.Fatal("custom inbound was not registered")
	}
	handleStopListener()
	if !fake.closed {
		t.Fatal("stop did not close the custom inbound")
	}
}

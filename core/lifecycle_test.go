package core

import (
	"testing"

	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/listener"
)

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

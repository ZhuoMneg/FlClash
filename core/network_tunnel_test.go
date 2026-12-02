package core

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"reflect"
	"runtime"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/metacubex/mihomo/component/resolver"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"go.yaml.in/yaml/v3"
)

func testTunnelConfig() NetworkTunnelConfig {
	key := base64.StdEncoding.EncodeToString(make([]byte, 32))
	return NetworkTunnelConfig{Enabled: true, Extension: true, Host: "192.0.2.10", Port: 27034, Pin: strings.Repeat("a", 64), Token: strings.Repeat("t", 48), PrivateKey: key, PublicKey: key, IP: "10.203.77.2", IPv6: "fd42:203:77::2", DNS: "10.203.77.1"}
}

func TestTunnelIPv6SurvivesLiveConfigUpdate(t *testing.T) {
	withCurrentConfig(t, &config.Config{
		General:    &config.General{},
		Controller: &config.Controller{},
	})
	previousIPv6 := resolver.DisableIPv6
	t.Cleanup(func() {
		_ = configureNetworkTunnel(nil)
		resolver.DisableIPv6 = previousIPv6
	})
	cfg := testTunnelConfig()
	cfg.Enabled = false
	if err := configureNetworkTunnel(&cfg); err != nil {
		t.Fatal(err)
	}
	disable := false
	if err := updateConfig(&UpdateParams{IPv6: &disable}); err != nil {
		t.Fatal(err)
	}
	if !currentConfig.General.IPv6 || resolver.DisableIPv6 {
		t.Fatal("live settings disabled IPv6 required by the extension")
	}
	cfg.Extension = false
	if err := configureNetworkTunnel(&cfg); err != nil {
		t.Fatal(err)
	}
	if err := updateConfig(&UpdateParams{IPv6: &disable}); err != nil {
		t.Fatal(err)
	}
	if currentConfig.General.IPv6 || !resolver.DisableIPv6 {
		t.Fatal("IPv6 setting did not apply with the extension off")
	}
}

func TestNetworkTunnelLegacyConfig(t *testing.T) {
	c := testTunnelConfig()
	data, err := json.Marshal(c)
	if err != nil {
		t.Fatal(err)
	}
	var decoded NetworkTunnelConfig
	if err := json.Unmarshal(data, &decoded); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(data), `"fallbacks"`) || !reflect.DeepEqual(decoded, c) {
		t.Fatal("legacy config did not round-trip")
	}
	if err := decoded.validate(); err != nil {
		t.Fatal(err)
	}
}

func TestNetworkTunnelFallbackValidation(t *testing.T) {
	c := testTunnelConfig()
	var directory NetworkTunnelDirectory
	data := `{"host":"198.51.100.20","pin":"` + c.Pin + `"}`
	if err := json.Unmarshal([]byte(data), &directory); err != nil {
		t.Fatal(err)
	}
	if directory.Port != 27034 || directory.Token != "" {
		t.Fatal("wrong fallback defaults")
	}
	c.Fallbacks = []NetworkTunnelDirectory{directory, directory, directory, directory}
	if err := c.validate(); err != nil {
		t.Fatal(err)
	}
	c.Fallbacks = append(c.Fallbacks, directory)
	if c.validate() == nil {
		t.Fatal("accepted five fallbacks")
	}
	for _, item := range []struct {
		name   string
		modify func(*NetworkTunnelDirectory)
	}{
		{"private host", func(d *NetworkTunnelDirectory) { d.Host = "192.168.1.1" }},
		{"noncanonical IPv4", func(d *NetworkTunnelDirectory) { d.Host = "198.051.100.20" }},
		{"zero port", func(d *NetworkTunnelDirectory) { d.Port = 0 }},
		{"port out of range", func(d *NetworkTunnelDirectory) { d.Port = 65536 }},
		{"bad pin", func(d *NetworkTunnelDirectory) { d.Pin = strings.Repeat("x", 64) }},
		{"short token", func(d *NetworkTunnelDirectory) { d.Token = strings.Repeat("é", 39) }},
		{"long token", func(d *NetworkTunnelDirectory) { d.Token = strings.Repeat("t", 513) }},
		{"line break", func(d *NetworkTunnelDirectory) { d.Token = c.Token + "\r" }},
	} {
		t.Run(item.name, func(t *testing.T) {
			invalid := directory
			item.modify(&invalid)
			c.Fallbacks = []NetworkTunnelDirectory{invalid}
			if c.validate() == nil {
				t.Fatal("accepted invalid fallback")
			}
		})
	}
}

func TestTunnelValidation(t *testing.T) {
	c := testTunnelConfig()
	if err := c.validate(); err != nil {
		t.Fatal(err)
	}
	for _, modify := range []func(*NetworkTunnelConfig){
		func(c *NetworkTunnelConfig) { c.Host = "127.0.0.1" }, func(c *NetworkTunnelConfig) { c.Host = "100.64.1.1" },
		func(c *NetworkTunnelConfig) { c.Token += "\n" }, func(c *NetworkTunnelConfig) { c.PrivateKey = "bad" },
		func(c *NetworkTunnelConfig) { c.DNS = "not-an-ip" }, func(c *NetworkTunnelConfig) { c.IPv6 = "1.1.1.1" },
	} {
		bad := c
		modify(&bad)
		if bad.validate() == nil {
			t.Fatal("accepted invalid config")
		}
	}
	for _, address := range []string{"10.0.0.1", "172.28.215.8", "100.127.1.1", "0.1.1.1", "198.18.1.1", "::1"} {
		if publicTunnelIPv4(netip.MustParseAddr(address)) {
			t.Fatalf("accepted non-public endpoint %s", address)
		}
	}
}

func TestTunnelExtensionPreservesChainsAndDirectRules(t *testing.T) {
	raw := config.DefaultRawConfig()
	raw.Proxy = []map[string]any{
		{"name": "first", "type": "ss", "dialer-proxy": "second"},
		{"name": "second", "type": "ss", "dialer-proxy": "direct-upstream"},
		{"name": "direct-upstream", "type": "direct"},
	}
	raw.ProxyGroup = []map[string]any{{"name": "select", "type": "select", "proxies": []string{"first", "second", "DIRECT"}, "include-all": true}}
	raw.Rule = []string{"DOMAIN,baidu.com,DIRECT", "MATCH,select"}
	c := testTunnelConfig()
	if err := extendNetworkTunnel(raw, &c); err != nil {
		t.Fatal(err)
	}
	if raw.Proxy[0]["dialer-proxy"] != "second" || raw.Proxy[1]["dialer-proxy"] != networkTunnelName {
		t.Fatal("lost node chain")
	}
	if raw.Rule[len(raw.Rule)-2] != "DOMAIN,baidu.com,DIRECT" {
		t.Fatal("lost direct rule")
	}
	if !strings.Contains(raw.ProxyGroup[0]["exclude-filter"].(string), networkTunnelName) {
		t.Fatal("WG included in normal group")
	}
	if raw.Proxy[3]["server"] != "127.0.0.1" {
		t.Fatal("WG does not use loopback bridge")
	}
	if extendNetworkTunnel(raw, &c) == nil {
		t.Fatal("old extension was accepted")
	}
	c.Extension = false
	if err := extendNetworkTunnel(raw, &c); err != nil {
		t.Fatal(err)
	}
}

func TestTunnelRejectsLeakingAndCyclicDialers(t *testing.T) {
	for _, members := range [][]string{{"DIRECT"}, {"node"}, {"missing"}} {
		raw := config.DefaultRawConfig()
		raw.Proxy = []map[string]any{{"name": "node", "type": "socks5", "server": "127.0.0.1", "port": 9, "dialer-proxy": "upstream"}}
		raw.ProxyGroup = []map[string]any{{"name": "upstream", "type": "select", "proxies": members}}
		c := testTunnelConfig()
		if err := extendNetworkTunnel(raw, &c); err != nil {
			t.Fatal(err)
		}
		cfg, err := config.ParseRawConfig(raw)
		if err != nil {
			continue
		}
		err = validateTunnelChains(raw, cfg)
		closeNetworkTunnelCandidate(cfg)
		if err == nil {
			t.Fatalf("accepted bad dialer %v", members)
		}
	}
}

func tunnelChainTestRaw() *config.RawConfig {
	raw := config.DefaultRawConfig()
	raw.Proxy = []map[string]any{
		{"name": "node", "type": "socks5", "server": "127.0.0.1", "port": 9, "dialer-proxy": "upstream"},
		{"name": "upstream-node", "type": "http", "server": "127.0.0.1", "port": 10},
	}
	raw.Rule = []string{"MATCH,node"}
	return raw
}

func parseTunnelChainTest(t *testing.T, raw *config.RawConfig) *config.Config {
	t.Helper()
	c := testTunnelConfig()
	if err := extendNetworkTunnel(raw, &c); err != nil {
		t.Fatal(err)
	}
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { closeNetworkTunnelCandidate(cfg) })
	return cfg
}

func TestTunnelUsesFilteredDialerGroupMembers(t *testing.T) {
	for _, options := range []map[string]any{
		{"include-all": true, "filter": "^upstream-node$"},
		{"include-all-proxies": true, "exclude-filter": "^node$"},
		{"include-all-proxies": true, "exclude-type": "socks5"},
		{"proxies": []string{"upstream-node", "DIRECT"}, "exclude-filter": "^DIRECT$"},
		{"include-all": true, "filter": "^upstream-node$", "exclude-filter": "^unused-a$`^unused-b$"},
	} {
		raw := tunnelChainTestRaw()
		group := map[string]any{"name": "upstream", "type": "select"}
		for key, value := range options {
			group[key] = value
		}
		raw.ProxyGroup = []map[string]any{group}
		cfg := parseTunnelChainTest(t, raw)
		if err := validateTunnelChains(raw, cfg); err != nil {
			t.Fatalf("rejected filtered group %v: %v", options, err)
		}
	}
}

func TestTunnelAllowsRematchOnlyOutsideDialerChains(t *testing.T) {
	for _, asDialer := range []bool{false, true} {
		raw := tunnelChainTestRaw()
		raw.Proxy = append(raw.Proxy, map[string]any{"name": "again", "type": "rematch", "target-rematch-name": "next"})
		raw.Proxy[0]["dialer-proxy"] = "upstream-node"
		if asDialer {
			raw.Proxy[0]["dialer-proxy"] = "again"
		}
		cfg := parseTunnelChainTest(t, raw)
		err := validateTunnelChains(raw, cfg)
		if (err != nil) != asDialer {
			t.Fatalf("rematch as dialer = %v: %v", asDialer, err)
		}
	}
}

func TestTunnelDisabledBlocksOnlyRulesWhoseOutboundIsMissing(t *testing.T) {
	const inherited = "IP-CIDR,192.0.2.25/32," + networkTunnelName + ",no-resolve"
	const added = "DOMAIN," + networkTunnelName + "," + networkTunnelName
	const sub = "MATCH," + networkTunnelName
	for _, withBase := range []bool{false, true} {
		for _, declared := range []string{"missing", "proxy", "group"} {
			t.Run(fmt.Sprintf("base=%t/%s", withBase, declared), func(t *testing.T) {
				previous := C.Path.HomeDir()
				C.SetHomeDir(t.TempDir())
				t.Cleanup(func() { C.SetHomeDir(previous) })
				raw := config.DefaultRawConfig()
				raw.Proxy = []map[string]any{{"name": "node", "type": "direct"}}
				switch declared {
				case "proxy":
					raw.Proxy = append(raw.Proxy, map[string]any{"name": networkTunnelName, "type": "direct"})
				case "group":
					raw.ProxyGroup = []map[string]any{{"name": networkTunnelName, "type": "select", "proxies": []string{"node"}}}
				}
				raw.Rule = []string{inherited, "MATCH,node"}
				raw.SubRules = map[string][]string{"inner": {sub}}
				if !withBase {
					raw.Rule = append([]string{added}, raw.Rule...)
				}
				data, err := yaml.Marshal(raw)
				if err != nil {
					t.Fatal(err)
				}
				params := &SetupParams{}
				if withBase {
					tunnel := testTunnelConfig()
					tunnel.Extension = false
					params.NetworkTunnel = &tunnel
					original := writeBaseProfile(t, string(data))
					base, err := handleGetProfileBase(PathParams{Path: original})
					if err != nil {
						t.Fatal(err)
					}
					params.Base = &SetupBase{Path: original, Overlay: overlayOf(t, base, []string{added}, nil)}
				} else if err := os.WriteFile(runningConfigPath(), data, 0o600); err != nil {
					t.Fatal(err)
				}
				cfg, err := loadSetupConfig(params)
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { closeNetworkTunnelCandidate(cfg) })
				wantTarget := networkTunnelName
				if declared == "missing" {
					wantTarget = "REJECT"
				}
				if cfg.Proxies["node"] == nil || len(cfg.Rules) != 3 || cfg.Rules[0].Adapter() != wantTarget ||
					cfg.Rules[1].Adapter() != wantTarget || cfg.Rules[2].Adapter() != "node" ||
					cfg.SubRules["inner"][0].Adapter() != wantTarget {
					t.Fatalf("wrong applied rules: %v", ruleStrings(cfg))
				}
				persisted, err := readRawConfig(runningConfigPath())
				if err != nil {
					t.Fatal(err)
				}
				wantRules := []string{"DOMAIN," + networkTunnelName + "," + wantTarget, "IP-CIDR,192.0.2.25/32," + wantTarget + ",no-resolve", "MATCH,node"}
				if !reflect.DeepEqual(persisted.Rule, wantRules) || persisted.SubRules["inner"][0] != "MATCH,"+wantTarget {
					t.Fatalf("wrong persisted rules: %v, %v", persisted.Rule, persisted.SubRules)
				}
				if withBase {
					after, err := os.ReadFile(params.Base.Path)
					if err != nil || string(after) != string(data) {
						t.Fatalf("source profile changed: %v", err)
					}
				}
			})
		}
	}
}

func TestTunnelRejectsDirectEmptyGroupFallback(t *testing.T) {
	for _, options := range []map[string]any{
		{"proxies": []string{"upstream-node"}, "exclude-filter": "^upstream-node$"},
		{"proxies": []string{"upstream-node"}, "exclude-type": "http"},
		{"include-all": true, "filter": "^missing$"},
		{"proxies": []string{"upstream-node"}, "exclude-filter": "^upstream-node$", "empty-fallback": "DIRECT"},
	} {
		raw := tunnelChainTestRaw()
		group := map[string]any{"name": "upstream", "type": "select"}
		for key, value := range options {
			group[key] = value
		}
		raw.ProxyGroup = []map[string]any{group}
		cfg := parseTunnelChainTest(t, raw)
		if err := validateTunnelChains(raw, cfg); err == nil {
			t.Fatalf("accepted direct fallback for filtered group %v", options)
		}
	}
}

func TestTunnelAcceptsRejectEmptyGroupFallback(t *testing.T) {
	raw := tunnelChainTestRaw()
	raw.ProxyGroup = []map[string]any{{"name": "upstream", "type": "select", "proxies": []string{"upstream-node"}, "exclude-filter": "^upstream-node$", "empty-fallback": "REJECT"}}
	cfg := parseTunnelChainTest(t, raw)
	if err := validateTunnelChains(raw, cfg); err != nil {
		t.Fatal(err)
	}
}

func TestTunnelLoadRejectsUnsafeFallbackBeforeWriting(t *testing.T) {
	previous := C.Path.HomeDir()
	C.SetHomeDir(t.TempDir())
	t.Cleanup(func() { C.SetHomeDir(previous) })
	raw := tunnelChainTestRaw()
	raw.ProxyGroup = []map[string]any{{"name": "upstream", "type": "select", "proxies": []string{"upstream-node"}, "exclude-filter": "^upstream-node$"}}
	raw.Listeners = []map[string]any{{"name": "unstarted-tun", "type": "tun", "stack": "gvisor"}}
	data, err := json.Marshal(raw)
	if err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(runningConfigPath(), data, 0o600); err != nil {
		t.Fatal(err)
	}
	c := testTunnelConfig()
	params := &SetupParams{}
	params.NetworkTunnel = &c
	if _, err = loadSetupConfig(params); err == nil || !strings.Contains(err.Error(), "direct choice") {
		t.Fatalf("unsafe setup result: %v", err)
	}
	after, err := os.ReadFile(runningConfigPath())
	if err != nil || string(after) != string(data) {
		t.Fatalf("rejected setup changed its input: %v", err)
	}
}

func TestTunnelLoadPersistsCompleteConfig(t *testing.T) {
	for _, withBase := range []bool{false, true} {
		name := "running-config"
		if withBase {
			name = "profile-base"
		}
		t.Run(name, func(t *testing.T) {
			previous := C.Path.HomeDir()
			C.SetHomeDir(t.TempDir())
			t.Cleanup(func() { C.SetHomeDir(previous) })
			raw := config.DefaultRawConfig()
			raw.MixedPort = 7890
			raw.Proxy = []map[string]any{{"name": "home", "type": "socks5", "server": "10.203.77.1", "port": 7893}}
			raw.ProxyGroup = []map[string]any{{"name": "select", "type": "select", "proxies": []string{"home"}}}
			raw.Rule = []string{"DOMAIN,baidu.com,DIRECT", "MATCH,select"}
			data, err := yaml.Marshal(raw)
			if err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(runningConfigPath(), data, 0o600); err != nil {
				t.Fatal(err)
			}
			c := testTunnelConfig()
			params := &SetupParams{}
			params.NetworkTunnel = &c
			if withBase {
				path := writeBaseProfile(t, string(data))
				base, err := handleGetProfileBase(PathParams{Path: path})
				if err != nil {
					t.Fatal(err)
				}
				params.Base = &SetupBase{Path: path, Overlay: overlayOf(t, base, nil, nil)}
			}
			cfg, err := loadSetupConfig(params)
			if err != nil {
				t.Fatalf("load tunnel config: %v", err)
			}
			t.Cleanup(func() { closeNetworkTunnelCandidate(cfg) })
			if runtime.GOOS != "windows" {
				info, err := os.Stat(runningConfigPath())
				if err != nil {
					t.Fatalf("stat persisted tunnel config: %v", err)
				}
				if info.Mode().Perm() != 0o600 {
					t.Fatalf("persisted tunnel config mode = %v, want 0600", info.Mode().Perm())
				}
			}
			persisted, err := handleReadConfig(PathParams{Path: runningConfigPath()})
			if err != nil {
				t.Fatalf("read persisted tunnel config: %v", err)
			}
			if persisted.MixedPort != 7890 || len(persisted.Proxy) != 2 || len(persisted.ProxyGroup) != 1 {
				t.Fatalf("persisted config lost sections: port=%d proxies=%d groups=%d", persisted.MixedPort, len(persisted.Proxy), len(persisted.ProxyGroup))
			}
			if persisted.Proxy[0]["dialer-proxy"] != networkTunnelName || persisted.Proxy[1]["name"] != networkTunnelName {
				t.Fatal("persisted config lost WG proxy or dialer")
			}
			if !reflect.DeepEqual(persisted.Rule[len(persisted.Rule)-len(raw.Rule):], raw.Rule) {
				t.Fatalf("persisted config lost original rules: %v", persisted.Rule)
			}
			reloaded, err := config.ParseRawConfig(persisted)
			if err != nil {
				t.Fatalf("parse persisted config for reload: %v", err)
			}
			t.Cleanup(func() { closeNetworkTunnelCandidate(reloaded) })
			if reloaded.Proxies[networkTunnelName] == nil || reloaded.Proxies["home"] == nil {
				t.Fatal("persisted config cannot restore tunnel proxies")
			}
		})
	}
}

func TestTunnelDirectoryPinsAndRejectsStaleOrPrivateEndpoints(t *testing.T) {
	endpoint := tunnelEndpoint{IP: "203.0.113.30", Port: 15140, HandshakeAge: 1, ServerTime: time.Now().Unix()}
	token := strings.Repeat("t", 48)
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+token || r.URL.Path != "/v1/endpoint" {
			t.Error("wrong request")
		}
		_ = json.NewEncoder(w).Encode(endpoint)
	}))
	defer server.Close()
	host, port, _ := net.SplitHostPort(server.Listener.Addr().String())
	number, _ := strconv.Atoi(port)
	digest := sha256.Sum256(server.Certificate().Raw)
	c := NetworkTunnelConfig{Host: host, Port: number, Pin: hex.EncodeToString(digest[:]), Token: token}
	dial := (&net.Dialer{}).DialContext
	result, _, err := queryTunnelDirectory(context.Background(), c, dial)
	if err != nil || result.String() != "203.0.113.30:15140" {
		t.Fatalf("query: %v %v", result, err)
	}
	c.Pin = strings.Repeat("0", 64)
	if _, _, err = queryTunnelDirectory(context.Background(), c, dial); err == nil {
		t.Fatal("accepted wrong pin")
	}
	c.Pin = hex.EncodeToString(digest[:])
	endpoint.HandshakeAge = 201
	if _, _, err = queryTunnelDirectory(context.Background(), c, dial); err == nil {
		t.Fatal("accepted stale handshake")
	}
	endpoint.HandshakeAge = 1
	endpoint.IP = "192.168.6.1"
	if _, _, err = queryTunnelDirectory(context.Background(), c, dial); err == nil {
		t.Fatal("accepted private home endpoint")
	}
}

func TestNetworkTunnelDirectoryFailover(t *testing.T) {
	const primaryAddress = "192.0.2.10:27034"
	const fallbackAddress = "198.51.100.20:27035"
	for _, name := range []string{"primary succeeds", "HTTP 503", "wrong pin", "connection failure", "stale", "missing age", "null age", "timeout", "all fail"} {
		t.Run(name, func(t *testing.T) {
			c := testTunnelConfig()
			serveEndpoint := func(w http.ResponseWriter, r *http.Request, token string, age int64) {
				if r.Header.Get("Authorization") != "Bearer "+token || r.URL.Path != "/v1/endpoint" {
					t.Error("wrong directory request")
				}
				_ = json.NewEncoder(w).Encode(tunnelEndpoint{IP: "203.0.113.30", Port: 15140, HandshakeAge: age, ServerTime: time.Now().Unix()})
			}
			primary := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch name {
				case "HTTP 503", "all fail":
					w.WriteHeader(http.StatusServiceUnavailable)
				case "stale":
					serveEndpoint(w, r, c.Token, 201)
				case "missing age", "null age":
					response := map[string]any{"ip": "203.0.113.30", "port": 15140, "server_time": time.Now().Unix()}
					if name == "null age" {
						response["handshake_age"] = nil
					}
					_ = json.NewEncoder(w).Encode(response)
				case "timeout":
					<-r.Context().Done()
				default:
					serveEndpoint(w, r, c.Token, 0)
				}
			}))
			defer primary.Close()
			primaryPin := sha256.Sum256(primary.Certificate().Raw)
			c.Pin = hex.EncodeToString(primaryPin[:])
			if name == "wrong pin" {
				c.Pin = strings.Repeat("0", 64)
			}
			fallbackToken := ""
			if name == "wrong pin" {
				fallbackToken = strings.Repeat("f", 40)
			}
			fallback := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if name == "all fail" {
					w.WriteHeader(http.StatusBadGateway)
					return
				}
				token := fallbackToken
				if token == "" {
					token = c.Token
				}
				serveEndpoint(w, r, token, 1)
			}))
			defer fallback.Close()
			fallbackPin := sha256.Sum256(fallback.Certificate().Raw)
			directory := NetworkTunnelDirectory{Host: "198.51.100.20", Port: 27035, Pin: hex.EncodeToString(fallbackPin[:]), Token: fallbackToken}
			c.Fallbacks = []NetworkTunnelDirectory{directory}
			if name != "all fail" {
				c.Fallbacks = append(c.Fallbacks, directory)
			}

			dialer := &net.Dialer{}
			var attempts atomic.Int32
			dial := func(ctx context.Context, network, address string) (net.Conn, error) {

				attempt := attempts.Add(1)
				switch {
				case attempt == 1 && address == primaryAddress:
					if name == "connection failure" {
						return nil, errors.New("connection refused")
					}
					return dialer.DialContext(ctx, network, primary.Listener.Addr().String())
				case attempt == 2 && address == fallbackAddress:
					return dialer.DialContext(ctx, network, fallback.Listener.Addr().String())
				default:
					t.Errorf("unexpected directory attempt %d to %s", attempt, address)
					return nil, errors.New("unexpected directory")
				}
			}
			ctx, cancel := context.WithTimeout(context.Background(), 7*time.Second)
			defer cancel()
			result, index, err := queryTunnelDirectory(ctx, c, dial)
			if name == "all fail" {
				if err == nil || !strings.Contains(err.Error(), "directory 1: directory HTTP 503") || !strings.Contains(err.Error(), "directory 2: directory HTTP 502") {
					t.Fatalf("expected errors from both directories, got %v", err)
				}
			} else if err != nil || result.String() != "203.0.113.30:15140" {
				t.Fatalf("unexpected query result: %v, %v", result, err)
			}
			wantAttempts := int32(2)
			if name == "primary succeeds" {
				wantAttempts = 1
			}
			if err == nil && index != int(wantAttempts)-1 {
				t.Fatalf("used directory %d, want %d", index, wantAttempts-1)
			}
			if got := attempts.Load(); got != wantAttempts {
				t.Fatalf("queried %d directories, want %d", got, wantAttempts)
			}
		})
	}
}

func TestTunnelUDPBridgeStopsAndRejectsOtherSenders(t *testing.T) {
	listen := func() *net.UDPConn {
		conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = conn.Close() })
		return conn
	}
	local, outer, home, client, other := listen(), listen(), listen(), listen(), listen()
	ctx, cancel := context.WithCancel(context.Background())
	s := &networkTunnelSession{ctx: ctx, cancel: cancel, local: local, outer: outer, home: home.LocalAddr().(*net.UDPAddr).AddrPort()}
	s.launch("test local", s.receiveLocal)
	s.launch("test outer", func() { s.receiveOuter(outer) })
	defer s.stop()
	packet := make([]byte, 32)
	packet[0] = 4
	if _, err := client.WriteToUDP(packet, local.LocalAddr().(*net.UDPAddr)); err != nil {
		t.Fatal(err)
	}
	_ = home.SetReadDeadline(time.Now().Add(time.Second))
	buffer := make([]byte, 100)
	n, sender, err := home.ReadFromUDP(buffer)
	if err != nil || n != 32 {
		t.Fatalf("forward: %d %v", n, err)
	}
	_, _ = other.WriteToUDP(packet, sender)
	_ = client.SetReadDeadline(time.Now().Add(30 * time.Millisecond))
	if _, _, err = client.ReadFromUDP(buffer); err == nil {
		t.Fatal("accepted unsolicited sender")
	}
	_, _ = home.WriteToUDP(packet, sender)
	_ = client.SetReadDeadline(time.Now().Add(time.Second))
	if _, _, err = client.ReadFromUDP(buffer); err != nil {
		t.Fatal(err)
	}
	s.stop()
	received := s.received.Load()
	if received != 32 {
		t.Fatalf("reply count %d", received)
	}
	replacement, err := net.ListenUDP("udp4", local.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatal("listener leaked", err)
	}
	_ = replacement.Close()
}

type tunnelReadErrorPacketConn struct {
	net.PacketConn
	err    error
	closed bool
}

func (c *tunnelReadErrorPacketConn) ReadFrom([]byte) (int, net.Addr, error) {
	return 0, nil, c.err
}

func (c *tunnelReadErrorPacketConn) WriteTo([]byte, net.Addr) (int, error) {
	return 0, c.err
}

func (c *tunnelReadErrorPacketConn) Close() error {
	c.closed = true
	return nil
}

func TestTunnelUDPWriteErrorSchedulesRebind(t *testing.T) {
	local, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	client, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		_ = local.Close()
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = client.Close() })
	ctx, cancel := context.WithCancel(context.Background())
	outer := &tunnelReadErrorPacketConn{err: errors.New("adapter write failed")}
	s := &networkTunnelSession{
		ctx:     ctx,
		cancel:  cancel,
		local:   local,
		outer:   outer,
		home:    netip.MustParseAddrPort("119.39.89.123:15140"),
		refresh: make(chan struct{}, 1),
	}
	s.launch("test local write error", s.receiveLocal)
	defer s.stop()
	packet := make([]byte, 32)
	packet[0] = 4
	if _, err := client.WriteToUDP(packet, local.LocalAddr().(*net.UDPAddr)); err != nil {
		t.Fatal(err)
	}
	select {
	case <-s.refresh:
	case <-time.After(time.Second):
		t.Fatal("failed write did not request immediate rebind")
	}
	s.stop()
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.outer != nil || !outer.closed {
		t.Fatal("failed socket remained active after write error")
	}
	if !strings.Contains(s.lastError, "adapter write failed") {
		t.Fatalf("write error was not reported: %q", s.lastError)
	}
}

func TestTunnelNetworkChangedForcesRebind(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	outer := &tunnelReadErrorPacketConn{}
	s := &networkTunnelSession{
		ctx:           ctx,
		outer:         outer,
		physical:      "192.168.1.2",
		interfaceName: "Ethernet",
		refresh:       make(chan struct{}, 1),
	}
	networkTunnelState.Lock()
	previous := networkTunnelState.session
	networkTunnelState.session = s
	networkTunnelState.Unlock()
	t.Cleanup(func() {
		networkTunnelState.Lock()
		networkTunnelState.session = previous
		networkTunnelState.Unlock()
	})

	if _, exists := handleNetworkTunnelStatus()["home"]; exists {
		t.Fatal("an undiscovered peer must not be reported")
	}
	s.lastQuery = time.Now()
	s.lastReply.Store(s.lastQuery.Unix())
	s.directoryIndex = 1
	s.directoryActive = true
	if got := handleNetworkTunnelStatus()["directoryIndex"]; got != 1 {
		t.Fatalf("active directory = %v, want 1", got)
	}

	handleNetworkChanged()

	if _, exists := handleNetworkTunnelStatus()["directoryIndex"]; exists {
		t.Fatal("the previous directory must not remain active during rebind")
	}
	if _, exists := handleNetworkTunnelStatus()["lastReply"]; exists {
		t.Fatal("the previous interface reply must not be reported during rebind")
	}
	if s.outer != nil || !outer.closed || s.physical != "" || s.interfaceName != "" {
		t.Fatal("network change did not reset tunnel outer socket")
	}
	select {
	case <-s.refresh:
	default:
		t.Fatal("network change did not trigger tunnel refresh")
	}
}

func TestTunnelUDPReceiveErrorSchedulesRebind(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	outer := &tunnelReadErrorPacketConn{err: errors.New("adapter read failed")}
	s := &networkTunnelSession{ctx: ctx, outer: outer, refresh: make(chan struct{}, 1)}
	s.receiveOuter(outer)
	if s.outer != nil || !outer.closed {
		t.Fatal("failed socket remained active")
	}
	if !strings.Contains(s.lastError, "adapter read failed") {
		t.Fatalf("receive error was not reported: %q", s.lastError)
	}
	if s.errorCode != "interfaceBindFailed" {
		t.Fatalf("receive error code = %q, want interfaceBindFailed", s.errorCode)
	}
	select {
	case <-s.refresh:
	default:
		t.Fatal("failed socket did not request immediate rebind")
	}
}

func TestTunnelUDPReceiveErrorPreservesStopAndReplacement(t *testing.T) {
	for _, stopped := range []bool{false, true} {
		t.Run(strconv.FormatBool(stopped), func(t *testing.T) {
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			old := &tunnelReadErrorPacketConn{err: net.ErrClosed}
			current := net.PacketConn(old)
			if stopped {
				cancel()
			} else {
				current = &tunnelReadErrorPacketConn{}
			}
			s := &networkTunnelSession{ctx: ctx, outer: current, refresh: make(chan struct{}, 1), lastError: "unchanged"}
			s.receiveOuter(old)
			if s.outer != current || old.closed || s.lastError != "unchanged" {
				t.Fatal("intentional socket shutdown changed session state")
			}
			select {
			case <-s.refresh:
				t.Fatal("intentional socket shutdown requested rebind")
			default:
			}
		})
	}
}

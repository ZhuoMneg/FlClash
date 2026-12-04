package core

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/metacubex/mihomo/component/geodata"
	"github.com/metacubex/mihomo/component/geodata/router"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"google.golang.org/protobuf/proto"
)

func TestValidateEffectiveConfigUsesCandidateGeoData(t *testing.T) {
	home := t.TempDir()
	previousHome := constant.Path.HomeDir()
	previousMode := geodata.GeodataMode()
	previousLoader, previousMatcher := geodata.LoaderName(), geodata.SiteMatcherName()
	previousIP, previousSite := constant.GeoipName, constant.GeositeName
	t.Cleanup(func() {
		constant.SetHomeDir(previousHome)
		constant.GeoipName, constant.GeositeName = previousIP, previousSite
		geodata.SetGeodataMode(previousMode)
		geodata.SetLoader(previousLoader)
		geodata.SetSiteMatcher(previousMatcher)
	})
	constant.SetHomeDir(home)
	constant.GeoipName, constant.GeositeName = "active-ip", "active-site"
	geodata.SetLoader("memconservative")
	geodata.SetSiteMatcher("succinct")

	for name, data := range map[string]proto.Message{
		"GEOIP.dat": &router.GeoIPList{Entry: []*router.GeoIP{
			{CountryCode: "CN", Cidr: []*router.CIDR{{Ip: []byte{192, 0, 2, 0}, Prefix: 24}}},
		}},
		"GEOSITE.dat": &router.GeoSiteList{Entry: []*router.GeoSite{
			{CountryCode: "CN", Domain: []*router.Domain{{Type: router.Domain_Domain, Value: "example.test"}}},
		}},
	} {
		bytes, err := proto.Marshal(data)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(home, name), bytes, 0600); err != nil {
			t.Fatal(err)
		}
	}
	mmdb, err := os.ReadFile(filepath.Join("..", "assets", "data", "GEOIP.metadb"))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, "Country.mmdb"), mmdb, 0600); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name, loader, document, issue string
		dat                           bool
	}{
		{"dat rejects missing country", "standard", "rules: [\"GEOIP,absent,DIRECT\"]", "absent", true},
		{"dat accepts existing country", "memc", "rules: [\"GEOIP,!CN,DIRECT\"]", "", true},
		{"mmdb accepts unknown country", "standard", "rules: [\"SRC-GEOIP,absent,DIRECT\"]", "", false},
		{"nested source rule", "standard", "rules: [\"AND,((SRC-GEOIP,absent),(NETWORK,TCP)),DIRECT\"]", "absent", true},
		{"sub-rule", "standard", "sub-rules: {group: [\"GEOIP,absent,DIRECT\"]}", "absent", true},
		{"dns fallback", "standard", "dns: {fallback: [1.1.1.1], fallback-filter: {geoip: true, geoip-code: absent}}", "absent", true},
		{"sniffer", "standard", "sniffer: {skip-dst-address: ['geoip:CN,absent']}", "absent", true},
		{"geosite rule", "standard", "rules: [\"GEOSITE,CN,DIRECT\"]", "", true},
		{"dns geosite loader", "unavailable", "dns: {nameserver-policy: {'geosite:CN': 1.1.1.1}}", "unavailable", false},
		{"no geo dependency", "unavailable", "rules: [\"MATCH,DIRECT\"]", "", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			geodata.SetGeodataMode(!tc.dat)
			document := fmt.Sprintf("geodata-mode: %t\ngeodata-loader: %s\ngeosite-matcher: hybrid\n%s\n", tc.dat, tc.loader, tc.document)
			err := validateEffectiveConfig(document, nil)
			if tc.issue == "" && err != nil || tc.issue != "" && (err == nil || !strings.Contains(err.Error(), tc.issue)) {
				t.Fatalf("validation = %v, expected issue %q", err, tc.issue)
			}
			if geodata.GeodataMode() == tc.dat || geodata.LoaderName() != "memconservative" || geodata.SiteMatcherName() != "succinct" ||
				constant.GeoipName != "active-ip" || constant.GeositeName != "active-site" {
				t.Fatal("candidate changed live Geo settings or asset names")
			}
		})
	}

	t.Run("omitted mode uses MMDB even while DAT is active", func(t *testing.T) {
		geodata.SetGeodataMode(true)
		if err := validateEffectiveConfig("rules: ['GEOIP,absent,DIRECT']\n", nil); err != nil {
			t.Fatal(err)
		}
	})
	t.Run("candidate cannot borrow a cached country from an older database", func(t *testing.T) {
		constant.GeoipName = "GEOIP.dat"
		geodata.SetGeodataMode(true)
		geodata.ClearGeoIPCache()
		t.Cleanup(geodata.ClearGeoIPCache)
		if _, err := geodata.LoadGeoIPMatcher("CN"); err != nil {
			t.Fatal(err)
		}
		// The live matcher still holds CN after the Geo resource is replaced.
		empty, err := proto.Marshal(&router.GeoIPList{})
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(home, "GEOIP.dat"), empty, 0600); err != nil {
			t.Fatal(err)
		}
		if err := validateEffectiveConfig("geodata-mode: true\nrules: ['GEOIP,CN,DIRECT']\n", nil); err == nil {
			t.Fatal("preflight accepted the country cached by the running profile")
		}
		if _, err := geodata.LoadGeoIPMatcher("CN"); err != nil {
			t.Fatalf("preflight evicted the live matcher: %v", err)
		}
	})
}

func TestProfileGeoModeAtActivation(t *testing.T) {
	previousMode, previousHome := geodata.GeodataMode(), constant.Path.HomeDir()
	constant.SetHomeDir(t.TempDir())
	t.Cleanup(func() {
		geodata.SetGeodataMode(previousMode)
		constant.SetHomeDir(previousHome)
	})
	for _, tc := range []struct {
		name, setting string
		dat           bool
	}{
		{"omitted", "", false},
		{"explicit DAT", "geodata-mode: true\n", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			geodata.SetGeodataMode(!tc.dat)
			document := tc.setting + "proxies: [{name: home, type: socks5, server: 192.0.2.1, port: 1080}]\nrules: ['MATCH,home']\n"
			path := writeBaseProfile(t, document)
			raw, err := handleReadConfig(PathParams{Path: path})
			if err != nil || raw.GeodataMode != tc.dat {
				t.Fatalf("profile read returned mode %v, error %v", raw, err)
			}
			base, err := handleGetProfileBase(PathParams{Path: path})
			if err != nil {
				t.Fatal(err)
			}
			overlay := &SetupBase{Path: path, Overlay: overlayOf(t, base, nil, nil)}
			tunnel := testTunnelConfig()
			for _, setup := range []struct {
				name   string
				params *SetupParams
			}{
				{"direct", &SetupParams{}},
				{"overlay", &SetupParams{Base: overlay}},
				{"tunnel", &SetupParams{NetworkTunnel: &tunnel}},
				{"tunnel overlay", &SetupParams{NetworkTunnel: &tunnel, Base: overlay}},
			} {
				t.Run(setup.name, func(t *testing.T) {
					if err := os.WriteFile(runningConfigPath(), []byte(document), 0600); err != nil {
						t.Fatal(err)
					}
					cfg, err := loadSetupConfig(setup.params)
					if err != nil {
						t.Fatal(err)
					}
					t.Cleanup(func() { closeNetworkTunnelCandidate(cfg) })
					if cfg.General.GeodataMode != tc.dat {
						t.Fatalf("activation used DAT = %t, want %t", cfg.General.GeodataMode, tc.dat)
					}
				})
			}
			if config.DefaultRawConfig().GeodataMode != !tc.dat {
				t.Fatal("the standalone parser lost its active Geo mode default")
			}
		})
	}
}

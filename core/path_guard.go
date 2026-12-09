package core

import (
	"crypto/sha256"
	"encoding/pem"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/metacubex/mihomo/common/structure"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
)

const (
	helperOwnerSIDEnv    = "FLCLASH_HELPER_OWNER_SID"
	helperUserProfileEnv = "FLCLASH_HELPER_USER_PROFILE"
)

func readConfinedFile(path string) ([]byte, error) {
	if !helperPathGuardEnabled() {
		return os.ReadFile(path)
	}
	if !isInit.Load() {
		return nil, errNotInitialized
	}
	return readPrivilegedFile(path)
}

type confinedWrite func(io.Writer) error

func validateConfigPaths(raw *config.RawConfig) error {
	if !helperPathGuardEnabled() {
		return nil
	}
	if !isInit.Load() {
		return errNotInitialized
	}
	providerDecoder := structure.NewDecoder(structure.Option{TagName: "provider", WeaklyTypedInput: true})
	for _, providers := range []struct {
		section string
		cache   string
		values  map[string]map[string]any
	}{{"proxy-providers", "proxies", raw.ProxyProvider}, {"rule-providers", "rules", raw.RuleProvider}} {
		for name, mapping := range providers.values {
			var fields struct {
				Type string `provider:"type"`
				Path string `provider:"path,omitempty"`
				URL  string `provider:"url,omitempty"`
			}
			if err := providerDecoder.Decode(mapping, &fields); err != nil {
				return fmt.Errorf("%s.%s: %w", providers.section, name, err)
			}
			if fields.Type == "file" || fields.Type == "http" {
				if fields.Type == "http" && fields.Path == "" {
					fields.Path = constant.Path.GetPathByHash(providers.cache, fields.URL)
				}
				if err := validateConfigPath(fields.Path, false, fields.Type == "http"); err != nil {
					return fmt.Errorf("%s.%s.path: %w", providers.section, name, err)
				}
			}
			if providers.cache == "proxies" {
				var fields struct {
					Payload []map[string]any `provider:"payload,omitempty"`
				}
				if err := providerDecoder.Decode(mapping, &fields); err != nil {
					return fmt.Errorf("proxy-providers.%s: %w", name, err)
				}
				if err := validateConfigProxyPaths(fields.Payload); err != nil {
					return fmt.Errorf("proxy-providers.%s.payload: %w", name, err)
				}
			}
		}
	}
	ui := raw.ExternalUI
	if ui != "" || raw.ExternalUIName != "" || raw.ExternalController != "" || raw.ExternalControllerTLS != "" || raw.ExternalControllerPipe != "" || raw.ExternalControllerUnix != "" {
		if ui == "" {
			ui = "ui"
		}
		if err := validateConfigPath(ui, true, true); err != nil {
			return fmt.Errorf("external-ui: %w", err)
		}
		if name := raw.ExternalUIName; name != "" {
			if !filepath.IsLocal(name) {
				return fmt.Errorf("external-ui-name: %w", os.ErrPermission)
			}
			if err := validateConfigPath(ui+string(filepath.Separator)+name, true, true); err != nil {
				return fmt.Errorf("external-ui-name: %w", err)
			}
		}
		if err := validateConfigPath("downloadUI.tmp", true, true); err != nil {
			return fmt.Errorf("external UI download directory: %w", err)
		}
	}
	if raw.ExternalControllerUnix != "" {
		if err := validateConfigPath(raw.ExternalControllerUnix, false, true); err != nil {
			return fmt.Errorf("external-controller-unix: %w", err)
		}
	}
	if err := validateConfigTLS("tls", raw.TLS.Certificate, raw.TLS.PrivateKey, raw.TLS.ClientAuthCert, raw.TLS.EchKey); err != nil {
		return err
	}
	if err := validateConfigTLS("tuic-server", raw.TuicServer.Certificate, raw.TuicServer.PrivateKey, "", ""); err != nil {
		return err
	}
	listenerDecoder := structure.NewDecoder(structure.Option{TagName: "inbound", WeaklyTypedInput: true, KeyReplacer: structure.DefaultKeyReplacer})
	for i, listener := range raw.Listeners {
		var fields struct {
			Certificate string `inbound:"certificate,omitempty"`
			PrivateKey  string `inbound:"private-key,omitempty"`
			ClientAuth  string `inbound:"client-auth-cert,omitempty"`
			ECHKey      string `inbound:"ech-key,omitempty"`
		}
		if err := listenerDecoder.Decode(listener, &fields); err != nil {
			return fmt.Errorf("listeners[%d]: %w", i, err)
		}
		if err := validateConfigTLS(fmt.Sprintf("listeners[%d]", i), fields.Certificate, fields.PrivateKey, fields.ClientAuth, fields.ECHKey); err != nil {
			return err
		}
	}
	return validateConfigProxyPaths(raw.Proxy)
}

func validateConfigTLS(section, cert, key, clientAuth, echKey string) error {
	for _, field := range []struct{ name, value string }{
		{"certificate", cert}, {"private-key", key}, {"client-auth-cert", clientAuth}, {"ech-key", echKey},
	} {
		if field.value == "" {
			continue
		}
		if block, _ := pem.Decode([]byte(field.value)); block != nil {
			continue
		}
		if err := validateConfigPath(field.value, false, false); err != nil {
			return fmt.Errorf("%s.%s: %w", section, field.name, err)
		}
	}
	return nil
}

func validateConfigProxyPaths(proxies []map[string]any) error {
	if !helperPathGuardEnabled() {
		return nil
	}
	decoder := structure.NewDecoder(structure.Option{TagName: "proxy", WeaklyTypedInput: true, KeyReplacer: structure.DefaultKeyReplacer})
	for _, proxy := range proxies {
		var fields struct {
			Name     string `proxy:"name,omitempty"`
			StateDir string `proxy:"state-dir,omitempty"`
			Planet   string `proxy:"planet,omitempty"`
			Key      string `proxy:"private-key,omitempty"`
			Network  string `proxy:"network,omitempty"`
		}
		kind, _ := proxy["type"].(string)
		switch kind {
		case "ssh", "easytier", "tailscale", "zerotier":
		case "anytls", "gost-relay", "http", "hysteria", "hysteria2", "socks5", "trojan", "trusttunnel", "tuic", "vless", "vmess", "ss", "snell":
			if err := validateOutboundTLSPaths(decoder, kind, proxy); err != nil {
				return err
			}
			continue
		default:
			continue
		}
		if err := decoder.Decode(proxy, &fields); err != nil {
			return fmt.Errorf("%s proxy: %w", kind, err)
		}
		switch kind {
		case "ssh":
			if fields.Key != "" && !strings.Contains(fields.Key, "PRIVATE KEY") {
				if err := validateConfigPath(fields.Key, false, false); err != nil {
					return fmt.Errorf("proxy %q private-key: %w", fields.Name, err)
				}
			}
		case "easytier", "tailscale", "zerotier":
			if fields.StateDir == "" {
				fields.StateDir = kind
				if kind == "easytier" && fields.Name != "" {
					fields.StateDir += string(filepath.Separator) + fields.Name
				}
				if kind == "zerotier" {
					instance := sha256.Sum256([]byte(fields.Name))
					fields.StateDir += string(filepath.Separator) + fmt.Sprintf("%s-%x", fields.Network, instance[:6])
				}
			}
			if err := validateConfigPath(fields.StateDir, true, true); err != nil {
				return fmt.Errorf("proxy %q state-dir: %w", fields.Name, err)
			}
			if kind == "easytier" {
				if err := validateConfigPath(fields.StateDir+string(filepath.Separator)+"instance_id", false, true); err != nil {
					return fmt.Errorf("proxy %q instance ID: %w", fields.Name, err)
				}
			}
			if kind == "zerotier" && fields.Planet != "" {
				if err := validateConfigPath(fields.Planet, false, false); err != nil {
					return fmt.Errorf("proxy %q planet: %w", fields.Name, err)
				}
			}
		}
	}
	return nil
}

func validateOutboundTLSPaths(decoder *structure.Decoder, kind string, mapping map[string]any) error {
	type keyPair struct {
		Certificate string `proxy:"certificate,omitempty"`
		PrivateKey  string `proxy:"private-key,omitempty"`
	}
	name, _ := mapping["name"].(string)
	section := fmt.Sprintf("proxy %q", name)
	switch kind {
	case "ss", "snell":
		var fields struct {
			Plugin     string         `proxy:"plugin,omitempty"`
			PluginOpts map[string]any `proxy:"plugin-opts,omitempty"`
			ObfsOpts   map[string]any `proxy:"obfs-opts,omitempty"`
		}
		if err := decoder.Decode(mapping, &fields); err != nil {
			return err
		}
		options, optionName := fields.PluginOpts, "plugin-opts"
		if kind == "snell" {
			options, optionName = fields.ObfsOpts, "obfs-opts"
		} else if fields.Plugin != "v2ray-plugin" && fields.Plugin != "gost-plugin" && fields.Plugin != "shadow-tls" {
			return nil
		}
		obfsDecoder := structure.NewDecoder(structure.Option{TagName: "obfs", WeaklyTypedInput: true})
		var tls struct {
			Mode        string `obfs:"mode,omitempty"`
			TLS         bool   `obfs:"tls,omitempty"`
			Certificate string `obfs:"certificate,omitempty"`
			PrivateKey  string `obfs:"private-key,omitempty"`
		}
		if err := obfsDecoder.Decode(options, &tls); err != nil {
			return err
		}
		if kind == "snell" && tls.Mode != "shadow-tls" ||
			kind == "ss" && fields.Plugin != "shadow-tls" && !tls.TLS {
			return nil
		}
		return validateConfigTLS(section+"."+optionName, tls.Certificate, tls.PrivateKey, "", "")
	case "hysteria2":
		var fields struct {
			Certificate string `proxy:"certificate,omitempty"`
			PrivateKey  string `proxy:"private-key,omitempty"`
			Realm       struct {
				Enable      bool   `proxy:"enable,omitempty"`
				Certificate string `proxy:"certificate,omitempty"`
				PrivateKey  string `proxy:"private-key,omitempty"`
			} `proxy:"realm-opts,omitempty"`
		}
		if err := decoder.Decode(mapping, &fields); err != nil {
			return err
		}
		if fields.Realm.Enable {
			if err := validateConfigTLS(section+".realm-opts", fields.Realm.Certificate, fields.Realm.PrivateKey, "", ""); err != nil {
				return err
			}
		}
		return validateConfigTLS(section, fields.Certificate, fields.PrivateKey, "", "")
	case "vless":
		var fields struct {
			Network     string `proxy:"network,omitempty"`
			Certificate string `proxy:"certificate,omitempty"`
			PrivateKey  string `proxy:"private-key,omitempty"`
			XHTTP       struct {
				Download keyPair `proxy:"download-settings,omitempty"`
			} `proxy:"xhttp-opts,omitempty"`
		}
		if err := decoder.Decode(mapping, &fields); err != nil {
			return err
		}
		if fields.Network == "xhttp" {
			download := fields.XHTTP.Download
			if err := validateConfigTLS(section+".xhttp-opts.download-settings", download.Certificate, download.PrivateKey, "", ""); err != nil {
				return err
			}
		}
		return validateConfigTLS(section, fields.Certificate, fields.PrivateKey, "", "")
	default:
		var tls keyPair
		if err := decoder.Decode(mapping, &tls); err != nil {
			return err
		}
		return validateConfigTLS(section, tls.Certificate, tls.PrivateKey, "", "")
	}
}

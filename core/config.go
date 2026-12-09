package core

import (
	"errors"
	"path/filepath"
	"runtime"
	"strings"
	"sync"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/inbound"
	"github.com/metacubex/mihomo/adapter/provider"
	"github.com/metacubex/mihomo/component/age"
	"github.com/metacubex/mihomo/component/auth"
	"github.com/metacubex/mihomo/component/dialer"
	"github.com/metacubex/mihomo/component/resolver"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub"
	"github.com/metacubex/mihomo/hub/route"
	authStore "github.com/metacubex/mihomo/listener/auth"
	LC "github.com/metacubex/mihomo/listener/config"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
)

var (
	configMu      sync.Mutex
	currentConfig *config.Config

	errConfigNotApplied = errors.New("config is not applied")
	errNotInitialized   = errors.New("not initialized")
)

var setupConfig = applyConfig

func handleSetupConfig(params *SetupParams) error {
	if !isInit.Load() {
		return errNotInitialized
	}
	return setupConfig(params)
}

func handleReadConfig(params PathParams) (*config.RawConfig, error) {
	return readRawConfig(params.Path)
}

func readRawConfig(path string) (*config.RawConfig, error) {
	defer scheduleLoadMemoryRelease()
	buf, err := readConfinedFile(path)
	if err != nil {
		return nil, err
	}
	return unmarshalRawConfig(buf)
}

// Profiles without an explicit Geo mode use the same MMDB default as a cold start.
func defaultProfileConfig() *config.RawConfig {
	return config.DefaultRawConfigWithGeoMode(false)
}

func handleGetProxyDefinition(params NameParams) (map[string]any, error) {
	name := params.Name
	raw, err := readRawConfig(runningConfigPath())
	if err != nil {
		return nil, err
	}
	if proxy := lookupProxy(name); proxy != nil {
		if pdName := proxy.ProxyInfo().ProviderName; pdName != "" {
			pd, running := tunnel.ProvidersSnapshot()[pdName]
			mapping, declared := raw.ProxyProvider[pdName]
			if !running || !declared {
				return nil, nil
			}
			return provider.ProxyMapping(pd, mapping, name)
		}
	}
	for _, mapping := range raw.Proxy {
		if mapping["name"] == name {
			return mapping, nil
		}
	}
	return nil, nil
}

func handleValidateConfig(params PathParams) *string {
	if params.Effective {
		content, err := readConfinedFile(params.Path)
		if err == nil {
			err = validateEffectiveConfig(string(content), params.NetworkTunnel)
		}
		if err != nil {
			message := err.Error()
			return &message
		}
		return nil
	}
	if _, err := readRawConfig(params.Path); err != nil {
		message := err.Error()
		return &message
	}
	return nil
}

func validateEffectiveConfig(document string, networkTunnel *NetworkTunnelConfig) error {
	configMu.Lock()
	defer configMu.Unlock()
	raw, err := unmarshalRawConfig([]byte(document))
	if err != nil {
		return err
	}
	if networkTunnel.configured() && networkTunnel.Extension {
		if err := extendNetworkTunnel(raw, networkTunnel); err != nil {
			return err
		}
	} else {
		blockMissingTunnelRules(raw)
	}
	if err := validateConfigPaths(raw); err != nil {
		return err
	}
	cfg, err := config.ValidateRawConfig(raw)
	if err != nil {
		return err
	}
	defer closeNetworkTunnelCandidate(cfg)
	if networkTunnel.configured() && networkTunnel.Extension {
		return validateTunnelChains(raw, cfg)
	}
	return nil
}

func handleDecryptConfig(params DecryptConfigParams) (string, error) {
	buf, err := readConfinedFile(params.Path)
	if err != nil {
		return "", err
	}
	buf, err = age.DecryptBytes(buf, params.AgeSecretKey)
	if err != nil {
		return "", err
	}
	return string(buf), nil
}

// mihomo writes the NTP time with settimeofday, which Android's app seccomp
// policy answers by killing the process rather than with EPERM.
var systemTimeWritable = runtime.GOOS != "android"

func loadConfig(path string) (*config.Config, error) {
	buf, err := readConfinedFile(path)
	if err != nil {
		return nil, err
	}
	raw, err := unmarshalRawConfig(buf)
	if err != nil {
		return nil, err
	}
	return loadUnextendedProfile(raw, nil, path)
}

func withPlatformLimits(cfg *config.Config) *config.Config {
	if cfg.NTP.WriteToSystem && !systemTimeWritable {
		log.Warnln("ntp write-to-system ignored: Android does not let apps set the system time")
		cfg.NTP.WriteToSystem = false
	}
	return cfg
}

func runningConfigPath() string {
	return filepath.Join(constant.Path.HomeDir(), "config.yaml")
}

func loadSetupConfig(params *SetupParams) (*config.Config, error) {
	var cfg *config.Config
	var err error
	if params.NetworkTunnel.configured() && params.NetworkTunnel.Extension {
		cfg, err = loadNetworkTunnelConfig(params)
	} else if params.Base != nil {
		cfg, err = loadConfigWithBase(params.Base, runningConfigPath())
	} else {
		cfg, err = loadConfig(runningConfigPath())
	}
	if err == nil && params.MixedPort != nil {
		cfg.General.MixedPort = *params.MixedPort
	}
	return cfg, err
}

func applyConfig(params *SetupParams) error {
	runtime.GC()
	configMu.Lock()
	defer configMu.Unlock()

	applyOptions(params.Options)
	var cfg *config.Config
	err := configureNetworkTunnel(params.NetworkTunnel)
	if err == nil {
		cfg, err = loadSetupConfig(params)
	}
	if err != nil {
		_ = configureNetworkTunnel(nil)
		// The fallback is what keeps the listeners serving while the host
		// reports the error, but it applies a config with no proxies in it.
		// From the UI that is indistinguishable from a subscription that went
		// dead: the profile still lists every node, every delay test answers
		// Timeout, and nothing routes. Name the real cause in the log.
		logError(
			"config apply failed, falling back to the built-in default - no proxies will be available: %v",
			err,
		)
		rawFallback := defaultProfileConfig()
		if params.NetworkTunnel.configured() && params.NetworkTunnel.Extension {
			rawFallback.Rule = []string{"MATCH,REJECT"}
		}
		fallback, fallbackErr := config.ParseRawConfig(rawFallback)
		if fallbackErr != nil {
			return err
		}
		cfg = fallback
	}
	currentConfig = cfg
	hub.ApplyConfig(cfg)
	currentRuleTable.observe()
	patchSelectGroup(params.SelectedMap)
	listenerErr := updateListeners(cfg)
	// After the listeners: a probe sent while the TUN is rebuilt carries the
	// older epoch, and its failure goes with it.
	bumpRouteEpoch()
	reconcileGeoUpdater()
	scheduleLoadMemoryRelease()
	if err != nil {
		// The host tells this apart from a call that failed: the default config runs.
		return &MethodError{Code: "config_rejected", Message: err.Error()}
	}
	return listenerErr
}

func updateConfig(params *UpdateParams) error {
	configMu.Lock()
	defer configMu.Unlock()
	if currentConfig == nil {
		return errConfigNotApplied
	}

	general := currentConfig.General
	if params.MixedPort != nil {
		general.MixedPort = *params.MixedPort
	}
	if params.AllowLan != nil {
		general.AllowLan = *params.AllowLan
	}
	if params.FindProcessMode != nil {
		general.FindProcessMode = *params.FindProcessMode
		tunnel.SetFindProcessMode(general.FindProcessMode)
	}
	if params.TCPConcurrent != nil {
		general.TCPConcurrent = *params.TCPConcurrent
		dialer.SetTcpConcurrent(general.TCPConcurrent)
	}
	if params.UnifiedDelay != nil {
		general.UnifiedDelay = *params.UnifiedDelay
		adapter.UnifiedDelay.Store(general.UnifiedDelay)
	}
	routeChange := routeUnchanged
	if params.Mode != nil {
		if general.Mode != *params.Mode {
			routeChange = routeMoved
		}
		general.Mode = *params.Mode
		tunnel.SetMode(general.Mode)
	}
	if params.LogLevel != nil {
		general.LogLevel = *params.LogLevel
		log.SetLevel(general.LogLevel)
	}
	// Turning IPv6 on moves a direct dial to another exit address while the
	// route it takes stays the same.
	if params.IPv6 != nil {
		ipv6 := *params.IPv6 || networkTunnelRequiresIPv6()
		if general.IPv6 != ipv6 {
			routeChange = routeReset
		}
		general.IPv6 = ipv6
		resolver.DisableIPv6 = !general.IPv6
	}
	if params.Tun != nil {
		patchTun(&general.Tun, params.Tun)
	}
	patchController(params)
	if params.Authentication != nil {
		applyAuthentication(currentConfig, *params.Authentication)
	}
	if params.Options != nil {
		applyOptions(*params.Options)
	}

	listenerErr := updateListeners(currentConfig)
	for geoType, link := range params.GeoXUrl {
		setGeoResourceUrl(geoType, link)
	}
	syncGeoUpdater(params.GeoAutoUpdate, params.GeoUpdateInterval)
	if routeChange != routeUnchanged {
		changeRoute(routeChange)
	}
	return listenerErr
}

func applyOptions(options CoreOptions) {
	setTestURL(options.TestURL)
	provider.SetDefaultTestTimeout(timeoutFromMillis(options.DelayTestTimeout, 0))
	skipCertVerify.Store(options.SkipCertVerify)
}

func patchTun(target *LC.Tun, params *tunSchema) {
	target.Enable = params.Enable
	if params.AutoRoute != nil {
		target.AutoRoute = *params.AutoRoute
	}
	if params.Device != nil {
		target.Device = *params.Device
	}
	if params.Stack != nil {
		target.Stack = *params.Stack
	}
}

func routeConfig(cfg *config.Config) *route.Config {
	controller := cfg.Controller
	routeCfg := &route.Config{
		Addr:        controller.ExternalController,
		TLSAddr:     controller.ExternalControllerTLS,
		UnixAddr:    controller.ExternalControllerUnix,
		PipeAddr:    controller.ExternalControllerPipe,
		RoutingMark: controller.ExternalControllerRoutingMark,
		Secret:      controller.Secret,
		DohServer:   controller.ExternalDohServer,
		IsDebug:     cfg.General.LogLevel == log.DEBUG,
		Cors: route.Cors{
			AllowOrigins:        controller.Cors.AllowOrigins,
			AllowPrivateNetwork: controller.Cors.AllowPrivateNetwork,
		},
	}
	if cfg.TLS != nil {
		routeCfg.Certificate = cfg.TLS.Certificate
		routeCfg.PrivateKey = cfg.TLS.PrivateKey
		routeCfg.ClientAuthType = cfg.TLS.ClientAuthType
		routeCfg.ClientAuthCert = cfg.TLS.ClientAuthCert
		routeCfg.EchKey = cfg.TLS.EchKey
	}
	return routeCfg
}

func patchController(params *UpdateParams) {
	controller := currentConfig.Controller
	address, secret := controller.ExternalController, controller.Secret
	if params.ExternalController != nil {
		address = *params.ExternalController
	}
	if params.Secret != nil {
		secret = *params.Secret
	}
	if address == controller.ExternalController && secret == controller.Secret {
		return
	}
	controller.ExternalController, controller.Secret = address, secret
	route.ReCreateServer(routeConfig(currentConfig))
}

func applyAuthentication(cfg *config.Config, authentication []string) {
	users := make([]auth.AuthUser, 0, len(authentication))
	for _, line := range authentication {
		if user, pass, found := strings.Cut(line, ":"); found {
			users = append(users, auth.AuthUser{User: user, Pass: pass})
		}
	}
	cfg.General.Authentication = authentication
	cfg.Users = users
	authStore.Default.SetAuthenticator(auth.NewAuthenticator(users))
	if len(users) > 0 {
		// A loopback exemption would let any local app bypass the credentials.
		cfg.General.SkipAuthPrefixes = nil
		inbound.SetSkipAuthPrefixes(nil)
	}
}

package core

import (
	"sync"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	mihomoHttp "github.com/metacubex/mihomo/component/http"
	"github.com/metacubex/mihomo/component/proxydialer"
	"github.com/metacubex/mihomo/component/updater"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/dns"
	"github.com/metacubex/mihomo/hub/executor"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

func init() {
	mihomoHttp.TLSConfigHook = relaxCertVerify
	adapter.UrlTestHook = func(url string, proxy *adapter.Proxy, delay uint16, timedOut bool) {
		publishAutomaticDelay(url, proxy, delayValue(delay, timedOut))
	}
	statistic.DefaultRequestNotify = func(c statistic.Tracker) {
		notifyProbeRoute(c)
		if hasEventListener() {
			sendMessage(RequestMessage, newRequestInfo(c))
			watchRequestTraffic(c)
		}
	}
	tunnel.DefaultDialFailureNotify = func(metadata *C.Metadata, rule C.Rule, proxy C.Proxy, err error) {
		if hasEventListener() {
			sendMessage(RequestMessage, newFailedRequest(metadata, rule, proxy, err, time.Now()))
		}
	}
	dns.DefaultQueryNotify = func(record dns.QueryRecord) {
		if hasEventListener() {
			query := newDnsQuery(record)
			query.Id = currentDnsTrail.note(record)
			sendMessage(DnsMessage, query)
		}
	}
	executor.DefaultProviderLoadedHook = func(providerName string) {
		scheduleReclaimOwnership()
		scheduleLoadMemoryRelease()
		sendMessage(LoadedMessage, providerName)
	}
	updater.GeoUpdateHook = onGeoUpdate
	proxydialer.DefaultLoopNotify = reportDialerLoop
}

// Every dial through a looping dialer fails; one report stands for the burst.
const dialerLoopReportInterval = 3 * time.Second

var dialerLoopReports sync.Map

func reportDialerLoop(proxyName string) {
	now := time.Now()
	if last, ok := dialerLoopReports.Load(proxyName); ok && now.Sub(last.(time.Time)) < dialerLoopReportInterval {
		return
	}
	dialerLoopReports.Store(proxyName, now)
	sendMessage(DialerLoopMessage, proxyName)
}

func automaticDelayGroups(found C.Proxy) []string {
	var names []string
	for groupName, proxy := range tunnel.ConfiguredProxiesSnapshot() {
		group, ok := adapterAs[outboundgroup.ProxyGroup](proxy)
		if !ok {
			continue
		}
		for _, member := range group.Proxies() {
			if member == found {
				names = append(names, groupName)
				break
			}
		}
	}
	return names
}

func publishAutomaticDelay(url string, proxy C.Proxy, value int32) {
	groups := automaticDelayGroups(proxy)
	if len(groups) == 0 {
		sendMessage(DelayMessage, &Delay{Url: url, Name: proxy.Name(), Value: value})
		return
	}
	for _, groupName := range groups {
		sendMessage(DelayMessage, &Delay{Url: url, Name: proxy.Name(), GroupName: groupName, Value: value})
	}
}

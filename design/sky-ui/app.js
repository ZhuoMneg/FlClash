/* ==========================================================================
   FlClash Desktop Redesign — State & View Controller
   Desktop prototype · simulated network and core
   ========================================================================== */
(() => {
  'use strict';

  const $ = (s, r = document) => r.querySelector(s);
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const icon = (id) => `<svg aria-hidden="true"><use href="#i-${id}"/></svg>`;
  const switchButton = (label, on, action, arg = '', extra = '') =>
    `<button type="button" class="switch${on ? ' on' : ''}" role="switch" aria-label="${esc(label)}" aria-checked="${Boolean(on)}" data-act="${action}" data-arg="${esc(arg)}" ${extra}></button>`;
  const BACKUP_POLICY = '备份归档将自动剥离 WireGuard 私钥与主/备目录 Token，恢复不含有效隧道的备份时保留本机隧道配置';
  const DEMO_TUNNEL = {
    localIp: '10.66.0.2/32',
    privateKey: 'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=',
    primaryDirectory: { address: 'https://wgdir.example.net/peer', pin: 'a'.repeat(64), token: 'demo_primary_directory' },
    fallbackDirectories: [
      { address: 'https://wgdir-backup.example.org/peer', pin: 'b'.repeat(64), token: 'demo_fallback_directory' },
      { address: 'https://wgdir-backup2.example.com/peer', pin: 'c'.repeat(64), token: 'demo_second_directory' },
    ],
  };

  const ACCENTS = [
    { id: 'blue', label: '亮纯蓝（默认）', color: '#006bea' },
    { id: 'indigo', label: '靛蓝', color: '#485dff' },
    { id: 'emerald', label: '翡翠绿', color: '#008259' },
    { id: 'amber', label: '琥珀橙', color: '#b75700' },
    { id: 'rose', label: '珊瑚红', color: '#e11d48' },
    { id: 'teal', label: '青碧色', color: '#007e75' },
  ];

  const S = {
    page: 'overview',
    theme: 'light', // light | dark | black
    accent: 'blue',
    compact: false,
    dockBlur: false,

    // Core Controls
    running: true,
    startedAt: Date.now() - (2 * 3600 + 18 * 60 + 42) * 1000,
    mode: 'rule', // rule | global | direct
    sysProxy: true,
    tun: true,

    // Network & Kernel
    hideIp: false,
    mixedPort: 7890,
    memMb: 42.6,
    dnsMode: 'fake-ip',
    ipv6: true,

    up: 36.8 * 1024,
    down: 845.2 * 1024,
    totalUp: 318 * 1024 * 1024,
    totalDown: 2.84 * 1024 * 1024 * 1024,

    // Proxies
    groupIdx: 0,
    testing: new Set(),
    favorites: new Set(['香港 IEPL 01', '东京 CN2 GIA', '圣何塞 DMIT Pro']),
    groups: [
      {
        name: 'PROXY 出口', type: 'Selector', now: '香港 IEPL 01',
        all: [
          { name: '自动优选', proto: 'URLTest', mult: '1.0x', delay: 38, isGroup: true },
          { name: '香港 IEPL 01', proto: 'VLESS · Reality', mult: '1.5x', delay: 38 },
          { name: '香港 IEPL 02', proto: 'VLESS · Reality', mult: '1.5x', delay: 44 },
          { name: '新加坡 BGP 02', proto: 'Hysteria2', mult: '1.0x', delay: 62 },
          { name: '东京 CN2 GIA', proto: 'Trojan', mult: '1.2x', delay: 71 },
          { name: '台北原生家宽', proto: 'Shadowsocks', mult: '1.0x', delay: 84 },
          { name: '首尔 KR-BGP', proto: 'VLESS', mult: '1.0x', delay: 96 },
          { name: '圣何塞 DMIT Pro', proto: 'VLESS · Reality', mult: '1.0x', delay: 148 },
          { name: '洛杉矶 4837 优化', proto: 'VMess', mult: '0.8x', delay: 162 },
          { name: '伦敦原生流媒体', proto: 'TUIC v5', mult: '1.0x', delay: 236 },
          { name: '法兰克福 9929', proto: 'Trojan', mult: '1.0x', delay: 0 },
        ],
      },
      {
        name: 'DMIT 专线', type: 'Selector', now: '圣何塞 DMIT Pro',
        all: [
          { name: '圣何塞 DMIT Pro', proto: 'VLESS · Reality', mult: '1.0x', delay: 148 },
          { name: '香港 DMIT T1', proto: 'VLESS · Reality', mult: '1.5x', delay: 41 },
          { name: '东京 DMIT Pro', proto: 'VLESS · Reality', mult: '1.2x', delay: 69 },
          { name: '洛杉矶 DMIT Wee', proto: 'Hysteria2', mult: '0.8x', delay: 155 },
        ],
      },
      {
        name: 'Emby 出口', type: 'Selector', now: '新加坡 BGP 02',
        all: [
          { name: '新加坡 BGP 02', proto: 'Hysteria2', mult: '1.0x', delay: 62 },
          { name: '香港 IEPL 02', proto: 'VLESS · Reality', mult: '1.5x', delay: 44 },
          { name: '东京 CN2 GIA', proto: 'Trojan', mult: '1.2x', delay: 71 },
          { name: 'DIRECT', proto: 'Direct', mult: '', delay: 12 },
        ],
      },
      {
        name: 'AI 服务', type: 'Selector', now: '圣何塞 DMIT Pro',
        all: [
          { name: '圣何塞 DMIT Pro', proto: 'VLESS · Reality', mult: '1.0x', delay: 148 },
          { name: '东京 CN2 GIA', proto: 'Trojan', mult: '1.2x', delay: 71 },
          { name: '新加坡 BGP 02', proto: 'Hysteria2', mult: '1.0x', delay: 62 },
          { name: '伦敦原生流媒体', proto: 'TUIC v5', mult: '1.0x', delay: 236 },
        ],
      },
      {
        name: '自动优选', type: 'URLTest', now: '香港 IEPL 01',
        all: [
          { name: '香港 IEPL 01', proto: 'VLESS · Reality', mult: '1.5x', delay: 38 },
          { name: '香港 IEPL 02', proto: 'VLESS · Reality', mult: '1.5x', delay: 44 },
          { name: '新加坡 BGP 02', proto: 'Hysteria2', mult: '1.0x', delay: 62 },
          { name: '东京 CN2 GIA', proto: 'Trojan', mult: '1.2x', delay: 71 },
        ],
      },
    ],

    // Profiles
    activeProfileId: 101,
    profiles: [
      { id: 101, name: 'DMIT Pro · 专线订阅', url: 'https://sub.dmit-edge.example/clash/v2?token=••••', used: 186.4, total: 500, expire: '2027-03-18', daysLeft: 113, updated: '12 分钟前', nodes: 42, ageEncrypted: true },
      { id: 102, name: 'Nexitally · 备用节点池', url: 'https://api.nexitally.example/clash?token=••••', used: 41.2, total: 200, expire: '2026-12-30', daysLeft: 35, updated: '3 小时前', nodes: 68, ageEncrypted: false },
      { id: 103, name: '家庭自建 · Custom 分流', url: 'file://profiles/home-custom.yaml', used: 0, total: 0, expire: '本地自建', daysLeft: null, updated: '昨天 21:40', nodes: 12, ageEncrypted: true },
    ],

    // Routing
    rtState: 'ready', // ready | pending | applying
    rtTimer: null,
    rtScope: 'profile', // profile | global | sets
    rtSearch: '',
    ruleTestHost: 'myip.ipip.net',
    ruleTestResult: null,
    rules: [
      { id: 1, type: 'DOMAIN-SUFFIX', payload: 'ipip.net', target: '__HOME_ROUTER_WG__', scope: 'global', enabled: true, hits: 48 },
      { id: 2, type: 'DOMAIN-SUFFIX', payload: 'openai.com', target: 'AI 服务', scope: 'profile', enabled: true, hits: 1832 },
      { id: 3, type: 'DOMAIN-SUFFIX', payload: 'claude.ai', target: 'AI 服务', scope: 'profile', enabled: true, hits: 966 },
      { id: 4, type: 'DOMAIN-SUFFIX', payload: 'emby.home.lan', target: 'Emby 出口', scope: 'profile', enabled: true, hits: 412 },
      { id: 5, type: 'DOMAIN-SUFFIX', payload: 'github.com', target: 'PROXY 出口', scope: 'profile', enabled: true, hits: 1203 },
      { id: 6, type: 'DOMAIN-SUFFIX', payload: 'bilibili.com', target: 'DIRECT', scope: 'global', enabled: true, hits: 640 },
      { id: 7, type: 'DOMAIN-KEYWORD', payload: 'doubleclick', target: 'REJECT', scope: 'global', enabled: true, hits: 5120 },
      { id: 8, type: 'GEOIP', payload: 'CN', target: 'DIRECT', scope: 'profile', enabled: true, hits: 6672 },
      { id: 9, type: 'MATCH', payload: '', target: 'PROXY 出口', scope: 'profile', enabled: true, hits: 902 },
    ],

    // Connections / Activity
    actTab: 'live', // live | history | dns
    actChain: 'all', // all | proxy | direct | wg | reject
    actSearch: '',
    actPaused: false,
    activityTicks: 0,
    logFilter: 'all',
    logFollow: true,
    logPaused: false,
    logSnapshot: null,
    conns: [
      { id: 1, app: 'Cursor.exe', host: 'api.openai.com:443', net: 'TCP', rule: 'DOMAIN-SUFFIX,openai.com', chain: 'AI 服务', node: '圣何塞 DMIT Pro', kind: 'proxy', down: 612000, up: 54200, age: '14s', src: '192.168.31.118:54210' },
      { id: 2, app: 'git.exe', host: 'api.github.com:443', net: 'TCP', rule: 'DOMAIN-SUFFIX,github.com', chain: 'PROXY 出口', node: '香港 IEPL 01', kind: 'proxy', down: 245000, up: 18400, age: '32s', src: '192.168.31.118:54188' },
      { id: 3, app: 'mpv.exe', host: 'stream.emby.home.lan:8920', net: 'TCP', rule: 'DOMAIN-SUFFIX,emby.home.lan', chain: 'Emby 出口', node: '新加坡 BGP 02', kind: 'proxy', down: 18450000, up: 12000, age: '4m', src: '192.168.31.118:53902' },
      { id: 4, app: 'msedge.exe', host: 'myip.ipip.net:443', net: 'TCP', rule: 'DOMAIN-SUFFIX,ipip.net', chain: '__HOME_ROUTER_WG__', node: '家庭路由 WG', kind: 'wg', down: 18200, up: 2400, age: '6s', src: '192.168.31.118:54301' },
      { id: 5, app: 'msedge.exe', host: 'api.bilibili.com:443', net: 'TCP', rule: 'DOMAIN-SUFFIX,bilibili.com', chain: 'DIRECT', node: 'DIRECT', kind: 'direct', down: 92400, up: 4200, age: '19s', src: '192.168.31.118:54112' },
      { id: 6, app: 'msedge.exe', host: 'stats.g.doubleclick.net:443', net: 'UDP', rule: 'DOMAIN-KEYWORD,doubleclick', chain: 'REJECT', node: 'REJECT', kind: 'reject', down: 0, up: 0, age: '2s', src: '192.168.31.118:54399' },
      { id: 7, app: 'Antigravity.exe', host: 'generativelanguage.googleapis.com:443', net: 'TCP', rule: 'MATCH', chain: 'PROXY 出口', node: '香港 IEPL 01', kind: 'proxy', down: 1420000, up: 94100, age: '51s', src: '192.168.31.118:53810' },
    ],
    history: [
      { id: 101, app: 'Telegram.exe', host: '149.154.167.51:443', net: 'TCP', rule: 'IP-CIDR,149.154.160.0/20', chain: 'PROXY 出口', node: '香港 IEPL 01', kind: 'proxy', down: 520000, up: 41000, age: '22:42:10', src: '192.168.31.118:52104' },
      { id: 102, app: 'msedge.exe', host: 'www.baidu.com:443', net: 'TCP', rule: 'GEOIP,CN', chain: 'DIRECT', node: 'DIRECT', kind: 'direct', down: 84000, up: 6100, age: '22:41:03', src: '192.168.31.118:51988' },
    ],
    dnsList: [
      { time: '22:44:18', domain: 'api.github.com', qtype: 'A', answer: '198.18.0.42 (FakeIP)', server: 'https://1.1.1.1/dns-query', ms: 14 },
      { time: '22:44:15', domain: 'api.openai.com', qtype: 'A', answer: '198.18.0.41 (FakeIP)', server: 'https://dns.google/dns-query', ms: 22 },
      { time: '22:44:09', domain: 'myip.ipip.net', qtype: 'A', answer: '198.18.0.39 (FakeIP)', server: '10.66.0.1:53 (WG)', ms: 18 },
      { time: '22:43:52', domain: 'api.bilibili.com', qtype: 'A', answer: '119.3.70.188', server: '223.5.5.5:53', ms: 9 },
    ],

    tunnel: {
      config: DEMO_TUNNEL,
      enabled: true,
      routes: true,
      profileId: 101,
      nic: '以太网 2',
      directory: 0,
      primaryTimedOut: false,
      peer: '198.51.100.48:51820',
      lastReply: Date.now() - 5000,
      timer: null,
    },

    // Simulated core log stream
    logs: [
      { time: '22:43:51', lv: 'error', msg: '[演示] 旧目录会话已超时' },
      { time: '22:43:54', lv: 'info', msg: '[演示] 已载入 DMIT Pro · 专线订阅' },
      { time: '22:44:08', lv: 'warn', msg: '[演示] 法兰克福 9929 测速超时' },
      { time: '22:44:12', lv: 'info', msg: '[演示] 主目录已发现 WireGuard 对端' },
    ],

    // WebDAV & Versioned Snapshots
    webdav: {
      url: 'https://dav.jianguoyun.com/dav/',
      snapshots: [
        { id: 1, name: 'backup_20261124_a8f12c.zip', date: '2026-11-24 22:30', note: '演示备份基线', size: '1.82 MB' },
        { id: 2, name: 'backup_20261122_7c2e91.zip', date: '2026-11-22 14:20', note: '新增 AI 服务分流规则与节点排除正则', size: '1.76 MB' },
        { id: 3, name: 'backup_20261118_3f90ab.zip', date: '2026-11-18 09:42', note: '可靠性修复前快照', size: '1.68 MB' },
      ],
    },
  };

  function profileGroups(groups) {
    const pool = new Map();
    groups.forEach((group) => group.all.forEach((node) => {
      if (!node.isGroup) pool.set(node.name, node);
    }));
    return [...groups, { name: 'GLOBAL', type: 'Selector', now: groups[0].now, all: [...pool.values()] }];
  }

  function demoGroups(name, nodes) {
    return profileGroups([
      { name, type: 'Selector', now: nodes[0].name, all: nodes },
      { name: '自动优选', type: 'URLTest', now: nodes[0].name, all: nodes },
    ]);
  }

  S.profiles[0].groups = profileGroups(S.groups);
  S.groups = S.profiles[0].groups;
  S.profiles[1].groups = demoGroups('备用出口', [
    { name: '新加坡 Transit 01', proto: 'Hysteria2', delay: 56 },
    { name: '东京 Transit 02', proto: 'VLESS', delay: 79 },
  ]);
  S.profiles[2].groups = demoGroups('家庭出口', [
    { name: '家庭中继 · 台北', proto: 'Shadowsocks', delay: 27 },
    { name: 'DIRECT', proto: 'Direct', delay: 12 },
  ]);
  for (const rule of S.rules) {
    if (rule.scope === 'profile') rule.profileId = 101;
  }
  S.rules.push(
    { id: 10, type: 'RULE-SET', payload: 'private-domains', domains: ['home.lan', 'localhost'], target: 'DIRECT', scope: 'sets', enabled: true },
    { id: 11, type: 'RULE-SET', payload: 'tracking-domains', domains: ['tracking.example'], target: 'REJECT', scope: 'sets', enabled: true },
  );

  const MODES = {
    rule: ['规则', '按分流规则匹配请求，未单独指定时使用主策略组。'],
    global: ['全局', '所有请求使用 GLOBAL 策略组当前选择的节点。'],
    direct: ['直连', '所有请求直接连接目的地址。'],
  };

  const NAV = [
    { id: 'overview', label: '概览', icon: 'home' },
    { id: 'proxies', label: '代理', icon: 'globe' },
    { id: 'profiles', label: '配置', icon: 'file' },
    { id: 'routing', label: '分流', icon: 'split' },
    { id: 'activity', label: '连接', icon: 'pulse' },
    { id: 'tunnel', label: '隧道', icon: 'tunnel' },
    { id: 'settings', label: '设置', icon: 'gear' },
  ];

  /* ---------- Utilities ---------- */
  const fmtSpeed = (b) => {
    if (b <= 0) return ['0', 'KB/s'];
    if (b < 1024) return [b.toFixed(0), 'B/s'];
    if (b < 1048576) return [(b / 1024).toFixed(1), 'KB/s'];
    return [(b / 1048576).toFixed(2), 'MB/s'];
  };
  const fmtBytes = (b) => {
    const u = ['B', 'KB', 'MB', 'GB', 'TB'];
    let i = 0;
    let v = b || 0;
    while (v >= 1024 && i < u.length - 1) { v /= 1024; i++; }
    return `${v.toFixed(i ? 1 : 0)} ${u[i]}`;
  };
  const fmtUptime = () => {
    if (!S.running) return '00:00:00';
    const s = Math.max(0, Math.floor((Date.now() - S.startedAt) / 1000));
    return [s / 3600, (s % 3600) / 60, s % 60].map((x) => String(Math.floor(x)).padStart(2, '0')).join(':');
  };
  const latCls = (d) => (!d ? 'none' : d <= 120 ? 'good' : d <= 250 ? 'warn' : 'bad');
  const latTxt = (d) => (d ? `${d} ms` : '超时');
  const findNode = (name) => {
    for (const g of S.groups) {
      const n = g.all.find((x) => x.name === name);
      if (n) return n;
    }
    return null;
  };
  const resolveNode = (name, depth = 0) => {
    const g = S.groups.find((x) => x.name === name);
    if (g && depth < 5) return resolveNode(g.now, depth + 1);
    return name;
  };
  const targetCls = (t) => (t === 'DIRECT' ? 'direct' : t === 'REJECT' ? 'reject' : t === '__HOME_ROUTER_WG__' ? 'wg' : 'proxy');

  const toast = (msg, tone = 'good', ic = 'check') => {
    const el = document.createElement('div');
    el.className = `toast ${tone}`;
    el.innerHTML = `${icon(ic)}<span>${esc(msg)}</span>`;
    $('#toasts').appendChild(el);
    setTimeout(() => el.remove(), 2300);
  };

  const activeProfile = () => S.profiles.find((profile) => profile.id === S.activeProfileId);
  const directoryEntries = () => S.tunnel.config
    ? [S.tunnel.config.primaryDirectory, ...S.tunnel.config.fallbackDirectories]
    : [];
  const tunnelReady = () => Boolean(S.tunnel.config && S.tunnel.profileId === S.activeProfileId);
  const replyTime = (time) => time ? new Date(time).toLocaleTimeString('zh-CN', { hour12: false }) : '暂无回包';

  function tunnelStatus() {
    const tunnel = S.tunnel;
    const ready = tunnelReady();
    const current = S.running && ready && tunnel.enabled && !(tunnel.primaryTimedOut && tunnel.directory === 0)
      ? directoryEntries()[tunnel.directory] : null;
    let state = 'off', label = '已停用', tone = '', detail = '订阅流量使用原出站入口。';
    if (!S.running) {
      state = 'stopped'; label = '核心已停止'; detail = '启动核心后再建立隧道。';
    } else if (!ready) {
      state = 'unbound'; label = tunnel.config ? '未绑定配置' : '未配置隧道';
      detail = tunnel.config ? '当前活动配置未绑定 WireGuard。' : '导入私有 JSON 后即可绑定当前配置。';
    } else if (!tunnel.enabled && tunnel.routes) {
      state = 'blocked'; label = '仅开路由扩展 · 代理阻断'; tone = 'bad';
      detail = '代理流量将因隧道关闭而阻断。关闭隧道路由扩展可恢复原订阅入口。';
    } else if (tunnel.enabled && tunnel.primaryTimedOut && tunnel.directory > 0) {
      state = 'fallback'; label = '主目录超时 · 已切备用目录'; tone = 'warn';
      detail = tunnel.peer ? '备用目录已发现对端。' : '正在等待备用目录发现对端及隧道回包。';
    } else if (tunnel.enabled && !tunnel.peer) {
      state = 'waiting'; label = '等待回包'; tone = 'warn';
      detail = tunnel.primaryTimedOut ? '主目录超时，当前没有备用目录。' : '正在发现对端并建立隧道。';
    } else if (tunnel.enabled) {
      state = 'ok'; label = '已连通'; tone = 'good'; detail = '已收到 WireGuard 对端回包。';
    }
    return {
      state, label, tone, detail, ready, current,
      routeActive: S.running && ready && tunnel.routes,
      peer: current ? tunnel.peer : null,
      lastReply: current ? tunnel.lastReply : null,
    };
  }

  function reconnectTunnel({ directory = 0, timedOut = false, follow = true } = {}) {
    const tunnel = S.tunnel;
    clearTimeout(tunnel.timer);
    tunnel.directory = directory;
    tunnel.primaryTimedOut = timedOut;
    tunnel.peer = null;
    tunnel.lastReply = null;
    if (!follow || !tunnelStatus().current) return;
    tunnel.timer = setTimeout(() => {
      if (!tunnelStatus().current) return;
      tunnel.peer = ['198.51.100.48:51820', '203.0.113.27:51820', '192.0.2.60:51820'][directory] || '203.0.113.66:51820';
      tunnel.lastReply = Date.now();
      appendLog('info', `[演示] ${directory ? '备用' : '主'}目录已发现对端 ${tunnel.peer}，已收到回包`);
      if (S.page === 'overview' || S.page === 'tunnel') render();
    }, 1250);
  }

  function currentExit() {
    const mode = MODES[S.mode][0];
    const group = S.mode === 'direct' ? null : S.mode === 'global'
      ? S.groups.find((item) => item.name === 'GLOBAL') : S.groups[0];
    if (!S.running) return { group, mode, name: '核心已停止', detail: '启动后显示当前出口', ip: null };
    if (S.mode === 'direct') return { group, mode, name: '直连', detail: '直接连接目的地址', ip: '192.0.2.14' };
    const name = resolveNode(group.name);
    const node = findNode(name);
    const detail = `${group.name} · ${node ? latTxt(node.delay) : '延迟未知'}`;
    const wg = tunnelStatus();
    const viaTunnel = wg.routeActive && name !== 'DIRECT';
    if (viaTunnel && !wg.peer) {
      const status = wg.state === 'blocked' ? '隧道关闭，代理流量已阻断' : '代理流量等待隧道回包';
      return { group, mode, name, detail: `${detail} · ${status}`, ip: null };
    }
    const host = Array.from(name).reduce((sum, char) => sum + char.codePointAt(0), 0) % 250 + 1;
    return { group, mode, name, detail: `${detail}${viaTunnel ? ' · 经 WireGuard 隧道' : ''}`,
      ip: name === 'DIRECT' ? '192.0.2.14' : `203.0.113.${host}` };
  }

  function visibleRules() {
    const query = S.rtSearch.trim().toLowerCase();
    return S.rules.filter((rule) => rule.scope === S.rtScope &&
      (rule.scope !== 'profile' || rule.profileId === S.activeProfileId) &&
      [rule.type, rule.payload, rule.target].join(' ').toLowerCase().includes(query));
  }

  function ruleTest(host) {
    const destination = host.trim().toLowerCase().replace(/\.$/, '');
    const exit = currentExit();
    if (!S.running || S.mode !== 'rule') {
      return { rule: '—', target: exit.mode, exit: exit.ip ? exit.name : exit.detail };
    }
    const suffix = (value) => destination === value || destination.endsWith('.' + value);
    const ipv4 = (address) => {
      const parts = address.split('.');
      if (parts.length !== 4 || parts.some((part) => !/^\d{1,3}$/.test(part) || Number(part) > 255)) return null;
      return parts.reduce((packed, part) => packed * 256 + Number(part), 0);
    };
    const applies = (r) => {
      const value = r.payload.toLowerCase();
      switch (r.type) {
        case 'DOMAIN': return destination === value;
        case 'DOMAIN-SUFFIX': return suffix(value);
        case 'DOMAIN-KEYWORD': return destination.includes(value);
        case 'RULE-SET': return r.domains.some(suffix);
        case 'IP-CIDR': {
          const [network, prefix] = value.split('/');
          const bits = Number(prefix);
          const address = ipv4(destination);
          const base = ipv4(network);
          if (address === null || base === null || !/^\d{1,2}$/.test(prefix ?? '') || bits > 32) return false;
          const block = 2 ** (32 - bits);
          return Math.floor(address / block) === Math.floor(base / block);
        }
        case 'GEOIP': return value === 'cn' && ['www.baidu.com', '119.3.70.188'].includes(destination);
        case 'MATCH': return true;
        default: return false;
      }
    };
    const rules = ['global', 'sets', 'profile'].flatMap((scope) => S.rules.filter((rule) =>
      rule.enabled && rule.scope === scope && (scope !== 'profile' || rule.profileId === S.activeProfileId)));
    const hit = rules.find(applies);
    const target = hit?.target || S.groups[0].name;
    const wg = tunnelStatus();
    let finalExit = resolveNode(target);
    if (targetCls(target) === 'wg') finalExit = wg.peer ? `家庭路由 WG · ${wg.peer}` : wg.label;
    else if (wg.routeActive && targetCls(finalExit) === 'proxy') {
      finalExit = wg.peer ? `${finalExit} · 经 WireGuard 隧道` : wg.label;
    }
    return { rule: hit ? [hit.type, hit.payload].filter(Boolean).join(',') : '默认主策略组', target, exit: finalExit };
  }

  function exitIpControl(exit) {
    const masked = '•••.•••.•••.•••';
    return exit.ip
      ? `<span class="core-ip">${S.hideIp ? masked : esc(exit.ip)}</span>
         <button class="icon-btn sm" data-act="toggle" data-arg="hideIp" aria-label="遮罩出口 IP" aria-pressed="${S.hideIp}" title="${S.hideIp ? '显示出口 IP' : '遮罩出口 IP'}">${icon(S.hideIp ? 'eye-off' : 'eye')}</button>`
      : '<span class="dim">—</span>';
  }

  const directoryAddress = (entry) => entry.address.split(/[?#]/, 1)[0];

  function tunnelDisplay(wg) {
    const address = wg.peer ? `已发现对端 ${esc(wg.peer)}`
      : wg.current ? `未发现对端 · 当前目录 ${esc(directoryAddress(wg.current))}` : '未发现对端 · 无活动目录';
    return `<span class="wg-bar-text">${address} · 最近回包 ${replyTime(wg.lastReply)}</span>`;
  }

  /* ---------- Navigation & Shell ---------- */
  let drawerReturn = null;
  let yamlViewer = null;
  let modalReturn = null;
  let modalRevision = 0;
  let lastRenderedPage;
  let lastRenderedHtml;

  function setAttr(el, name, value) {
    if (el.getAttribute(name) === value) return;
    if (value === null) el.removeAttribute(name);
    else el.setAttribute(name, value);
  }

  function renderNav() {
    const nav = $('#nav');
    if (!nav.children.length) {
      nav.innerHTML = NAV.map((n) => `<button type="button" class="nav-item" data-act="go" data-arg="${n.id}">${icon(n.icon)}<span>${n.label}</span></button>`).join('');
    }
    NAV.forEach((n, i) => {
      const btn = nav.children[i];
      const active = S.page === n.id;
      btn.classList.toggle('active', active);
      setAttr(btn, 'aria-current', active ? 'page' : null);
      if (n.id === 'tunnel') setAttr($('use', btn), 'href', active ? '#i-tunnel-filled' : '#i-tunnel');
    });
  }

  function go(id, focus = true) {
    closeCustomSelect();
    const item = NAV.find((x) => x.id === id) || NAV[0];
    S.page = item.id;
    $('#page').closest('main').dataset.page = S.page;
    $('#pageTitle').textContent = item.label;
    renderNav();
    render();
    $('#page').scrollTop = 0;
    if (focus) $('#pageTitle').focus({ preventScroll: true });
  }

  const selectControls = new WeakMap();

  function sourceNode(node) {
    return node.nodeType === Node.ELEMENT_NODE && node.classList.contains('sky-sel-wrap')
      ? node.firstElementChild : node;
  }

  function patchKey(node) {
    node = sourceNode(node);
    if (node.nodeType !== Node.ELEMENT_NODE) return node.nodeName;
    const key = node.getAttribute('id') ?? node.getAttribute('data-key') ?? node.getAttribute('data-connection');
    if (key !== null) return `${node.nodeName}:${key}`;
    const action = node.getAttribute('data-act');
    return action === null ? node.nodeName : `${node.nodeName}:${action}:${node.getAttribute('data-arg') ?? ''}`;
  }

  function patchNode(current, next) {
    current = sourceNode(current);
    if (current.nodeType !== Node.ELEMENT_NODE) {
      if (current.nodeValue !== next.nodeValue) current.nodeValue = next.nodeValue;
      return;
    }
    const tag = current.localName;
    if (tag === 'svg' && current.isEqualNode(next)) return;

    const select = tag === 'select' && selectControls.get(current);
    if (select) hideNativeSelect(next);
    const selectedIndex = select ? next.selectedIndex : null;
    const selectedValue = select ? next.value : null;
    const field = tag === 'textarea' || (tag === 'input' && current.type !== 'file');
    const focused = field && current === document.activeElement;
    const value = field ? (focused ? current.value : next.value) : null;
    const range = focused ? [current.selectionStart, current.selectionEnd, current.selectionDirection] : null;
    const hostDisabled = current.hasAttribute('data-host-disabled');
    if (hostDisabled) setAttr(current, 'data-host-disabled', next.disabled ? 'template' : 'true');
    for (const name of current.getAttributeNames()) {
      if (hostDisabled && (name === 'disabled' || name === 'data-host-disabled')) continue;
      if (!next.hasAttribute(name)) current.removeAttribute(name);
    }
    for (const { name, value } of next.attributes) setAttr(current, name, value);
    patchChildren(current, next);
    if (field && current.value !== value) {
      current.value = value;
      if (typeof range?.[0] === 'number') current.setSelectionRange(...range);
    }
    if (select) {
      if ((!hostDisabled || select.renderedValue !== selectedValue) && current.selectedIndex !== selectedIndex) {
        current.selectedIndex = selectedIndex;
      }
      select.renderedIndex = selectedIndex;
      select.renderedValue = selectedValue;
    }
  }

  function patchChildren(parent, nextParent) {
    let current = parent.firstChild;
    let next = nextParent.firstChild;
    while (current && next && patchKey(current) === patchKey(next)) {
      patchNode(current, next);
      current = current.nextSibling;
      next = next.nextSibling;
    }
    if (!next) {
      while (current) {
        const stale = current;
        current = current.nextSibling;
        stale.remove();
      }
      return;
    }
    if (!current) {
      while (next) {
        const added = next;
        next = next.nextSibling;
        parent.append(added);
      }
      return;
    }

    const previous = current.previousSibling;
    const byKey = new Map();
    for (let node = parent.lastChild; node !== previous; node = node.previousSibling) {
      const key = patchKey(node);
      if (!byKey.has(key)) byKey.set(key, []);
      byKey.get(key).push(node);
    }
    const pairs = [];
    for (; next; next = next.nextSibling) pairs.push([next, byKey.get(patchKey(next))?.pop()]);
    for (const remaining of byKey.values()) for (const stale of remaining) stale.remove();
    let before = previous ? previous.nextSibling : parent.firstChild;
    for (const [desired, match] of pairs) {
      if (!match) parent.insertBefore(desired, before);
      else {
        if (match !== before) {
          if (before?.nextSibling === match && before.nodeType === Node.TEXT_NODE && !before.nodeValue.trim()) {
            parent.insertBefore(before, match.nextSibling);
          } else {
            parent.insertBefore(match, before);
          }
        }
        patchNode(match, desired);
        before = match.nextSibling;
      }
    }
  }

  function patchHtml(parent, html) {
    const template = document.createElement('template');
    template.innerHTML = html;
    patchChildren(parent, template.content);
  }

  function render() {
    const page = $('#page');
    const { html } = PAGES[S.page]();
    if (S.page !== lastRenderedPage) {
      closeCustomSelect();
      page.innerHTML = html;
      lastRenderedPage = S.page;
    } else if (html === lastRenderedHtml) {
      syncCustomSelects(page);
      return;
    } else {
      const focused = document.activeElement;
      patchHtml(page, html);
      if (document.activeElement !== focused && focused !== document.body) restorePageFocus(page, focused);
    }
    lastRenderedHtml = html;
    syncCustomSelects(page);
  }

  function restorePageFocus(page, focused) {
    if (focused.isConnected) {
      if (page.contains(focused) && !focused.disabled) focused.focus({ preventScroll: true });
      return;
    }
    const focusData = focused?.dataset;
    const byId = focused.id && $(`#${CSS.escape(focused.id)}`, page);
    const matching = [...page.querySelectorAll('[data-act]')].filter((node) =>
      focusData?.act && node.dataset.act === focusData.act && !node.disabled);
    const replacement = (byId && !byId.disabled && byId) || matching.find((node) => node.dataset.arg === focusData.arg) ||
      (focusData?.act === 'moveRule' && matching.find((node) => node.dataset.arg.split(':')[0] === focusData.arg.split(':')[0]));
    (replacement || $('#pageTitle')).focus({ preventScroll: true });
  }

  /* ---------- Selects ---------- */
  let selectPortal;
  let openSelect;

  function hideNativeSelect(select) {
    select.classList.add('sky-sel-native');
    select.tabIndex = -1;
    select.setAttribute('aria-hidden', 'true');
  }

  function enhanceSelect(select) {
    const wrap = document.createElement('span');
    wrap.className = 'sky-sel-wrap';
    wrap.innerHTML = `<button type="button" class="sky-sel-trigger" role="combobox" aria-haspopup="listbox" aria-expanded="false" aria-controls="skySelectList"><span class="sky-sel-val"></span><span class="sky-sel-arrow">${icon('arrow-down')}</span></button>`;
    const trigger = wrap.firstElementChild;
    const control = { trigger, label: trigger.firstElementChild, renderedIndex: select.selectedIndex, renderedValue: select.value };
    select.before(wrap);
    wrap.prepend(select);
    hideNativeSelect(select);
    selectControls.set(select, control);
    trigger.addEventListener('click', () => {
      if (openSelect?.select === select) closeCustomSelect(true);
      else openCustomSelect(select, trigger);
    });
    return control;
  }

  function syncCustomSelects(root = document) {
    if (openSelect && !openSelect.select.isConnected) closeCustomSelect();
    for (const select of root.querySelectorAll('select')) {
      const { trigger, label } = selectControls.get(select) || enhanceSelect(select);
      const value = select.selectedOptions[0]?.label ?? '';
      if (label.textContent !== value) label.textContent = value;
      const fieldLabel = select.labels[0];
      const name = select.getAttribute('aria-label') ?? (fieldLabel && [...fieldLabel.childNodes]
        .filter((node) => node.nodeType === Node.TEXT_NODE).map((node) => node.nodeValue).join('').trim());
      setAttr(trigger, 'aria-label', name || null);
      setAttr(trigger, 'aria-labelledby', select.getAttribute('aria-labelledby'));
      setAttr(trigger, 'aria-describedby', select.getAttribute('aria-describedby'));
      if (trigger.disabled !== select.disabled) trigger.disabled = select.disabled;
      if (openSelect?.select !== select) continue;
      if (select.disabled) closeCustomSelect();
      else refreshSelectMenu();
    }
  }

  function openCustomSelect(select, trigger, direction = 1) {
    if (select.disabled) return;
    closeCustomSelect();
    if (!selectPortal) {
      selectPortal = document.createElement('div');
      selectPortal.id = 'skySelectPortal';
      selectPortal.innerHTML = '<div id="skySelectList" class="sky-sel-menu" role="listbox"></div>';
      document.body.append(selectPortal);
      selectPortal.addEventListener('mousedown', (event) => {
        if (event.target.closest('.sky-sel-opt')) event.preventDefault();
      });
      selectPortal.addEventListener('click', (event) => {
        const option = event.target.closest('.sky-sel-opt');
        if (option) chooseSelectOption(Number(option.dataset.index));
      });
    }
    const menu = selectPortal.firstElementChild;
    // A scroll queued before the click may be delivered after the menu opens.
    const scrollOffsets = new Map();
    for (let ancestor = trigger.parentElement; ancestor; ancestor = ancestor.parentElement) {
      scrollOffsets.set(ancestor, [ancestor.scrollLeft, ancestor.scrollTop]);
    }
    openSelect = { select, trigger, menu, scrollOffsets, activeIndex: -1, markup: null };
    selectPortal.hidden = false;
    trigger.classList.add('is-open');
    trigger.setAttribute('aria-expanded', 'true');
    trigger.focus({ preventScroll: true });
    setAttr(menu, 'aria-label', trigger.getAttribute('aria-label'));
    setAttr(menu, 'aria-labelledby', trigger.getAttribute('aria-labelledby'));
    refreshSelectMenu(direction);
  }

  function closeCustomSelect(restore = false) {
    if (!openSelect) return;
    const { trigger } = openSelect;
    openSelect = null;
    selectPortal.hidden = true;
    trigger.classList.remove('is-open');
    trigger.setAttribute('aria-expanded', 'false');
    trigger.removeAttribute('aria-activedescendant');
    if (restore && trigger.isConnected && !trigger.disabled) trigger.focus({ preventScroll: true });
  }

  function placeSelectMenu(menu, rect) {
    const width = document.documentElement.clientWidth;
    const height = document.documentElement.clientHeight;
    const edge = 8;
    const gap = 6;
    const below = height - rect.bottom - edge - gap;
    const above = rect.top - edge - gap;
    menu.style.minWidth = `${Math.min(rect.width, width - edge * 2)}px`;
    menu.style.removeProperty('--sky-sel-space');
    const flip = menu.offsetHeight > below && above > below;
    menu.style.setProperty('--sky-sel-space', `${Math.max(0, flip ? above : below)}px`);
    menu.style.left = `${Math.max(edge, Math.min(rect.left, width - edge - menu.offsetWidth))}px`;
    menu.style.top = `${flip ? Math.max(edge, rect.top - gap - menu.offsetHeight) : rect.bottom + gap}px`;
  }

  function refreshSelectMenu(direction = 1) {
    const { select, trigger, menu, activeIndex, markup, anchor } = openSelect;
    const html = [...select.options].map((option, i) => {
      const selected = i === select.selectedIndex;
      return `<button type="button" id="skySelectOption-${i}" class="sky-sel-opt${selected ? ' is-selected' : ''}" role="option" aria-selected="${selected}" tabindex="-1" data-index="${i}" ${option.matches(':disabled') ? 'disabled' : ''}><span>${esc(option.label)}</span>${selected ? icon('check') : ''}</button>`;
    }).join('');
    const rect = trigger.getBoundingClientRect();
    openSelect.anchor = rect;
    if (markup === html) {
      if (rect.left !== anchor.left || rect.top !== anchor.top || rect.width !== anchor.width || rect.height !== anchor.height) {
        placeSelectMenu(menu, rect);
      }
      return;
    }
    openSelect.markup = html;
    patchHtml(menu, html);
    placeSelectMenu(menu, rect);
    const enabled = [...menu.children].filter((option) => !option.disabled);
    const candidates = [menu.children[activeIndex], menu.children[select.selectedIndex], direction < 0 ? enabled.at(-1) : enabled[0]];
    highlightSelectOption(candidates.find((option) => option && !option.disabled));
  }

  function highlightSelectOption(option) {
    const { trigger, menu, activeIndex } = openSelect;
    menu.children[activeIndex]?.classList.remove('is-active');
    openSelect.activeIndex = option ? Number(option.dataset.index) : -1;
    setAttr(trigger, 'aria-activedescendant', option?.id ?? null);
    if (option) {
      option.classList.add('is-active');
      option.scrollIntoView({ block: 'nearest' });
    }
  }

  function chooseSelectOption(index) {
    if (!openSelect) return;
    const { select } = openSelect;
    const option = select.options[index];
    if (!option || select.disabled || option.matches(':disabled')) return;
    closeCustomSelect(true);
    if (select.selectedIndex === index) return;
    select.selectedIndex = index;
    select.dispatchEvent(new Event('change', { bubbles: true }));
    syncCustomSelects();
  }

  function handleSelectKey(event) {
    const { key, target } = event;
    const direction = key === 'ArrowDown' ? 1 : key === 'ArrowUp' ? -1 : 0;
    if (openSelect && key === 'Escape') {
      event.preventDefault();
      closeCustomSelect(true);
      return true;
    }
    if (openSelect && key === 'Tab') closeCustomSelect();
    if (!target.matches('.sky-sel-trigger')) return false;
    if (direction) {
      event.preventDefault();
      if (!openSelect) openCustomSelect(target.previousElementSibling, target, direction);
      else {
        const { menu, activeIndex } = openSelect;
        for (let i = activeIndex + direction; i >= 0 && i < menu.children.length; i += direction) {
          if (menu.children[i].disabled) continue;
          highlightSelectOption(menu.children[i]);
          break;
        }
      }
      return true;
    }
    if (openSelect && (key === 'Enter' || key === ' ')) {
      event.preventDefault();
      chooseSelectOption(openSelect.activeIndex);
      return true;
    }
    return false;
  }

  document.addEventListener('pointerdown', (event) => {
    if (openSelect && !openSelect.trigger.contains(event.target) && !selectPortal.contains(event.target)) closeCustomSelect();
  });
  document.addEventListener('focusin', (event) => {
    if (openSelect && event.target !== openSelect.trigger && !selectPortal.contains(event.target)) closeCustomSelect();
  });
  window.addEventListener('resize', () => closeCustomSelect());
  window.addEventListener('scroll', (event) => {
    const source = event.target === window || event.target === document ? document.scrollingElement : event.target;
    const offset = openSelect?.scrollOffsets.get(source);
    if (offset && (source.scrollLeft !== offset[0] || source.scrollTop !== offset[1])) closeCustomSelect();
  }, true);

  /* ---------- Pages ---------- */
  const PAGES = {
    overview() {
      const exit = currentExit();
      const powerAction = S.running ? '停止运行' : '启动运行';
      const wg = tunnelStatus();
      const traffic = (key, label, glyph, speed, total) => {
        const [value, unit] = fmtSpeed(speed);
        return `<div class="traffic-row">
          <span class="takeover-ico">${icon(glyph)}</span>
          <div class="takeover-text"><b>${label}</b><span>累计 <b id="total-${key}">${fmtBytes(total)}</b></span></div>
          <strong class="traffic-rate" id="rate-${key}">${value}<small>${unit}</small></strong>
        </div>`;
      };
      const takeover = (key, label, description, glyph) => `<div class="takeover-row card">
        <span class="takeover-ico">${icon(glyph)}</span>
        <div class="takeover-text"><b>${label}</b><span>${description}</span></div>
        ${switchButton(label, S[key], 'toggle', key)}
      </div>`;
      return {
        html: `<div class="ov-grid">
          <section class="card hero-unified" data-running="${S.running}" aria-labelledby="overviewExit">
            <div class="core-info">
              <div class="core-top-line">
                <h2 id="overviewExit">当前出站</h2>
                <span class="chip ${S.running ? 'good' : ''}"><span class="dot"></span>${S.running ? '运行中' : '已停止'}</span>
              </div>
              <div class="core-exit"><strong>${esc(exit.name)}</strong><span>${esc(exit.detail)}</span></div>
              <div class="core-meta">
                <div class="core-metric"><span>出口 IP</span><div>${exitIpControl(exit)}</div></div>
                <div class="core-metric"><span>本次运行时长</span><b class="core-uptime" id="ovUptime">${fmtUptime()}</b></div>
              </div>
            </div>
            <div class="fiber-field core-fx" aria-hidden="true">
              <svg viewBox="0 0 940 180" preserveAspectRatio="none">
                <g opacity=".22">
                  <path id="fiber-line-0" pathLength="100" d="M210 14 C380 4 560 12 710 46 S794 74 834 90"/>
                  <path id="fiber-line-1" pathLength="100" d="M245 38 C410 18 575 44 705 64 S790 80 834 90"/>
                  <path id="fiber-line-2" pathLength="100" d="M265 64 C430 82 585 38 718 68 S795 84 834 90"/>
                  <path id="fiber-line-3" pathLength="100" d="M250 92 C415 112 575 72 715 86 S795 90 834 90"/>
                  <path id="fiber-line-4" pathLength="100" d="M275 118 C435 98 590 132 722 108 S796 98 834 90"/>
                  <path id="fiber-line-5" pathLength="100" d="M240 144 C415 162 580 126 712 116 S792 104 834 90"/>
                  <path id="fiber-line-6" pathLength="100" d="M205 168 C395 178 585 156 720 128 S796 108 834 90"/>
                  <path id="fiber-line-7" pathLength="100" d="M944 14 C898 12 868 28 852 54 S842 78 834 90"/>
                  <path id="fiber-line-8" pathLength="100" d="M944 76 C904 60 882 68 864 78 S846 90 834 90"/>
                  <path id="fiber-line-9" pathLength="100" d="M944 160 C902 174 872 150 854 124 S842 102 834 90"/>
                </g>
                ${[-.3, -1.7, -3.1, -.9, -2.4, -3.9, -1.3, -2.8, -4.2, -.6].map((delay, i) => `<g class="fiber-pulse" style="--delay: ${delay}s">
                  ${[1, .62, .26].map((opacity, tail) => `<use href="#fiber-line-${i}" style="--tail: ${tail * .125}s; opacity: ${opacity}"/>`).join('')}
                </g>`).join('')}
              </svg>
            </div>
            <div class="core-control">
              <div class="orbit core-fx" aria-hidden="true">
                <svg viewBox="0 0 120 120">
                  <defs>
                    <linearGradient id="orbit-outer-ink" x1="0" y1="60" x2="114" y2="60" gradientUnits="userSpaceOnUse">
                      <stop stop-color="#39aaff" stop-opacity="0"/><stop offset="1" stop-color="#39aaff"/>
                    </linearGradient>
                    <linearGradient id="orbit-inner-ink" x1="120" y1="60" x2="13" y2="60" gradientUnits="userSpaceOnUse">
                      <stop stop-color="#39aaff" stop-opacity="0"/><stop offset="1" stop-color="#72c9ff"/>
                    </linearGradient>
                  </defs>
                  <path d="M6 60 A54 54 0 0 1 108 35" stroke="url(#orbit-outer-ink)"/>
                  <path d="M107 60 A47 47 0 0 1 18 81" stroke="url(#orbit-inner-ink)"/>
                </svg>
              </div>
              <button type="button" class="power ${S.running ? 'on' : ''}" data-act="power" role="switch" aria-checked="${S.running}" title="${powerAction}" aria-label="${powerAction}">${icon('power')}</button>
            </div>
          </section>

          <section class="overview-controls" aria-label="流量与接管">
            <div class="card ov-traffic">
              ${traffic('up', '上传', 'up', S.up, S.totalUp)}
              ${traffic('down', '下载', 'down', S.down, S.totalDown)}
            </div>
            <div class="takeover-stack">
              ${takeover('sysProxy', '系统代理', `127.0.0.1:${S.mixedPort}`, 'globe')}
              ${takeover('tun', '虚拟网卡', '接管系统网络流量', 'lan')}
            </div>
          </section>

          <section class="card mode-card" aria-labelledby="modeTitle">
            <h2 class="card-h" id="modeTitle">出站模式</h2>
            <div class="mode-seg seg" role="radiogroup" aria-labelledby="modeTitle" aria-describedby="modeDescription">
              ${Object.entries(MODES).map(([id, [label]]) => `<button type="button" role="radio" aria-checked="${S.mode === id}" tabindex="${S.mode === id ? 0 : -1}" class="${S.mode === id ? 'on' : ''}" data-act="mode" data-arg="${id}">${label}</button>`).join('')}
            </div>
            <p class="mode-description" id="modeDescription">${MODES[S.mode][1]}</p>
          </section>

          <section class="card wg-bar" aria-label="WireGuard 隧道">
            <button type="button" class="wg-bar-link" data-act="go" data-arg="tunnel">
              <span class="takeover-ico">${icon(wg.peer ? 'tunnel-filled' : 'tunnel')}</span>
              <span class="wg-bar-info">
                <span class="wg-bar-title"><b>隧道</b><span class="chip ${wg.tone}">${wg.label}</span></span>
                ${tunnelDisplay(wg)}
              </span>
              ${icon('chev')}
            </button>
            <div class="wg-bar-actions">
              ${switchButton('WireGuard 隧道', wg.ready && S.tunnel.enabled, 'toggleTunnel', 'overview')}
            </div>
          </section>
        </div>`,
      };
    },

    proxies() {
      const g = S.groups[S.groupIdx] || S.groups[0];
      const exit = currentExit();
      const measuring = g.all.some((node) => S.testing.has(node));

      return {
        html: `
        <section class="card px-current" aria-label="当前出口">
          <div class="px-current-copy"><span class="dim">当前出口 · ${exit.mode}模式</span><b>${esc(exit.name)}</b><span class="dim">${esc(exit.detail)}</span></div>
          ${exitIpControl(exit)}
        </section>
        <div class="px-groups" role="group" aria-label="策略组">
          ${S.groups.map((x, i) => `
            <button type="button" class="px-group" data-key="${esc(x.name)}" data-act="selectGroup" data-arg="${i}" aria-pressed="${i === S.groupIdx}">
              <b>${esc(x.name)}</b><span class="group-count" aria-label="${x.all.length} 个节点">${x.all.length}</span>
              <span class="group-current">${esc(x.now)}</span>
            </button>`).join('')}
        </div>
        <section class="px-main" aria-labelledby="groupTitle">
          <header class="group-heading">
            <div><h2 id="groupTitle">${esc(g.name)}</h2><p class="dim">${g.type === 'Selector' ? 'Selector · 手动选择' : 'URLTest · 自动优选'}</p></div>
            <div class="toolbar">
              <button class="btn" data-act="testGroup" ${measuring ? 'disabled' : ''}>${icon('bolt')}${measuring ? '测速中' : '组内测速'}</button>
              ${g.type === 'Selector' ? `<button class="btn primary" data-act="autoBest" ${measuring ? 'disabled' : ''}>${icon('check')}选择最低延迟</button>` : ''}
            </div>
          </header>
          <div class="nodes">
            ${g.all.map((n) => {
              const selected = g.now === n.name;
              const measured = n.isGroup ? findNode(resolveNode(n.name)) : n;
              const testing = S.testing.has(measured);
              const fav = S.favorites.has(n.name);
              return `<div class="node ${selected ? 'selected' : ''}" data-key="${esc(n.name)}">
                ${g.type === 'Selector'
                  ? `<button type="button" class="nm" data-act="pickNode" data-arg="${esc(n.name)}" aria-pressed="${selected}">${esc(n.name)}</button>`
                  : `<span class="nm">${esc(n.name)}${selected ? '（已选中）' : ''}</span>`}
                <div class="tp"><span>${esc(n.proto)}</span>${n.mult ? `<span class="chip">${n.mult}</span>` : ''}</div>
                <div class="node-end">
                  ${selected ? `<span class="node-check" aria-hidden="true">${icon('check')}</span>` : ''}
                  <button class="star-btn ${fav ? 'on' : ''}" data-act="toggleFav" data-arg="${esc(n.name)}" aria-label="收藏 ${esc(n.name)}" aria-pressed="${fav}" title="收藏节点">${icon('star')}</button>
                </div>
                <span class="lat ${testing ? 'testing' : latCls(measured.delay)}">${testing ? '测速中' : latTxt(measured.delay)}</span>
              </div>`;
            }).join('')}
          </div>
        </section>`,
      };
    },

    profiles() {
      return {
        html: `<div class="card workspace-head">
          <span class="chip good"><span class="dot"></span>当前生效 <b>${esc(activeProfile().name)}</b></span>
          <div class="toolbar">
            <button class="btn" data-act="updateAllProfiles">${icon('refresh')}全部更新</button>
            <button class="btn primary" data-act="openImportProfile">${icon('plus')}导入配置</button>
          </div>
        </div>
        <div class="pf-grid">
          ${S.profiles.map((p) => {
            const pct = p.total ? Math.min(100, (p.used / p.total) * 100) : 0;
            const wgBound = S.tunnel.config && S.tunnel.profileId === p.id;
            return `<div class="card pf ${p.id === S.activeProfileId ? 'active' : ''}" data-key="${p.id}">
              <div class="pf-top">
                <div class="pf-ico">${icon(p.url.startsWith('file') ? 'file' : 'link')}</div>
                <div class="t"><b>${esc(p.name)}</b><span>${esc(p.url)}</span></div>
                ${p.id === S.activeProfileId ? '<span class="chip good"><span class="dot"></span>使用中</span>' : ''}
              </div>
              <div class="pf-tags">
                ${wgBound ? '<span class="chip accent">已绑定 WG</span>' : '<span class="chip">未绑定 WG</span>'}
                ${p.ageEncrypted ? '<span class="chip">Age 加密</span>' : ''}
              </div>
              ${p.total
                ? `<div class="pf-usage"><span class="muted">已用流量</span><b>${p.used} / ${p.total} GB</b></div><div class="bar"><i style="width:${pct}%"></i></div>`
                : `<div class="pf-usage"><span class="muted">本地配置文件</span><b>${p.nodes} 节点</b></div><div class="bar"><i style="width:0%"></i></div>`}
              <div class="pf-foot">
                <span>${p.nodes} 节点</span>·<span>${p.updated}</span>·<span>${p.expire}</span>
                <span class="spacer"></span>
                ${p.id === S.activeProfileId ? '<span class="chip good">当前配置</span>' : `<button class="btn sm" data-act="useProfile" data-arg="${p.id}">设为活动</button>`}
                <button class="btn sm" data-act="updateProfile" data-arg="${p.id}">${icon('refresh')}更新</button>
                <button class="btn sm" data-act="viewYaml" data-arg="${p.id}">${icon('code')}查看 YAML</button>
              </div>
            </div>`;
          }).join('')}
        </div>`,
      };
    },

    routing() {
      const scope = S.rtScope;
      const views = { profile: '配置规则', global: '全局规则', sets: '规则集' };
      const notes = {
        profile: `仅适用于「${activeProfile().name}」。配置追加规则先于全局追加规则匹配。`,
        global: '全局追加规则先于订阅规则匹配，可按配置排除。',
        sets: '规则集按其 RULE-SET 引用所在位置匹配。',
      };
      const rows = visibleRules();
      const ordered = S.rules.filter((r) => r.scope === scope && (scope !== 'profile' || r.profileId === S.activeProfileId));
      const positions = new Map(ordered.map((rule, index) => [rule, index + 1]));
      const movable = ordered.filter((rule) => !rule.locked);
      const status = {
        pending: '<span class="chip warn">待应用</span>',
        applying: '<span class="chip accent">正在模拟应用</span>',
        ready: '<span class="chip good">演示规则已生效</span>',
      };
      const result = S.ruleTestResult ? ruleTest(S.ruleTestResult) : null;
      return {
        html: `
        <div class="card workspace-head">
          <div class="seg" role="group" aria-label="分流视图">
            ${Object.entries(views).map(([id, label]) =>
              `<button class="${scope === id ? 'on' : ''}" data-act="rtScope" data-arg="${id}" aria-pressed="${scope === id}">${label}</button>`
            ).join('')}
          </div>
          <div class="toolbar">
            <button class="btn" data-act="focusRuleTest">${icon('filter')}规则测试</button>
            ${scope === 'sets' ? '' : `<button class="btn primary" data-act="openAddRule">${icon('plus')}新增规则</button>`}
          </div>
          <div class="rt-status-bar">
            <span class="dim">${esc(notes[scope])}</span>${status[S.rtState]}
          </div>
        </div>

        <div class="rt-layout">
          <div class="card table-card">
            <div class="act-head">
              <div class="input" style="flex:1">${icon('search')}<input id="ruleSearch" aria-label="搜索规则" placeholder="搜索规则类型、域名或策略" value="${esc(S.rtSearch)}" /></div>
              <span class="dim">共 ${rows.length} 条</span>
            </div>
            <div class="tbl-wrap">
              <table>
                <thead><tr><th>启用</th><th>顺序</th><th>类型</th><th>匹配内容</th><th>策略</th><th>作用域</th><th>操作</th></tr></thead>
                <tbody>
                  ${rows.map((r) => `
                    <tr data-key="${r.id}">
                      <td>${switchButton(`启用规则 ${r.payload || r.type}`, r.enabled, 'toggleRule', r.id)}</td>
                      <td class="dim">${positions.get(r)}</td>
                      <td><span class="rule-type">${esc(r.type)}</span></td>
                      <td>${r.payload ? esc(r.payload) : '<span class="dim">*</span>'}</td>
                      <td><span class="target ${targetCls(r.target)}">${esc(r.target)}</span></td>
                      <td><span class="chip">${views[r.scope]}</span></td>
                      <td>
                        <div class="toolbar">
                          <button class="icon-btn sm" data-act="moveRule" data-arg="${r.id}:-1" aria-label="上移 ${esc(r.payload || r.type)}" title="上移" ${r.locked || r === movable[0] ? 'disabled' : ''}>${icon('arrow-up')}</button>
                          <button class="icon-btn sm" data-act="moveRule" data-arg="${r.id}:1" aria-label="下移 ${esc(r.payload || r.type)}" title="下移" ${r.locked || r === movable.at(-1) ? 'disabled' : ''}>${icon('arrow-down')}</button>
                          ${scope === 'sets' ? '' : `<button class="icon-btn sm" data-act="delRule" data-arg="${r.id}" aria-label="删除 ${esc(r.payload || r.type)}" title="删除">${icon('trash')}</button>`}
                        </div>
                      </td>
                    </tr>`).join('') || '<tr><td colspan="7" class="empty-state">没有匹配的规则</td></tr>'}
                </tbody>
              </table>
            </div>
          </div>

          <div class="rt-side">
            <div class="card">
              <div class="card-h">${icon('filter')}规则命中测试器</div>
              <div class="tester">
                <div class="input">${icon('link')}<input id="testHostInput" aria-label="测试目的域名或 IP" placeholder="输入域名或 IP" value="${esc(S.ruleTestHost)}" /></div>
                <button class="btn primary" data-act="runRuleTest">${icon('play')}演示匹配</button>
                ${result ? `<div class="tester-res">
                  <div class="r"><span class="dim">命中规则</span><b>${esc(result.rule)}</b></div>
                  <div class="r"><span class="dim">目标策略</span><b class="target ${targetCls(result.target)}">${esc(result.target)}</b></div>
                  <div class="r"><span class="dim">最终出口</span><b>${esc(result.exit)}</b></div>
                </div>` : ''}
              </div>
            </div>
          </div>
        </div>`,
      };
    },

    activity() {
      const tab = S.actTab;
      const q = S.actSearch.toLowerCase();
      const src = tab === 'live' ? S.conns : tab === 'history' ? S.history : S.dnsList;
      const rows = src.filter((item) => {
        if (tab !== 'dns' && S.actChain !== 'all' && item.kind !== S.actChain) return false;
        const fields = [item.app, item.host, item.rule, item.chain, item.node, item.domain, item.answer, item.server];
        if (q && !fields.some((field) => field?.toLowerCase().includes(q))) return false;
        return true;
      });

      const tableHtml = tab === 'dns'
        ? `<thead><tr>
             <th class="col-dns-time">时间</th><th class="col-dns-domain">域名</th><th class="col-dns-type">类型</th>
             <th class="col-dns-ans">解析结果</th><th class="col-dns-up">上游 DNS</th><th class="col-dns-lat">耗时</th>
           </tr></thead>
           <tbody>${rows.map((d) => `
             <tr>
               <td class="col-dns-time dim" title="${d.time}">${d.time}</td>
               <td class="col-dns-domain">
                 <div class="dns-domain" title="${esc(d.domain)}">${esc(d.domain)}</div>
                 <div class="sub-line"><span class="rule-type" title="${d.qtype}">${d.qtype}</span><span title="${d.time}">${d.time}</span></div>
               </td>
               <td class="col-dns-type"><span class="rule-type" title="${d.qtype}">${d.qtype}</span></td>
               <td class="col-dns-ans" title="${esc(d.answer)}">${esc(d.answer)}</td>
               <td class="col-dns-up dim" title="${esc(d.server)}">${esc(d.server)}</td>
               <td class="col-dns-lat lat ${latCls(d.ms)}" title="${d.ms} ms">${d.ms} ms</td>
             </tr>`).join('')}</tbody>`
        : `<thead><tr>
             <th class="col-app">应用</th><th class="col-host">目标地址</th><th class="col-rule">命中规则</th><th class="col-chain">链路</th>
             <th class="col-rate">${tab === 'live' ? '速率 (↓/↑)' : '流量 (↓/↑)'}</th><th class="col-age">${tab === 'live' ? '时长' : '结束'}</th>
           </tr></thead>
           <tbody>${rows.map((c) => {
             const appName = esc(c.app || '系统 / 内核');
             const app = `<span class="app-name${c.app ? '' : ' dim'}" title="${appName}">${appName}</span>`;
             const ruleName = esc(c.rule || '无规则');
             const rule = `<span class="rule-type${c.rule ? '' : ' empty'}" title="${ruleName}">${ruleName}</span>`;
             const node = c.node && c.node !== c.chain ? ` → ${esc(c.node)}` : '';
             const chain = esc(c.chain || '—');
             return `
             <tr data-connection="${c.id}">
               <td class="col-app">${app}</td>
               <td class="col-host">
                 <button type="button" class="row-link" data-act="openConn" data-arg="${tab}:${c.id}" title="${esc(c.host)}" aria-label="查看连接 ${esc(c.host)}">${esc(c.host)}</button>
                 <div class="sub-line">${app}</div>
               </td>
               <td class="col-rule">${rule}</td>
               <td class="col-chain">
                 <div class="chain-line" title="${chain}${node}"><span class="target ${targetCls(c.chain || '')}">${chain}</span>${node ? `<span class="dim">${node}</span>` : ''}</div>
                 <div class="sub-line">${rule}</div>
               </td>
               <td class="col-rate">
                 <div class="rate-stack">
                   <span>↓ <span class="rate-down" data-rate="down">${tab === 'live' ? fmtSpeed(c.downRate || 0).join(' ') : fmtBytes(c.down)}</span></span>
                   <span class="dim">↑ <span class="rate-up" data-rate="up">${tab === 'live' ? fmtSpeed(c.upRate || 0).join(' ') : fmtBytes(c.up)}</span></span>
                 </div>
               </td>
               <td class="col-age dim" title="${esc(c.age)}">${esc(c.age)}</td>
             </tr>`;
           }).join('')}</tbody>`;

      return {
        html: `<div class="activity-content">
          <div class="card workspace-head activity-head">
            <div class="seg" role="group" aria-label="连接视图">
              ${[['live', '活跃连接'], ['history', '历史记录'], ['dns', 'DNS 查询']].map(([k, l]) =>
                `<button class="${tab === k ? 'on' : ''}" data-act="actTab" data-arg="${k}" aria-pressed="${tab === k}">${l}</button>`
              ).join('')}
            </div>
            <div class="activity-filters">
              ${tab !== 'dns' ? `
              <select class="sel" data-act="actChain" aria-label="筛选链路">
                ${[['all', '全部链路'], ['proxy', '代理'], ['direct', '直连'], ['wg', 'WG 隧道'], ['reject', '拦截']].map(([k, l]) =>
                  `<option value="${k}" ${S.actChain === k ? 'selected' : ''}>${l}</option>`
                ).join('')}
              </select>` : ''}
              <div class="input">${icon('search')}<input id="actSearch" aria-label="按应用、域名、规则筛选" placeholder="按应用、域名、规则筛选" value="${esc(S.actSearch)}" /></div>
            </div>
            <div class="toolbar">
              <button class="btn ${S.actPaused ? 'primary' : ''}" data-act="toggle" data-arg="actPaused" aria-pressed="${S.actPaused}">${icon(S.actPaused ? 'play' : 'pause')}${S.actPaused ? '继续监听' : '暂停监听'}</button>
              ${tab === 'live' ? `<button class="btn danger" data-act="closeAllConns" ${!S.conns.length ? 'disabled' : ''}>${icon('x')}断开全部</button>` : ''}
            </div>
          </div>
          <div class="act-stats">
            <div class="card stat"><div class="k">${icon('link')}实时连接</div><div class="v" id="liveCount">${S.conns.length}</div><div class="s">当前活跃会话</div></div>
            <div class="card stat"><div class="k">${icon('pulse')}请求历史</div><div class="v" id="historyCount">${S.history.length}</div><div class="s">已结束的会话</div></div>
            <div class="card stat"><div class="k">${icon('globe')}DNS 查询</div><div class="v">${S.dnsList.length}</div><div class="s">演示查询记录</div></div>
            <div class="card stat"><div class="k">${icon('shield')}已拦截</div><div class="v" id="rejectCount" style="color:var(--bad)">${[...S.conns, ...S.history].filter((c) => c.kind === 'reject').length}</div><div class="s">广告与追踪规则</div></div>
          </div>

          <div class="card table-card activity-list">
            <table class="activity-table">${tableHtml}</table>
            ${rows.length ? '' : '<p class="empty-state">没有匹配的记录</p>'}
          </div>
        </div>`,
      };
    },

    tunnel() {
      const wg = tunnelStatus();
      const tunnel = S.tunnel;
      const entries = directoryEntries();
      const nicOptions = ['以太网 2', '以太网 (Intel I225-V)', 'WLAN'];
      const canDiscover = S.running && wg.ready && tunnel.enabled;
      const stages = [['绑定配置', wg.ready], ['发现目录', wg.current], ['发现对端', wg.peer], ['收到回包', wg.lastReply]];
      const nextStage = stages.findIndex(([, done]) => !done);
      const facts = [
        ['本机 WG 地址', tunnel.config?.localIp || '未配置'],
        ['已发现对端', wg.peer || '未发现'],
        ['最近回包', replyTime(wg.lastReply)],
        ['网卡状态', wg.peer ? '已就绪' : wg.current ? '等待回包' : canDiscover ? '等待目录' : '待启用'],
      ];
      return {
        html: `<div class="tunnel-layout">
          <section class="card tunnel-summary" aria-labelledby="wgTitle">
            <div class="tunnel-identity">
              <span class="takeover-ico">${icon(wg.peer ? 'tunnel-filled' : 'tunnel')}</span>
              <div>
                <div class="wg-bar-title"><h2 id="wgTitle">WireGuard 隧道</h2><span class="chip ${wg.tone}"><span class="dot"></span>${wg.label}</span></div>
                <div class="tunnel-binding">
                  <label for="wgProfile">绑定配置</label>
                  <select class="sel" id="wgProfile" data-act="setWgProfile" ${tunnel.config ? '' : 'disabled'}>
                    <option value="" ${tunnel.profileId === null ? 'selected' : ''}>未绑定</option>
                    ${S.profiles.map((p) => `<option value="${esc(p.id)}" ${tunnel.profileId === p.id ? 'selected' : ''}>${esc(p.name)}</option>`).join('')}
                  </select>
                  ${wg.ready || !activeProfile() ? '' : `<span class="dim">活动配置 ${esc(activeProfile().name)}</span>`}
                </div>
              </div>
            </div>
            <ol class="tunnel-stages" aria-label="链路阶段">${stages.map(([label, done], i) => {
              const current = !done && i === nextStage;
              return `<li class="${done ? 'done' : current ? 'current' : ''}" ${current ? 'aria-current="step"' : ''}>
                <span class="step-mark" aria-hidden="true">${done ? icon('check') : i + 1}</span>
                <span>${label}<span class="sr-only">，${done ? '已完成' : current ? '当前步骤' : '未完成'}</span></span>
              </li>`;
            }).join('')}</ol>
            <div class="toolbar tunnel-actions">
              <button class="btn" data-act="refreshWgPeers" ${wg.current ? '' : 'disabled'}>${icon('refresh')}刷新对端</button>
              <button class="btn primary" data-act="openWgJsonImport">${icon('plus')}导入 JSON 配置</button>
            </div>
            ${wg.state === 'blocked' ? `<div class="tunnel-warning">
              ${icon('alert')}<span role="status">隧道关闭，代理流量已阻断。</span>
              <button class="btn sm danger" data-act="toggleWgRoutes">${icon('x')}关闭扩展并恢复原入口</button>
            </div>` : ''}
          </section>
          <section class="card tunnel-panel" aria-labelledby="wgLinkTitle">
            <h2 class="card-h" id="wgLinkTitle">${icon('pulse')}链路状态</h2>
            <dl class="tunnel-facts">${facts.map(([label, value]) => `<div><dt>${label}</dt><dd>${esc(value)}</dd></div>`).join('')}</dl>
            <label class="tunnel-nic">物理网卡
              <select class="sel" data-act="setWgNic" aria-describedby="wgNicHint">
                ${nicOptions.map((n) => `<option value="${n}" ${tunnel.nic === n ? 'selected' : ''}>${n}</option>`).join('')}
              </select>
            </label>
            <p class="dim tunnel-note"><span id="wgNicHint">切换网卡会自动重绑并重新发现对端。</span></p>
          </section>
          <section class="card tunnel-panel tunnel-directories" aria-labelledby="wgDirectoryTitle">
            <div class="tunnel-panel-head">
              <h2 class="card-h" id="wgDirectoryTitle">${icon('link')}目录端点</h2>
              <div class="toolbar">
                <button class="btn sm" data-act="wgSelfCheck" ${canDiscover ? '' : 'disabled'}>自检</button>
                <button class="btn sm" data-act="simulatePrimary" ${canDiscover ? '' : 'disabled'} title="模拟主目录超时">${tunnel.primaryTimedOut ? '重试主目录' : '主目录超时'}</button>
                <button class="btn sm" data-act="switchWgNic" ${canDiscover ? '' : 'disabled'} title="模拟网卡切换">网卡切换</button>
              </div>
            </div>
            <div class="endpoint-list">
              ${entries.map((entry, index) => `<div class="endpoint-row">
                <b>${index ? `备用目录 ${index}` : '主目录'}</b><span class="endpoint-address">${esc(directoryAddress(entry))}</span>
                ${canDiscover && !index && tunnel.primaryTimedOut ? '<span class="chip warn">超时</span>'
                  : wg.current === entry ? '<span class="chip accent">当前命中</span>'
                  : `<span class="chip">${index ? '备用待命' : '待命'}</span>`}
              </div>`).join('') || '<p class="empty-state">导入私有 JSON 后显示目录端点。</p>'}
            </div>
            <div class="tunnel-policy">
              <div>
                <strong>容灾策略</strong>
                <p class="dim">${entries.length > 1 ? '主目录超时自动切换备用' : '未配置备用目录'} · 网卡切换时重绑活动目录</p>
              </div>
              <span class="chip ${wg.current ? 'accent' : canDiscover ? 'warn' : ''}">${wg.current ? '已生效' : canDiscover ? '无活动目录' : '待启用'}</span>
            </div>
          </section>
          <section class="card tunnel-settings" aria-labelledby="wgSettings">
            <h2 class="card-h" id="wgSettings">${icon('sliders')}隧道开关</h2>
            <div class="set-row">
              <div class="t"><b>WireGuard 隧道</b><span id="wgSwitchHint">连接家庭路由器，建立加密链路。</span></div>
              ${switchButton('WireGuard 隧道', wg.ready && tunnel.enabled, 'toggleTunnel', 'detail', 'aria-describedby="wgSwitchHint"')}
            </div>
            <div class="set-row">
              <div class="t"><b>隧道路由扩展</b><span id="wgRoutesHint">将绑定配置的代理流量送入隧道，隧道关闭时阻断。</span></div>
              ${switchButton('隧道路由扩展', wg.ready && tunnel.routes, 'toggleWgRoutes', '', `aria-describedby="wgRoutesHint" ${!wg.ready ? 'disabled' : ''}`)}
            </div>
          </section>
        </div>`,
      };
    },

    settings() {
      const sec = (id, title, rows) => `<div class="set-sec" id="set-${id}"><h3>${title}</h3><div class="card set-group">${rows.join('')}</div></div>`;
      const row = (t, d, ctrl) => `<div class="set-row"><div class="t"><b>${t}</b><span>${d}</span></div>${ctrl}</div>`;

      return {
        html: `
          <div>
            ${sec('appearance', '外观与主题', [
              row('主题风格', '纯白无灰（默认）、深邃暗色、纯黑 OLED', `
                <div class="seg">
                  ${[['light', '纯白无灰'], ['dark', '深邃暗色'], ['black', '纯黑 OLED']].map(([k, l]) =>
                    `<button class="${S.theme === k ? 'on' : ''}" data-act="setTheme" data-arg="${k}" aria-pressed="${S.theme === k}">${l}</button>`
                  ).join('')}
                </div>`),
              row('主题强调色', `${ACCENTS.length} 种双色和谐强调色实时切换`, `
                <div class="swatches">
                  ${ACCENTS.map((a) => `<button type="button" class="swatch ${S.accent === a.id ? 'on' : ''}" style="background:${S.accent === a.id ? 'var(--accent)' : a.color}" data-act="setAccent" data-arg="${a.id}" aria-label="${a.label}" aria-pressed="${S.accent === a.id}" title="${a.label}"></button>`).join('')}
                </div>`),
              row('侧边栏背景模糊', '在 Dock 中预览半透明磨砂效果', switchButton('侧边栏背景模糊', S.dockBlur, 'toggleDockBlur')),
              row('紧凑界面密度', '减小卡片与表格内边距', switchButton('紧凑界面密度', S.compact, 'toggleCompact')),
            ])}

            ${sec('network', '网络与 DNS 覆写', [
              row('系统代理', `<span id="networkProxyAddress">与首页联动控制 127.0.0.1:${S.mixedPort}</span>`, switchButton('系统代理', S.sysProxy, 'toggle', 'sysProxy')),
              row('虚拟网卡', 'FlClashWintun 全栈三层接管', switchButton('虚拟网卡', S.tun, 'toggle', 'tun')),
              row('混合端口', '<span id="portHint">HTTP 与 SOCKS5 共用监听端口，范围 1–65535</span>', `<input id="mixedPortInput" class="sel" style="width:96px" type="number" min="1" max="65535" step="1" required value="${S.mixedPort}" data-act="setPort" aria-describedby="portHint" aria-label="混合端口" />`),
              row('IPv6', S.ipv6ForcedByTunnel ? '当前 WireGuard 隧道配置启用了 IPv6' : '启用 IPv6 解析与出站支持', switchButton('IPv6', S.ipv6, 'toggle', 'ipv6')),
              row('DNS 模式', '选择 DNS 覆写，或继承配置的设置', `
                <select class="sel" data-act="setDnsMode" aria-label="DNS 模式">
                  ${[['inherit', '继承配置'], ['normal', 'normal'], ['fake-ip', 'fake-ip'], ['redir-host', 'redir-host'], ...(S.dnsMode === 'hosts' ? [['hosts', 'hosts']] : [])].map(([mode, label]) => `<option value="${mode}" ${S.dnsMode === mode ? 'selected' : ''}>${label}</option>`).join('')}
                </select>`),
            ])}

            ${sec('tools', '工具与诊断', [
              row('清空 DNS 缓存', '演示刷新 Fake-IP 与域名解析缓存', `<button class="btn sm" data-act="flushDns">${icon('trash')}立即清空</button>`),
              row('核心内存 GC', `模拟内核内存占用 ${S.memMb} MB`, `<button class="btn sm" data-act="runGc">${icon('cpu')}释放内存</button>`),
              row('Geo 数据库更新', '演示更新 GeoIP / GeoSite / ASN 规则库', `<button class="btn sm" data-act="updateGeo">${icon('globe')}检查并更新</button>`),
            ])}

            ${sec('backup', '备份与恢复', [
              row('WebDAV 服务地址', esc(S.webdav.url), `<span class="chip">演示地址</span>`),
              row('版本化备份快照', `${S.webdav.snapshots.length} 个演示快照。${BACKUP_POLICY}。`, `<button class="btn sm primary" data-act="openSnapshotsModal">${icon('cloud')}管理备份快照</button>`),
              row('实时日志', '查看内核运行日志', `<button class="btn sm" data-act="openLogsDrawer">${icon('log')}查看日志</button>`),
            ])}

            ${sec('about', '关于与版本', [
              row('FlClash Desktop', 'v0.9.5 · mihomo 1.19.33 · GPL-3.0', `<button class="btn sm" data-act="checkUpdate">${icon('refresh')}检查更新</button>`),
            ])}
          </div>`,
      };
    },
  };

  /* ---------- Drawer & Modal ---------- */
  const focusable = 'button:not(:disabled), a[href], input:not(:disabled), select:not(:disabled, .sky-sel-native), textarea:not(:disabled), [tabindex="0"]';

  function syncOverlays() {
    const modalOpen = !$('#modalWrap').inert;
    const drawerOpen = $('#drawer').classList.contains('open');
    $('#drawer').inert = modalOpen || !drawerOpen;
    $('#drawer').setAttribute('aria-hidden', String($('#drawer').inert));
    $('#sidebar').inert = modalOpen || drawerOpen;
    $('.main').inert = modalOpen || drawerOpen;
  }

  function restoreFocus(previous) {
    const element = previous?.isConnected ? previous
      : previous?.dataset.act ? [...document.querySelectorAll('[data-act]')].find((candidate) =>
        candidate.dataset.act === previous.dataset.act && candidate.dataset.arg === previous.dataset.arg && !candidate.disabled)
        : null;
    (element || $('#pageTitle')).focus({ preventScroll: true });
  }

  function openDrawer(html, yaml = false) {
    closeCustomSelect();
    const drawer = $('#drawer');
    if (!drawer.classList.contains('open')) drawerReturn = document.activeElement;
    $('#drawerInner').innerHTML = html;
    drawer.classList.toggle('yaml-drawer', yaml);
    if (!yaml) yamlViewer = null;
    drawer.classList.add('open');
    $('#scrim').classList.add('open');
    syncOverlays();
    syncCustomSelects(drawer);
    $(focusable, drawer)?.focus();
  }

  function closeDrawer() {
    const drawer = $('#drawer');
    if (!drawer.classList.contains('open')) return;
    closeCustomSelect();
    drawer.classList.remove('open');
    if (drawer.classList.contains('yaml-drawer')) {
      drawer.classList.remove('yaml-drawer');
      $('#drawerInner').replaceChildren();
      yamlViewer = null;
    }
    $('#scrim').classList.remove('open');
    syncOverlays();
    restoreFocus(drawerReturn);
    drawerReturn = null;
  }

  const yamlQuoted = /"(?:\\.|[^"\\])*"|'(?:''|[^'])*'/.source;
  const yamlSyntax = new RegExp([
    /(?<comment>(?<!\S)#.*)/.source,
    /(?<dash>(?<=^\s*)-(?=\s|$))/.source,
    String.raw`(?<key>(?<=^\s*(?:-\s+)?|[{,]\s*)(?:${yamlQuoted}|[^\s"'#{}\[\],:][^#{}\[\],:]*?)(?=:(?:\s|[\[\]{},]|$)))`,
    /(?<literal>(?<![^\s[\]{},:])(?:true|false|null|~)(?=\s*(?:[\[\]{},#]|$)))/.source,
    /(?<number>(?<![^\s[\]{},:])[+-]?(?:0x[\da-f]+|0o[0-7]+|(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?)(?=\s*(?:[\[\]{},#]|$)))/.source,
    String.raw`(?<string>${yamlQuoted}|(?<=[:\-]\s+|[\[{,]\s*)[^\s"'#{}\[\],][^#{}\[\],]*)`,
  ].join('|'), 'gi');

  function yamlLineHtml(line, matches = []) {
    let offset = 0;
    let tokenIndex = 0;
    const renderUntil = (end) => {
      let html = '';
      while (offset < end) {
        const token = line.tokens[tokenIndex];
        const inToken = token && offset >= token.start;
        const stop = Math.min(end, inToken ? token.end : token?.start ?? end);
        const text = esc(line.text.slice(offset, stop));
        html += inToken ? `<span class="yaml-${token.kind}">${text}</span>` : text;
        offset = stop;
        if (offset === token?.end) tokenIndex += 1;
      }
      return html;
    };
    let html = '';
    for (const match of matches) {
      html += `${renderUntil(match.index)}<mark>${renderUntil(match.index + match[0].length)}</mark>`;
    }
    return html + renderUntil(line.text.length);
  }

  function openYamlDrawer(title, yaml, subtitle) {
    const lines = yaml ? yaml.split(/\r\n?|\n/).map((text) => ({
      text,
      tokens: [...text.matchAll(yamlSyntax)].map((match) => ({
        start: match.index,
        end: match.index + match[0].length,
        kind: Object.keys(match.groups).find((kind) => match.groups[kind] !== undefined),
      })),
    })) : [];
    yamlViewer = { yaml, lines, matches: [], index: -1 };
    openDrawer(`
      <div class="drawer-h yaml-head">
        <div class="yaml-heading">
          <h3 id="drawerTitle" title="${esc(title)}">${esc(title)}</h3>
          <span class="chip accent">YAML</span>
          <span class="chip">${lines.length} 行</span>
        </div>
        <button type="button" class="btn sm" data-act="copyYaml" ${yaml ? '' : 'disabled'}>${icon('copy')}复制</button>
        <button type="button" class="icon-btn" data-act="closeDrawer" aria-label="关闭 YAML 抽屉">${icon('x')}</button>
      </div>
      <p class="dim yaml-subtitle">${esc(subtitle)}</p>
      <div class="yaml-toolbar" role="search" aria-label="搜索 YAML">
        <label class="input">${icon('search')}<input id="yamlSearch" type="search" placeholder="搜索 YAML" aria-label="搜索 YAML" autocomplete="off" spellcheck="false" /></label>
        <span class="dim yaml-matches" id="yamlMatches" role="status">0 / 0</span>
        <button type="button" class="icon-btn sm" data-act="yamlPrev" aria-label="上一处" title="上一处（Shift+Enter）" disabled>${icon('arrow-up')}</button>
        <button type="button" class="icon-btn sm" data-act="yamlNext" aria-label="下一处" title="下一处（Enter）" disabled>${icon('arrow-down')}</button>
      </div>
      <div class="yaml-code" id="yamlCode" role="region" aria-label="YAML 内容" tabindex="0">${lines.map((line, i) =>
        `<code class="yaml-line" data-line="${i + 1}">${yamlLineHtml(line)}</code>`
      ).join('') || '<p class="dim">配置内容为空</p>'}</div>`, true);
    const rows = $('#yamlCode').children;
    lines.forEach((line, i) => { line.element = rows[i]; });
    $('#yamlSearch').focus({ preventScroll: true });
  }

  function searchYaml(value) {
    if (!yamlViewer) return;
    const query = value ? new RegExp(value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'gi') : null;
    for (const line of yamlViewer.lines) {
      const matches = query ? [...line.text.matchAll(query)] : [];
      if (matches.length || line.matched) line.element.innerHTML = yamlLineHtml(line, matches);
      line.matched = matches.length > 0;
    }
    yamlViewer.matches = [...$('#yamlCode').querySelectorAll('mark')];
    yamlViewer.index = -1;
    const hasMatches = yamlViewer.matches.length > 0;
    $('[data-act="yamlPrev"]').disabled = !hasMatches;
    $('[data-act="yamlNext"]').disabled = !hasMatches;
    if (hasMatches) moveYamlMatch(1);
    else $('#yamlMatches').textContent = '0 / 0';
  }

  function moveYamlMatch(step) {
    if (!yamlViewer?.matches.length) return;
    const { matches, index } = yamlViewer;
    matches[index]?.classList.remove('current');
    yamlViewer.index = (index + step + matches.length) % matches.length;
    const match = matches[yamlViewer.index];
    match.classList.add('current');
    match.scrollIntoView({ block: 'center', inline: 'nearest' });
    $('#yamlMatches').textContent = `${yamlViewer.index + 1} / ${matches.length}`;
  }

  async function copyYaml() {
    if (!yamlViewer?.yaml) return;
    try {
      await navigator.clipboard.writeText(yamlViewer.yaml);
      toast('已复制 YAML');
    } catch {
      toast('复制失败，可选中文本后手动复制', 'warn', 'alert');
    }
  }

  function openModal({ title, sub = '', body, foot = '' }) {
    closeCustomSelect();
    const wrap = $('#modalWrap');
    if (wrap.inert) modalReturn = document.activeElement;
    modalRevision += 1;
    $('#modalTitle').textContent = title;
    $('#modalSub').textContent = sub;
    $('#modalBody').innerHTML = body;
    $('#modalFoot').innerHTML = foot;
    wrap.classList.add('open');
    wrap.inert = false;
    wrap.setAttribute('aria-hidden', 'false');
    syncOverlays();
    syncCustomSelects(wrap);
    ($(focusable, $('#modalBody')) || $('#modalCloseBtn')).focus();
  }

  function closeModal() {
    const wrap = $('#modalWrap');
    if (wrap.inert) return;
    closeCustomSelect();
    modalRevision += 1;
    wrap.classList.remove('open');
    wrap.inert = true;
    wrap.setAttribute('aria-hidden', 'true');
    $('#modalBody').replaceChildren();
    $('#modalFoot').replaceChildren();
    syncOverlays();
    restoreFocus(modalReturn);
    modalReturn = null;
  }

  function openConnDrawer(arg) {
    const [tab, id] = arg.split(':');
    const c = (tab === 'live' ? S.conns : S.history).find((x) => x.id === +id);
    if (!c) return;
    openDrawer(`
      <div class="drawer-h">
        <h3 id="drawerTitle">${esc(c.host)}</h3>
        <button class="icon-btn" data-act="closeDrawer" aria-label="关闭抽屉">${icon('x')}</button>
      </div>
      <div class="chain">
        <span class="chip">${esc(c.app || '系统 / 内核')}</span>${icon('chev')}
        <span class="chip">${esc(c.rule || '无规则')}</span>${icon('chev')}
        <span class="chip accent">${esc(c.chain)}</span>
        ${c.node !== c.chain ? `${icon('chev')}<span class="chip">${esc(c.node)}</span>` : ''}
      </div>
      <div class="dl">
        <div class="dl-row"><span class="k">协议</span><span class="v">${esc(c.net)}</span></div>
        <div class="dl-row"><span class="k">来源地址</span><span class="v">${esc(c.src)}</span></div>
        <div class="dl-row"><span class="k">目标主机</span><span class="v">${esc(c.host)}</span></div>
        <div class="dl-row"><span class="k">命中规则</span><span class="v">${esc(c.rule || '无规则')}</span></div>
        <div class="dl-row"><span class="k">最终出口</span><span class="v">${esc(c.node)}</span></div>
        <div class="dl-row"><span class="k">下载 / 上传</span><span class="v">${fmtBytes(c.down)} / ${fmtBytes(c.up)}</span></div>
      </div>
      <div id="probeResultArea"></div>
      <div class="toolbar">
        <button class="btn primary" data-act="connToRule" data-arg="${esc(c.host.replace(/:\d+$/, '').replace(/^\[|\]$/g, ''))}">${icon('plus')}预填分流规则</button>
        <button class="btn" data-act="probeHttps">${icon('bolt')}演示 HTTPS 探测</button>
        ${tab === 'live' ? `<button class="btn danger" data-act="closeOneConn" data-arg="${c.id}">${icon('x')}断开此连接</button>` : ''}
      </div>
    `);
  }

  function appendLog(lv, msg) {
    S.logs.push({ time: replyTime(Date.now()), lv, msg });
    if (S.logs.length > 160) S.logs.shift();
    if (!S.logPaused) renderLogs();
  }

  const logMarkup = new WeakMap();

  function renderLogs() {
    const box = $('#drawerLogBox');
    if (!box) return;
    const rows = (S.logPaused ? S.logSnapshot : S.logs).filter((log) =>
      S.logFilter === 'all' || S.logFilter === log.lv);
    const html = rows.map((l) => `<div class="log-line"><span class="t">${l.time}</span><span class="lv ${l.lv}">${l.lv.toUpperCase()}</span><span class="m">${esc(l.msg)}</span></div>`).join('')
      || '<p class="empty-state">此级别暂无日志</p>';
    if (html !== logMarkup.get(box)) {
      const scroll = box.scrollTop;
      patchHtml(box, html);
      logMarkup.set(box, html);
      if (!S.logFollow) box.scrollTop = scroll;
    }
    if (S.logFollow) box.scrollTop = box.scrollHeight;
  }

  function openLogsDrawer() {
    openDrawer(`
      <div class="drawer-h">
        <h3 id="drawerTitle">内核日志（演示）</h3>
        <button class="icon-btn" data-act="closeDrawer" aria-label="关闭日志抽屉">${icon('x')}</button>
      </div>
      <div class="log-toolbar toolbar">
        <label>级别 <select class="sel" data-act="logFilter">
          ${[['all', '全部'], ['info', 'Info'], ['warn', 'Warn'], ['error', 'Error']].map(([id, label]) =>
            `<option value="${id}" ${S.logFilter === id ? 'selected' : ''}>${label}</option>`).join('')}
        </select></label>
        <button class="btn sm" data-act="toggleLogPause" aria-pressed="${S.logPaused}">${icon(S.logPaused ? 'play' : 'pause')}<span>${S.logPaused ? '继续刷新' : '暂停刷新'}</span></button>
        <label class="log-follow"><input type="checkbox" data-act="logFollow" ${S.logFollow ? 'checked' : ''}> 跟随最新</label>
      </div>
      <div class="log-box" id="drawerLogBox" tabindex="0" role="region" aria-label="模拟日志记录"></div>
    `);
    renderLogs();
  }

  function openSnapshotsModal() {
    openModal({
      title: '版本化备份快照管理',
      sub: '演示创建、编辑和恢复快照',
      body: `
        <p>${BACKUP_POLICY}。</p>
        <div class="toolbar">
          <div class="input" style="flex:1"><input id="snapNoteInput" aria-label="快照备注" placeholder="输入新快照备注，如：调整分流规则前" /></div>
          <button class="btn primary" data-act="createSnapshot">${icon('plus')}新建备注快照</button>
        </div>
        <div class="dl">
          ${S.webdav.snapshots.map((s) => `
            <div class="dl-row" style="flex-direction:column;align-items:stretch;gap:8px">
              <div class="toolbar snapshot-row">
                <b style="font-size:13px">${esc(s.name)}</b>
                <span class="dim" style="font-size:12px">${s.date} · ${s.size}</span>
              </div>
              <div class="toolbar snapshot-row">
                <span class="muted" style="font-size:13px">${esc(s.note)}</span>
                <div class="toolbar">
                  <button class="btn sm" data-act="editSnapNote" data-arg="${s.id}">${icon('edit')}改备注</button>
                  <button class="btn sm primary" data-act="confirmRestoreSnap" data-arg="${s.id}">恢复</button>
                  <button class="btn sm danger" data-act="delSnap" data-arg="${s.id}">${icon('trash')}</button>
                </div>
              </div>
            </div>`).join('')}
        </div>`,
      foot: `<button class="btn" data-act="closeModal">关闭</button>`,
    });
  }

  function triggerHotApply() {
    clearTimeout(S.rtTimer);
    S.rtState = 'pending';
    if (S.page === 'routing') render();
    S.rtTimer = setTimeout(() => {
      S.rtState = 'applying';
      if (S.page === 'routing') render();
      S.rtTimer = setTimeout(() => {
        S.rtState = 'ready';
        if (S.page === 'routing') render();
        appendLog('info', '[演示] 分流规则已应用');
        toast('演示分流规则已应用');
      }, 220);
    }, 300);
  }

  function formError(error) {
    $('#formError').textContent = error;
  }

  function parseTunnelJson(raw) {
    if (!raw.trim()) throw new Error('请选择 JSON 文件、粘贴配置或填入演示数据。');
    let data;
    try {
      data = JSON.parse(raw.replace(/^\uFEFF/, ''));
    } catch {
      throw new Error('JSON 格式有误，请检查文件或粘贴内容。');
    }
    const fail = (message) => { throw new Error(message); };
    const readDirectory = (entry, label) => {
      const address = typeof (entry?.address ?? entry?.endpoint) === 'string'
        ? (entry.address ?? entry.endpoint).trim() : '';
      let url;
      try {
        if (!address || /\s/.test(address)) throw new Error();
        url = new URL(address.includes('://') ? address : `https://${address}`);
      } catch {
        fail(`${label}需要有效的 HTTPS 地址或主机端点。`);
      }
      if (!url.hostname || url.protocol !== 'https:' || url.username || url.password || url.hash) {
        fail(`${label}需要有效的 HTTPS 地址或主机端点。`);
      }
      if (typeof entry?.pin !== 'string' || !/^[a-f0-9]{64}$/i.test(entry.pin)) {
        fail(`${label}的 pin 需要 64 位十六进制字符。`);
      }
      if (typeof entry?.token !== 'string' || entry.token.trim().length < 12) {
        fail(`${label}的 Token 至少需要 12 个字符。`);
      }
      return { address, pin: entry.pin, token: entry.token.trim() };
    };
    const localIp = typeof data?.localIp === 'string' ? data.localIp.trim() : '';
    const [host, prefix, extra] = localIp.split('/');
    if (!host || extra !== undefined) fail('本机 WG 地址需要有效的 IP/CIDR。');
    if (host.includes(':')) {
      try { new URL(`https://[${host}]`); } catch { fail('本机 WG IPv6 地址无效。'); }
    } else if (!/^\d{1,3}(?:\.\d{1,3}){3}$/.test(host) || host.split('.').some((part) => Number(part) > 255)) {
      fail('本机 WG IPv4 地址无效。');
    }
    if (!/^\d+$/.test(prefix ?? '') || Number(prefix) > (host.includes(':') ? 128 : 32)) {
      fail('本机 WG 地址的 CIDR 前缀无效。');
    }
    if (typeof data?.privateKey !== 'string' || !/^[A-Za-z0-9+/]{43}=$/.test(data.privateKey.trim())) {
      fail('WireGuard 私钥需要 Base64 编码的 32 字节。');
    }
    const primaryDirectory = readDirectory(data.primaryDirectory || data, '主目录');
    const backups = data.fallbackDirectories ?? [];
    if (!Array.isArray(backups)) fail('fallbackDirectories 需要是目录列表。');
    const fallbackDirectories = backups.map((entry, index) => readDirectory(entry, `备用目录 ${index + 1}`));
    const canonical = [primaryDirectory, ...fallbackDirectories].map((entry) =>
      new URL(entry.address.includes('://') ? entry.address : `https://${entry.address}`).href);
    if (new Set(canonical).size !== canonical.length) fail('主目录与备用目录地址须互不重复。');
    return { localIp, privateKey: data.privateKey.trim(), primaryDirectory, fallbackDirectories };
  }

  function rebindNic(name) {
    S.tunnel.nic = name;
    reconnectTunnel({ directory: S.tunnel.directory, timedOut: S.tunnel.primaryTimedOut,
      follow: !S.tunnel.primaryTimedOut || S.tunnel.directory > 0 });
    appendLog('info', `[演示] 已切换物理网卡至 ${name}，${tunnelStatus().current ? '正在重绑隧道' : '等待隧道启用'}`);
    toast(`演示网卡切换：${name}`);
    render();
  }

  function openRuleDraft(payload = '') {
    const scope = S.rtScope === 'global' ? 'global' : 'profile';
    const scopeLabel = scope === 'global' ? '全局规则' : '配置规则';
    const targets = scope === 'global'
      ? ['DIRECT', 'REJECT']
      : S.profileRuleTargets ?? [...S.groups.map(group => group.name), '__HOME_ROUTER_WG__', 'DIRECT', 'REJECT'];
    openModal({
      title: '新增分流规则',
      sub: `保存至${scopeLabel}，随后演示热应用。`,
      body: `
        <label class="field">规则类型<select id="newRuleType"><option>DOMAIN-SUFFIX</option><option>DOMAIN</option><option>DOMAIN-KEYWORD</option><option>IP-CIDR</option><option>GEOIP</option></select></label>
        <label class="field">匹配内容<input id="newRulePayload" value="${esc(payload)}" placeholder="example.com" required /></label>
        <label class="field">目标策略<select id="newRuleTarget" data-scope="${scope}" data-profile-id="${esc(S.activeProfileId ?? '')}">${targets.map(target => `<option>${esc(target)}</option>`).join('')}</select></label>
        <p class="form-error" id="formError" role="alert"></p>`,
      foot: `<button class="btn" data-act="closeModal">取消</button><button class="btn primary" data-act="submitAddRule">添加规则</button>`,
    });
    if (payload) $('#newRulePayload').focus();
  }

  function endConnections(closed) {
    if (!closed.length) return;
    const ids = new Set(closed.map((c) => c.id));
    S.conns = S.conns.filter((c) => !ids.has(c.id));
    S.history.unshift(...closed.map((c) => ({ ...c, age: replyTime(Date.now()) })));
    if (S.page === 'activity') render();
  }

  /* ---------- Actions ---------- */
  async function act(a, arg) {
    switch (a) {
      case 'go': closeDrawer(); go(arg); break;
      case 'power':
        S.running = !S.running;
        if (S.running) {
          S.startedAt = Date.now();
          S.totalUp = 0;
          S.totalDown = 0;
        } else {
          S.up = S.down = 0;
          updateTraffic();
          endConnections(S.conns);
        }
        reconnectTunnel();
        appendLog('info', S.running ? '[演示] 代理核心已启动' : '[演示] 代理核心已停止');
        render();
        break;
      case 'mode':
        S.mode = arg;
        S.groupIdx = arg === 'global' ? S.groups.findIndex((g) => g.name === 'GLOBAL') : 0;
        toast(`已切换至${MODES[arg][0]}模式`);
        render();
        break;
      case 'toggle':
        S[arg] = !S[arg];
        render();
        break;
      case 'toggleTunnel': {
        if (!tunnelReady()) {
          if (arg === 'overview') go('tunnel');
          else if (!S.tunnel.config) act('openWgJsonImport');
          else {
            $('[data-act="setWgProfile"]').focus();
            toast('请先绑定当前活动配置。', 'warn', 'alert');
          }
          break;
        }
        S.tunnel.enabled = !S.tunnel.enabled;
        reconnectTunnel();
        const wg = tunnelStatus();
        if (wg.state === 'blocked') endConnections(S.conns.filter((conn) => conn.kind === 'proxy' || conn.kind === 'wg'));
        else if (!S.tunnel.enabled) endConnections(S.conns.filter((conn) => conn.kind === 'wg'));
        appendLog(wg.state === 'blocked' ? 'warn' : 'info', `[演示] ${wg.label}`);
        render();
        break;
      }
      case 'toggleWgRoutes': {
        S.tunnel.routes = !S.tunnel.routes;
        const wg = tunnelStatus();
        if (wg.state === 'blocked') endConnections(S.conns.filter((conn) => conn.kind === 'proxy'));
        appendLog(wg.state === 'blocked' ? 'warn' : 'info', `[演示] 隧道路由扩展已${S.tunnel.routes ? '开启' : '关闭，恢复原订阅入口'}`);
        render();
        break;
      }
      case 'refreshWgPeers':
        reconnectTunnel({ directory: S.tunnel.directory, timedOut: S.tunnel.primaryTimedOut });
        render();
        break;
      case 'wgSelfCheck': {
        const wg = tunnelStatus();
        const tone = wg.peer ? 'good' : 'warn';
        appendLog(wg.peer ? 'info' : 'warn', `[演示] 隧道自检：${wg.label}`);
        toast(`演示自检：${wg.label}`, tone);
        break;
      }
      case 'simulatePrimary': {
        if (S.tunnel.primaryTimedOut) {
          reconnectTunnel();
          appendLog('info', '[演示] 正在重试主目录');
        } else {
          const fallback = directoryEntries().length > 1;
          reconnectTunnel({ directory: fallback ? 1 : 0, timedOut: true, follow: fallback });
          appendLog('warn', fallback ? '[演示] 主目录超时，已切备用目录' : '[演示] 主目录超时，未配置备用目录');
        }
        render();
        break;
      }
      case 'switchWgNic':
        rebindNic(S.tunnel.nic === 'WLAN' ? '以太网 2' : 'WLAN');
        break;
      case 'openWgJsonImport':
        openModal({
          title: '导入 WireGuard 私有 JSON',
          sub: '配置保留在本次原型会话中。也可以填入演示数据。',
          body: `
            <label class="field">选择 JSON 文件<input id="wgJsonFile" data-act="readWgFile" type="file" accept=".json,application/json" /></label>
            <label class="field">配置 JSON<textarea id="wgJsonInput" rows="7" spellcheck="false" autocomplete="off" placeholder="localIp、privateKey、primaryDirectory 与 fallbackDirectories"></textarea></label>
            <p class="dim">目录条目包含 address、pin 与 token。导入后绑定当前活动配置。</p>
            <p class="form-error" id="formError" role="alert"></p>`,
          foot: `<button class="btn" data-act="fillWgDemo">填入演示数据</button><button class="btn" data-act="closeModal">取消</button><button class="btn primary" data-act="submitWgJson">验证并导入</button>`,
        });
        break;
      case 'fillWgDemo':
        $('#wgJsonFile').value = '';
        $('[data-act="submitWgJson"]').disabled = false;
        $('#wgJsonInput').value = JSON.stringify(DEMO_TUNNEL, null, 2);
        formError('');
        break;
      case 'submitWgJson': {
        try {
          const config = parseTunnelJson($('#wgJsonInput').value);
          S.tunnel.config = config;
          S.tunnel.profileId = S.activeProfileId;
          reconnectTunnel();
          closeModal();
          appendLog('info', '[演示] 已导入 WireGuard 配置并绑定活动配置');
          toast('已导入配置并绑定活动配置');
          render();
        } catch (error) {
          formError(error.message);
        }
        break;
      }
      case 'selectGroup': S.groupIdx = +arg; render(); break;
      case 'pickNode': {
        const g = S.groups[S.groupIdx];
        if (g.type !== 'Selector') { toast(`${g.type} 策略组由内核自动选择`, 'warn', 'alert'); break; }
        g.now = arg;
        toast(`${g.name} → ${arg}`);
        render();
        break;
      }
      case 'toggleFav':
        if (S.favorites.has(arg)) S.favorites.delete(arg); else S.favorites.add(arg);
        render();
        break;
      case 'testGroup': {
        const profile = activeProfile();
        const group = S.groups[S.groupIdx];
        const nodes = group.all.filter((n) => !n.isGroup && !S.testing.has(n));
        if (!nodes.length) break;
        nodes.forEach((n) => S.testing.add(n));
        appendLog('info', `[演示] 正在生成 ${group.name} 的延迟数据`);
        render();
        setTimeout(() => {
          for (const node of nodes) {
            S.testing.delete(node);
            node.delay = node.proto === 'Direct' ? 12 : Math.random() < 0.08 ? 0 : Math.round(28 + Math.random() * 190);
            for (const related of profile.groups) {
              for (const entry of related.all) {
                if (entry.name === node.name && !entry.isGroup) entry.delay = node.delay;
              }
            }
          }
          for (const candidate of profile.groups.filter((g) => g.type === 'URLTest')) {
            const best = candidate.all.filter((node) => node.delay > 0).sort((a, b) => a.delay - b.delay)[0];
            if (best) candidate.now = best.name;
          }
          appendLog('info', `[演示] ${group.name} 已更新延迟数据`);
          if (activeProfile() === profile && ['overview', 'proxies', 'routing'].includes(S.page)) render();
          toast('演示测速已更新延迟数据');
        }, 550);
        break;
      }
      case 'autoBest': {
        const group = S.groups[S.groupIdx];
        const latency = (node) => findNode(resolveNode(node.name)).delay;
        const valid = group.all.filter((node) => latency(node) > 0).sort((a, b) => latency(a) - latency(b));
        if (valid.length) {
          group.now = valid[0].name;
          toast(`按演示延迟选择：${group.now}`);
          render();
        } else {
          toast('当前策略组没有可选节点', 'warn');
        }
        break;
      }
      case 'useProfile': {
        const profile = S.profiles.find((p) => p.id === +arg);
        if (!profile || profile.id === S.activeProfileId) break;
        S.activeProfileId = profile.id;
        S.groups = profile.groups;
        S.groupIdx = S.mode === 'global' ? S.groups.findIndex((g) => g.name === 'GLOBAL') : 0;
        endConnections(S.conns);
        reconnectTunnel();
        appendLog('info', `[演示] 已切换活动配置：${profile.name}`);
        toast(`已切换配置：${profile.name}`);
        render();
        break;
      }
      case 'updateProfile':
        toast('演示反馈：订阅更新已模拟完成');
        break;
      case 'updateAllProfiles':
        toast('演示反馈：全部订阅更新已模拟完成');
        break;
      case 'viewYaml': {
        const profile = S.profiles.find((p) => p.id === +arg);
        if (!profile) break;
        const fallback = `mixed-port: ${S.mixedPort}\nmode: ${S.mode}\nipv6: ${S.ipv6}\nproxy-groups:\n` +
          profile.groups.map((g) => `  - name: ${JSON.stringify(g.name)}\n    type: ${g.type === 'URLTest' ? 'url-test' : 'select'}`).join('\n') +
          '\nrules:\n' + S.rules.filter((r) => r.profileId === profile.id).map((r) =>
            `  - ${[r.type, r.payload, r.target].filter(Boolean).join(',')}`).join('\n');
        openYamlDrawer(profile.name, profile.yaml || fallback,
          profile.yaml ? '本地文件内容' : '原型根据演示配置生成的预览');
        break;
      }
      case 'openImportProfile':
        openModal({
          title: '导入订阅配置',
          sub: '输入订阅链接或选择本地 YAML。原型保存来源，并使用演示节点预览策略组。',
          body: `
            <label class="field">配置名称<input id="newPfName" placeholder="例如：DMIT 备用" required /></label>
            <label class="field">订阅链接<input id="newPfUrl" type="url" placeholder="https://..." /></label>
            <label class="field">本地 YAML<input id="newPfFile" type="file" accept=".yaml,.yml,text/yaml,application/yaml" /></label>
            <p class="form-error" id="formError" role="alert"></p>`,
          foot: `<button class="btn" data-act="closeModal">取消</button><button class="btn primary" data-act="submitImportProfile">导入</button>`,
        });
        break;
      case 'submitImportProfile': {
        const name = $('#newPfName').value.trim();
        let url = $('#newPfUrl').value.trim();
        const file = $('#newPfFile').files[0];
        if (!name) {
          formError('请输入配置名称。');
          $('#newPfName').focus();
          break;
        }
        if (Boolean(file) === Boolean(url)) {
          formError('请选择本地 YAML 文件或填写订阅链接。');
          break;
        }
        let yaml;
        const revision = modalRevision;
        try {
          if (file) {
            if (!/\.ya?ml$/i.test(file.name)) throw new Error('请选择 .yaml 或 .yml 文件。');
            yaml = await file.text();
            if (revision !== modalRevision) break;
            if (!yaml.trim()) throw new Error('本地 YAML 文件为空。');
            url = `file://${file.name}`;
          } else if (!/^https?:\/\/[^/\s]/i.test(url) || !new URL(url).hostname) {
            throw new Error('请输入有效的 HTTP 或 HTTPS 订阅链接。');
          }
        } catch (error) {
          if (revision === modalRevision) formError(error instanceof TypeError ? '无法读取来源，请检查文件或订阅链接。' : error.message);
          break;
        }
        S.profiles.push({
          id: Date.now(), name, url, yaml, used: 0, total: 0,
          expire: '演示导入', updated: '刚刚', nodes: 1, ageEncrypted: false,
          groups: demoGroups('导入配置出口', [{ name: '演示节点 · 新加坡', proto: 'Shadowsocks', delay: 64 }]),
        });
        closeModal();
        toast(`已导入来源「${name}」，策略组使用演示节点`);
        render();
        break;
      }
      case 'rtScope': S.rtScope = arg; render(); break;
      case 'toggleRule': {
        const r = S.rules.find((x) => x.id === +arg);
        if (r) { r.enabled = !r.enabled; triggerHotApply(); }
        break;
      }
      case 'moveRule': {
        const [id, direction] = arg.split(':').map(Number);
        const rows = visibleRules();
        const visibleIndex = rows.findIndex((rule) => rule.id === id);
        const neighbor = rows[visibleIndex + direction];
        if (visibleIndex === -1 || !neighbor) break;
        const from = S.rules.indexOf(rows[visibleIndex]);
        const to = S.rules.indexOf(neighbor);
        [S.rules[from], S.rules[to]] = [S.rules[to], S.rules[from]];
        triggerHotApply();
        break;
      }
      case 'delRule':
        S.rules = S.rules.filter((x) => x.id !== +arg);
        triggerHotApply();
        break;
      case 'openAddRule':
        openRuleDraft();
        break;
      case 'submitAddRule': {
        const type = $('#newRuleType').value;
        const payload = $('#newRulePayload').value.trim();
        const target = $('#newRuleTarget').value;
        if (!payload) {
          formError('请输入匹配内容。');
          $('#newRulePayload').focus();
          break;
        }
        const scope = S.rtScope === 'global' ? 'global' : 'profile';
        S.rules.unshift({ id: Date.now(), type, payload, target, scope,
          profileId: scope === 'profile' ? S.activeProfileId : null, enabled: true });
        closeModal();
        triggerHotApply();
        break;
      }
      case 'focusRuleTest': $('#testHostInput').focus(); break;
      case 'runRuleTest': {
        const host = S.ruleTestHost.trim();
        if (!host) { toast('请输入测试域名或 IP', 'warn', 'alert'); break; }
        S.ruleTestResult = host;
        render();
        break;
      }
      case 'actTab': S.actTab = arg; render(); break;
      case 'closeAllConns':
        endConnections(S.conns);
        toast('已结束所有活跃连接');
        break;
      case 'openConn': openConnDrawer(arg); break;
      case 'closeOneConn': {
        const conn = S.conns.find((item) => item.id === +arg);
        closeDrawer();
        if (!conn) break;
        endConnections([conn]);
        toast('已断开连接并移入历史记录');
        break;
      }
      case 'connToRule':
        closeDrawer();
        S.rtScope = 'profile';
        S.rtSearch = '';
        go('routing');
        openRuleDraft(arg);
        break;
      case 'probeHttps': {
        const area = $('#probeResultArea');
        if (area) area.innerHTML = '<div class="chip good">演示结果 · 200 OK · TLSv1.3 · 142 ms</div>';
        toast('HTTPS 探测演示已显示');
        break;
      }
      case 'setTheme': setTheme(arg); render(); break;
      case 'setAccent': S.accent = arg; document.documentElement.dataset.accent = arg; render(); break;
      case 'toggleDockBlur':
        S.dockBlur = !S.dockBlur;
        $('#appShell').dataset.dockBlur = S.dockBlur;
        render();
        break;
      case 'toggleCompact':
        S.compact = !S.compact;
        document.documentElement.dataset.compact = S.compact ? 'true' : 'false';
        render();
        break;
      case 'flushDns': toast('演示反馈：已模拟清空 DNS 缓存'); break;
      case 'runGc': S.memMb = 36.4; toast('演示反馈：已模拟释放内核内存'); render(); break;
      case 'openLogsDrawer': openLogsDrawer(); break;
      case 'updateGeo': toast('演示反馈：已模拟更新 GeoIP / GeoSite'); break;
      case 'toggleLogPause': {
        S.logPaused = !S.logPaused;
        S.logSnapshot = S.logPaused ? [...S.logs] : null;
        const control = $('[data-act="toggleLogPause"]');
        control.setAttribute('aria-pressed', String(S.logPaused));
        control.innerHTML = `${icon(S.logPaused ? 'play' : 'pause')}<span>${S.logPaused ? '继续刷新' : '暂停刷新'}</span>`;
        if (!S.logPaused) renderLogs();
        break;
      }
      case 'openSnapshotsModal': openSnapshotsModal(); break;
      case 'createSnapshot': {
        const note = ($('#snapNoteInput')?.value || '').trim() || '手动创建的演示快照';
        S.webdav.snapshots.unshift({ id: Date.now(), name: `backup_${Date.now().toString().slice(-6)}.zip`, date: '刚刚', note, size: '1.84 MB' });
        openSnapshotsModal();
        toast('已创建演示快照');
        break;
      }
      case 'editSnapNote': {
        const s = S.webdav.snapshots.find((x) => x.id === +arg);
        if (!s) break;
        openModal({
          title: '修改快照备注',
          sub: esc(s.name),
          body: `<label class="field">快照备注<input id="editSnapNoteInput" value="${esc(s.note)}" placeholder="输入快照备注" /></label>`,
          foot: `<button class="btn" data-act="openSnapshotsModal">返回</button><button class="btn primary" data-act="saveSnapNote" data-arg="${s.id}">保存备注</button>`,
        });
        break;
      }
      case 'saveSnapNote': {
        const s = S.webdav.snapshots.find((x) => x.id === +arg);
        const val = ($('#editSnapNoteInput')?.value || '').trim();
        if (s && val) {
          s.note = val;
          toast('演示快照备注已更新');
        }
        openSnapshotsModal();
        break;
      }
      case 'delSnap':
        S.webdav.snapshots = S.webdav.snapshots.filter((x) => x.id !== +arg);
        openSnapshotsModal();
        toast('已删除演示快照');
        break;
      case 'confirmRestoreSnap': {
        const s = S.webdav.snapshots.find((x) => x.id === +arg);
        openModal({
          title: '确认恢复备份快照',
          sub: esc(s?.name || ''),
          body: `<p style="font-size:13px;line-height:1.6">确定恢复快照「<b>${esc(s?.note || '')}</b>」吗？<br><span class="muted">${BACKUP_POLICY}。此操作模拟恢复流程。</span></p>`,
          foot: `<button class="btn" data-act="openSnapshotsModal">返回</button><button class="btn primary" data-act="doRestoreSnap">确认恢复</button>`,
        });
        break;
      }
      case 'doRestoreSnap': closeModal(); toast('演示反馈：已模拟恢复快照并保留本机隧道配置'); break;
      case 'checkUpdate': toast('演示版本 v0.9.5'); break;
      case 'copyYaml': copyYaml(); break;
      case 'yamlPrev': moveYamlMatch(-1); break;
      case 'yamlNext': moveYamlMatch(1); break;
      case 'closeDrawer': closeDrawer(); break;
      case 'closeModal': closeModal(); break;
    }
  }

  function setTheme(t) {
    S.theme = t;
    document.documentElement.dataset.theme = t;
  }

  /* ---------- Event Delegation ---------- */
  document.addEventListener('click', (e) => {
    const el = e.target.closest('[data-act]');
    if (el && !['SELECT', 'INPUT'].includes(el.tagName)) {
      e.preventDefault();
      e.stopPropagation();
      act(el.dataset.act, el.dataset.arg);
      return;
    }
    const row = e.target.closest('[data-connection]');
    if (row) {
      const detail = $('.row-link', row);
      detail.focus({ preventScroll: true });
      act(detail.dataset.act, detail.dataset.arg);
    }
  });

  document.addEventListener('change', async (e) => {
    const el = e.target;
    switch (el.dataset.act) {
      case 'actChain':
        S.actChain = el.value;
        render();
        break;
      case 'setWgNic':
        rebindNic(el.value);
        break;
      case 'setWgProfile':
        S.tunnel.profileId = el.value ? Number(el.value) : null;
        reconnectTunnel();
        appendLog('info', '[演示] 已更新隧道绑定配置');
        render();
        break;
      case 'readWgFile': {
        const file = el.files[0];
        if (!file) break;
        const input = $('#wgJsonInput');
        const submit = $('[data-act="submitWgJson"]');
        submit.disabled = true;
        try {
          const raw = await file.text();
          if (input.isConnected && el.files[0] === file) {
            input.value = raw;
            formError('');
          }
        } catch {
          if (input.isConnected && el.files[0] === file) {
            input.value = '';
            formError('无法读取 JSON 文件，请重新选择。');
          }
        } finally {
          if (input.isConnected && el.files[0] === file) submit.disabled = false;
        }
        break;
      }
      case 'setDnsMode':
        S.dnsMode = el.value;
        toast(`DNS 模式已切换为 ${el.value}`);
        render();
        break;
      case 'setPort': {
        const value = el.valueAsNumber;
        if (!Number.isInteger(value) || value < 1 || value > 65535) {
          $('#portHint').textContent = `请输入 1–65535 的整数。当前端口仍为 ${S.mixedPort}。`;
          el.setAttribute('aria-invalid', 'true');
          toast('端口必须为 1–65535 的整数', 'warn', 'alert');
          break;
        }
        S.mixedPort = value;
        toast(`混合端口已更新为 :${value}`);
        const networkProxy = $('#networkProxyAddress');
        if (networkProxy) networkProxy.textContent = `与首页联动控制 127.0.0.1:${value}`;
        $('#portHint').textContent = 'HTTP 与 SOCKS5 共用监听端口，范围 1–65535';
        el.removeAttribute('aria-invalid');
        break;
      }
      case 'logFilter':
        S.logFilter = el.value;
        renderLogs();
        break;
      case 'logFollow':
        S.logFollow = el.checked;
        if (S.logFollow) renderLogs();
        break;
    }
  });

  document.addEventListener('input', (e) => {
    if (e.target.id === 'yamlSearch') {
      if (!e.isComposing) searchYaml(e.target.value);
      return;
    }
    const map = { ruleSearch: 'rtSearch',
      actSearch: 'actSearch', testHostInput: 'ruleTestHost' };
    const key = map[e.target.id];
    if (!key) return;
    S[key] = e.target.value;
    if (key !== 'ruleTestHost' && !e.isComposing) render();
  });

  document.addEventListener('keydown', (e) => {
    if (handleSelectKey(e)) return;
    if (e.target.id === 'yamlSearch' && e.key === 'Enter' && !e.isComposing) {
      e.preventDefault();
      act(e.shiftKey ? 'yamlPrev' : 'yamlNext');
      return;
    }
    const modal = $('#modalWrap').inert ? null : $('#modalDialog');
    const drawer = $('#drawer').inert ? null : $('#drawer');
    const overlay = modal || drawer;
    if (overlay && e.key === 'Escape') {
      e.preventDefault();
      if (modal) closeModal();
      else closeDrawer();
      return;
    }
    if (overlay && e.key === 'Tab') {
      const elements = [...overlay.querySelectorAll(focusable)].filter((el) => el.getClientRects().length);
      const first = elements[0];
      const last = elements.at(-1);
      if (first && e.shiftKey && (document.activeElement === first || !overlay.contains(document.activeElement))) {
        e.preventDefault();
        last.focus();
      } else if (last && !e.shiftKey && (document.activeElement === last || !overlay.contains(document.activeElement))) {
        e.preventDefault();
        first.focus();
      }
      return;
    }
    if (e.target.matches('[role="radio"][data-act="mode"]')) {
      const direction = { ArrowLeft: -1, ArrowUp: -1, ArrowRight: 1, ArrowDown: 1 }[e.key];
      const modes = Object.keys(MODES);
      if (direction || e.key === 'Home' || e.key === 'End') {
        e.preventDefault();
        const at = modes.indexOf(e.target.dataset.arg);
        const index = e.key === 'Home' ? 0 : e.key === 'End' ? modes.length - 1
          : (at + direction + modes.length) % modes.length;
        act('mode', modes[index]);
        $(`[data-act="mode"][data-arg="${modes[index]}"]`).focus();
      }
    } else if (e.target.id === 'testHostInput' && e.key === 'Enter') {
      e.preventDefault();
      act('runRuleTest');
    }
  });

  $('#scrim').addEventListener('click', closeDrawer);
  $('#modalCloseBtn').addEventListener('click', closeModal);
  $('#modalWrap').addEventListener('click', (e) => { if (e.target.id === 'modalWrap') closeModal(); });

  function updateTraffic() {
    for (const [key, amount, total] of [
      ['up', S.up, S.totalUp], ['down', S.down, S.totalDown],
    ]) {
      const [value, unit] = fmtSpeed(amount);
      const rate = $(`#rate-${key}`);
      const totalValue = $(`#total-${key}`);
      if (rate) {
        rate.firstChild.nodeValue = value;
        rate.lastElementChild.textContent = unit;
        totalValue.textContent = fmtBytes(total);
      }
    }
    const uptime = $('#ovUptime');
    if (uptime) uptime.textContent = fmtUptime();
  }

  function simulateActivity() {
    if (!S.running || S.actPaused) return;
    S.activityTicks += 1;
    const wg = tunnelStatus();
    for (const c of S.conns) {
      const stalled = c.kind === 'reject' || (!wg.peer && (c.kind === 'wg' || (wg.routeActive && c.kind === 'proxy')));
      c.seconds += 1;
      c.age = c.seconds >= 60 ? `${Math.floor(c.seconds / 60)}m` : `${c.seconds}s`;
      c.downRate = stalled ? 0 : Math.round(c.baseDown * (0.75 + Math.random() * 0.5));
      c.upRate = stalled ? 0 : Math.round(c.baseUp * (0.75 + Math.random() * 0.5));
      c.down += c.downRate;
      c.up += c.upRate;
    }

    if (S.activityTicks % 5 === 0 && S.conns.length < 18) {
      const sample = activitySamples[(S.activityTicks / 5 - 1) % activitySamples.length];
      const host = sample.host.replace(/:\d+$/, '');
      const match = ruleTest(host);
      const exit = currentExit();
      const chain = S.mode === 'rule' ? match.target : exit.group?.name || 'DIRECT';
      const node = resolveNode(chain);
      const kind = node === 'DIRECT' ? 'direct' : targetCls(chain);
      const requiresTunnel = kind === 'wg' || (kind === 'proxy' && wg.routeActive);
      const eligible = !requiresTunnel || Boolean(wg.peer);
      if (eligible) {
        S.conns.unshift({ ...sample, id: Date.now(), kind, rule: match.rule, chain, node: kind === 'wg' ? '家庭路由 WG' : node,
          age: '0s', seconds: 0, down: 0, up: 0, downRate: 0, upRate: 0,
          baseDown: sample.baseDown || 42000, baseUp: sample.baseUp || 2400 });
        appendLog('info', `[演示] ${sample.host} → ${chain}`);
        if (S.page === 'activity' && S.actTab === 'live') render();
      }
    }
    if (S.page !== 'activity' || S.actTab !== 'live') return;
    for (const c of S.conns) {
      const row = $(`[data-connection="${c.id}"]`);
      if (!row) continue;
      $('[data-rate="down"]', row).textContent = fmtSpeed(c.downRate).join(' ');
      $('[data-rate="up"]', row).textContent = fmtSpeed(c.upRate).join(' ');
      const age = $('.col-age', row);
      age.textContent = age.title = c.age;
    }
  }

  /* ---------- Live Simulation Tick ---------- */
  for (const conn of S.conns) {
    conn.seconds = parseInt(conn.age, 10) * (conn.age.endsWith('m') ? 60 : 1);
    conn.baseDown = conn.downRate = Math.round(conn.down / conn.seconds);
    conn.baseUp = conn.upRate = Math.round(conn.up / conn.seconds);
  }
  const activitySamples = S.conns.map((c) => ({ ...c }));

  setInterval(() => {
    const canTransfer = Boolean(currentExit().ip);
    const up = canTransfer ? (14 + Math.random() * 68) * 1024 : 0;
    const down = canTransfer ? (320 + Math.random() * 2100) * 1024 : 0;
    S.up = canTransfer ? S.up * 0.28 + up * 0.72 : 0;
    S.down = canTransfer ? S.down * 0.28 + down * 0.72 : 0;
    S.totalUp += S.up;
    S.totalDown += S.down;
    updateTraffic();
    simulateActivity();
  }, 1000);

  /* ---------- Boot ---------- */
  const pageTitle = $('#pageTitle');
  pageTitle.classList.add('sr-only');
  $('.topbar').replaceWith(pageTitle);
  setTheme('light');
  document.documentElement.dataset.accent = S.accent;
  go('overview', false);
  updateTraffic();
})();

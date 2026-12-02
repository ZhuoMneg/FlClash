/* sky-source
[
  ["activeProfile().name", "(activeProfile()?.name || '未选择配置')"],
  ["<div class=\"core-exit\"><strong>${esc(exit.name)}</strong><span>${esc(exit.detail)}</span></div>", "<div class=\"core-exit\"><strong>${esc(exit.name)}</strong></div>"],
  ["const measuring = g.all", "if (!g) return {html: '<div class=\"card empty-state\">暂无策略组</div>'};\n      const measuring = g.all"],
  ["findNode(resolveNode(n.name)) : n", "(findNode(resolveNode(n.name)) || n) : n"],
  ["const measuring = g.all.some((node) => S.testing.has(node));", "const measuring = g.all.some(node => node.testing);"],
  ["const testing = S.testing.has(measured);", "const testing = Boolean(measured.testing);"],
  ["x.id === +id", "String(x.id) === id"],
  ["const nicOptions = ['以太网 2', '以太网 (Intel I225-V)', 'WLAN'];", "const nicOptions = ['', ...tunnel.interfaces.filter(Boolean)];"],
  ["<option value=\"${n}\" ${tunnel.nic === n ? 'selected' : ''}>${n}</option>", "<option value=\"${esc(n)}\" ${tunnel.nic === n ? 'selected' : ''}>${esc(n || '自动')}</option>"],
  ["${c.app[0].toUpperCase()}", "${esc(c.app.charAt(0).toUpperCase())}"],
  ["${c.id}", "${esc(c.id)}"],
  ["${p.id}", "${esc(p.id)}"],
  ["${r.id}", "${esc(r.id)}"],
  ["${p.nodes}", "${esc(p.nodes ?? '—')}"],
  ["${p.updated}", "${esc(p.updated)}"],
  ["${p.expire}", "${esc(p.expire)}"],
  ["${esc(p.url)}</span>", "${esc(p.url || (p.type === 'file' ? '本地文件' : '—'))}</span>"],
  ["p.url.startsWith('file')", "p.type === 'file'"],
  ["${p.used} / ${p.total} GB", "${fmtBytes(p.used)} / ${fmtBytes(p.total)}"],
  ["本地配置文件</span><b>", "${p.type === 'file' ? '本地配置文件' : '未提供流量信息'}</span><b>"],
  ["fmtSpeed(c.downRate || 0).join(' ')", "(c.downRate == null ? '—' : fmtSpeed(c.downRate).join(' '))"],
  ["fmtSpeed(c.upRate || 0).join(' ')", "(c.upRate == null ? '—' : fmtSpeed(c.upRate).join(' '))"],
  ["${d.time}", "${esc(d.time)}"],
  ["${d.qtype}", "${esc(d.qtype)}"],
  ["${d.ms}", "${esc(d.ms)}"],
  ["${l.time}", "${esc(l.time)}"],
  ["${l.lv}", "${esc(l.lv)}"],
  ["${l.lv.toUpperCase()}", "${esc(l.lv.toUpperCase())}"],
  ["APP_COLORS[c.app] ||", "Object.hasOwn(APP_COLORS, c.app) && APP_COLORS[c.app] ||"],
  ["${g.type === 'Selector' ? 'Selector · 手动选择' : 'URLTest · 自动优选'}", "${esc(g.type)} · ${g.type === 'Selector' ? '手动选择' : '自动选择'}"],
  ["(d ? `${d} ms` : '超时')", "(d > 0 ? `${Number(d)} ms` : d == null ? '未测速' : '超时')"],
  ["(!d ? 'none' : d <= 120", "(!(d > 0) ? 'none' : d <= 120"],
  ["内核日志（演示）", "内核日志"],
  ["模拟日志记录", "内核日志记录"],
  ["演示规则已生效", "已载入规则"],
  ["正在模拟应用", "正在应用"],
  ["演示查询记录", "查询记录"],
  ["演示 HTTPS 探测", "HTTPS 探测"],
  ["演示匹配", "测试匹配"],
  ["演示刷新 Fake-IP", "刷新 Fake-IP"],
  ["模拟内核内存占用 ${S.memMb} MB", "内核内存占用 ${S.memMb == null ? '—' : Number(S.memMb.toFixed(1)) + ' MB'}"],
  ["演示更新 GeoIP", "更新 GeoIP"],
  ["'v0.9.5 · mihomo 1.19.33 · GPL-3.0'", "`v${esc(S.version)} · GPL-3.0`"],
  ["${wg.current ? '' : 'disabled'}", "${canDiscover ? '' : 'disabled'}"],
  ["S.tunnel.config && S.tunnel.profileId === S.activeProfileId", "S.tunnel.config && S.tunnel.profileId != null && S.tunnel.profileId === S.activeProfileId"],
  ["['收到回包', wg.lastReply]", "['收到回包', wg.receiving]"],
  ["已发现对端 ${esc(wg.peer)}", "隧道对端 ${esc(wg.peer)}"],
  ["wg.peer ? '已就绪' : wg.current ? '等待回包' : canDiscover ? '等待目录' : '待启用'", "wg.interfaceFailed ? '网卡绑定失败' : canDiscover ? tunnel.status?.physical || '等待网卡' : '待启用'"],
  ["wg.current ? '已生效' : canDiscover ? '无活动目录' : '待启用'", "wg.directoryFailed ? '目录查询失败' : wg.current ? '已命中' : canDiscover ? '等待目录' : '待启用'"],
  ["最近回包 ${replyTime(wg.lastReply)}</span>", "最近回包 ${replyTime(wg.lastReply)}${wg.directoryFailed && wg.receiving ? ' · 目录查询失败' : ''}</span>"],
  ["保存至${scopeLabel}，随后演示热应用。", "保存至${scopeLabel}。"],
  ["配置保留在本次原型会话中。也可以填入演示数据。", "选择文件或粘贴私有 JSON 配置。"],
  ["localIp、privateKey、primaryDirectory 与 fallbackDirectories", "WireGuard 私有 JSON"],
  ["目录条目包含 address、pin 与 token。导入后绑定当前活动配置。", "配置包含私钥和目录凭据。"],
  ["<button class=\"btn\" data-act=\"fillWgDemo\">填入演示数据</button>", ""],
  ["输入订阅链接或选择本地 YAML。原型保存来源，并使用演示节点预览策略组。", "输入订阅链接或选择本地 YAML。"],
  ["<input id=\"newPfFile\" type=\"file\" accept=\".yaml,.yml,text/yaml,application/yaml\" />", "<button class=\"btn\" data-act=\"profileImportFile\">选择本地文件</button>"],
  ["const g = S.groups[S.groupIdx] || S.groups[0];", "const g = S.groups[S.groupIdx];"],
  ["S.groups.map((x, i) => `", "S.groups.map((x, i) => !proxyGroupVisible(x) ? '' : `"],
  ["${x.all.length}", "${visibleProxyNodes(x).length}"],
  ["${esc(x.now)}", "${esc(visibleChoice(x.now))}"],
  ["${g.all.map((n) => {", "${visibleProxyNodes(g).map((n) => {"],
  ["<td>${r.payload ? esc(r.payload) : '<span class=\"dim\">*</span>'}</td>", "<td><button class=\"rule-value\" data-act=\"ruleDetails\" data-arg=\"${esc(r.id)}\" title=\"${esc(r.payload || '*')}\">${esc(r.payload || '*')}</button></td>"],
  ["<button class=\"icon-btn sm\" data-act=\"moveRule\" data-arg=\"${esc(r.id)}:-1\"", "<button class=\"btn sm rule-more\" data-act=\"ruleDetails\" data-arg=\"${esc(r.id)}\">更多</button>\n                          <button class=\"icon-btn sm\" data-act=\"moveRule\" data-arg=\"${esc(r.id)}:-1\""],
  ["sec('backup', '备份与恢复', [", "sec('backup', '备份与日志', ["],
  ["row('WebDAV 服务地址', esc(S.webdav.url), `<span class=\"chip\">演示地址</span>`),", "row('本地备份与恢复', '导出或恢复本地备份文件', `<button class=\"btn sm\" data-act=\"openSnapshotsModal\">${icon('file')}打开</button>`),"],
  ["row('版本化备份快照', `${S.webdav.snapshots.length} 个演示快照。${BACKUP_POLICY}。`, `<button class=\"btn sm primary\" data-act=\"openSnapshotsModal\">${icon('cloud')}管理备份快照</button>`),\n              row('实时日志', '查看内核运行日志', `<button class=\"btn sm\" data-act=\"openLogsDrawer\">${icon('log')}查看日志</button>`),", "row('实时日志', '查看内核运行日志', `<button class=\"btn sm\" data-act=\"openLogsDrawer\">${icon('log')}查看日志</button>`),"]
]
*/
  // Only presentation actions reach the prototype's handlers.
  const present = act;
  const local = new Set([
    'go', 'rtScope', 'ruleDetails', 'actTab', 'closeModal', 'closeDrawer',
    'openConn', 'openLogsDrawer', 'toggleLogPause', 'logFilter', 'logFollow',
    'actChain', 'readWgFile', 'setTheme', 'setAccent', 'toggleDockBlur', 'toggleCompact',
  ]);
  const routes = {
    power: 'power', mode: 'mode', selectGroup: 'selectGroup', pickNode: 'selectNode', autoBest: 'selectNode',
    testGroup: 'testGroup', toggleFav: 'favoriteNode', refreshExit: 'refreshExit',
    useProfile: 'profileSelect', updateProfile: 'profileUpdate', updateAllProfiles: 'profileUpdateAll',
    viewYaml: 'profilePreview', profileImportFile: 'profileImportFile', submitImportProfile: 'profileImportUrl',
    openAddRule: 'ruleAdd', connToRule: 'ruleAdd', submitAddRule: 'ruleAdd',
    toggleRule: 'ruleToggle', moveRule: 'ruleMove', delRule: 'ruleDelete',
    closeAllConns: 'closeAll', closeOneConn: 'closeConn', openWgJsonImport: 'tunnelImport',
    submitWgJson: 'tunnelImport', toggleTunnel: 'tunnelToggle', toggleWgRoutes: 'tunnelDependency',
    setWgProfile: 'tunnelBind', setWgNic: 'tunnelNic', wgSelfCheck: 'tunnelStatus',
    refreshWgPeers: 'tunnelRefresh', setPort: 'settings', setDnsMode: 'settings',
    flushDns: 'flushDns', runGc: 'runGc', updateGeo: 'updateGeo', openSnapshotsModal: 'openBackup',
    checkUpdate: 'checkUpdate',
  };
  const modalOpeners = new Set(['openAddRule', 'connToRule', 'openWgJsonImport', 'openImportProfile']);
  const modalActions = new Set(['ruleAdd', 'profileImportUrl', 'profileImportFile', 'tunnelImport']);
  const waiting = new Map();
  let supported = new Set();
  let hydrated = false;
  let rulesKey;
  let ruleIndex = new Map();

  const appearanceKey = 'flclash.sky.appearance';
  const appearanceActions = new Set(['setTheme', 'setAccent', 'toggleDockBlur', 'toggleCompact']);

  function restoreAppearance() {
    try {
      const saved = JSON.parse(localStorage.getItem(appearanceKey));
      if (saved) {
        if (['light', 'dark', 'black'].includes(saved.theme)) S.theme = saved.theme;
        if (ACCENTS.some(accent => accent.id === saved.accent)) S.accent = saved.accent;
        if (typeof saved.dockBlur === 'boolean') S.dockBlur = saved.dockBlur;
        if (typeof saved.compact === 'boolean') S.compact = saved.compact;
      }
    } catch { /* Keep the default appearance if storage is inaccessible or invalid. */ }
    setTheme(S.theme);
    document.documentElement.dataset.accent = S.accent;
    document.documentElement.dataset.compact = S.compact;
    $('#appShell').dataset.dockBlur = S.dockBlur;
  }

  function saveAppearance() {
    const {theme, accent, dockBlur, compact} = S;
    try {
      localStorage.setItem(appearanceKey, JSON.stringify({theme, accent, dockBlur, compact}));
    } catch { /* The selection still applies to the current window. */ }
  }

  function post(action, arg = {}) {
    window.chrome.webview.postMessage(JSON.stringify({token: skyHostToken, action, arg}));
  }

  const pageStyles = document.createElement('style');
  pageStyles.textContent = `
    .core-ip { overflow-wrap: anywhere; text-align: start }
    .rt-layout .table-card { min-width: 0; container: rule-table / inline-size }
    .rt-layout table { table-layout: fixed }
    .rt-layout :is(td, th) { padding: 5px 7px; overflow: hidden; text-overflow: ellipsis }
    .rt-layout table td { height: 42px }
    .rt-layout th:nth-child(1) { width: 56px }
    .rt-layout th:nth-child(2) { width: 48px }
    .rt-layout th:nth-child(3) { width: 142px }
    .rt-layout th:nth-child(5) { width: 100px }
    .rt-layout th:nth-child(6) { width: 88px }
    .rt-layout th:nth-child(7) { width: 108px }
    .rt-layout td .toolbar { flex-wrap: nowrap; gap: 2px }
    .rule-more { display: none }
    .rule-value { display: block; width: 100%; padding-block: 4px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; text-align: start }
    .rule-detail { user-select: text; overflow-wrap: anywhere }
    @container rule-table (max-width: 790px) {
      .rt-layout :is(td, th):nth-child(6) { display: none }
    }
    @container rule-table (max-width: 640px) {
      .rt-layout td .toolbar > .icon-btn { display: none }
      .rt-layout th:nth-child(7) { width: 62px }
      .rule-more { display: inline-flex }
    }
    @container rule-table (max-width: 540px) {
      .rt-layout :is(td, th):nth-child(2), .rt-layout :is(td, th):nth-child(5) { display: none }
      .rt-layout th:nth-child(3) { width: 106px }
    }
  `;
  document.head.append(pageStyles);

  function proxyGroupVisible(group) {
    return group.visibleInProxies !== false && group.name !== '前置协议';
  }

  function visibleProxyNodes(group) {
    return group.all.filter(node => !(node.isGroup && node.name === '前置协议'));
  }

  function visibleChoice(name) {
    const resolved = name === '前置协议' ? resolveNode(name) : name;
    return resolved && resolved !== '前置协议' ? resolved : '—';
  }

  exitIpControl = function (exit) {
    if (!S.running || S.safeMode) return '<span class="dim">—</span>';
    if (!exit.ip) {
      return S.exitPhase === 'failed'
        ? '<span class="dim">查询失败</span><button class="link" data-act="refreshExit">重试</button>'
        : '<span class="dim">查询中…</span>';
    }
    const label = S.hideIp ? '显示出口 IP' : '隐藏出口 IP';
    return `<button class="core-ip" data-act="toggle" data-arg="hideIp" aria-pressed="${S.hideIp}" title="${label}">${S.hideIp ? '•••••' : esc(exit.ip)}</button>`;
  };

  function showRuleDetails(id) {
    const rule = visibleRules().find(item => String(item.id) === id);
    if (!rule) return;
    const scope = {profile: '配置规则', global: '全局规则', sets: '规则集'}[rule.scope];
    const row = [...document.querySelectorAll('.rule-more')].find(button => button.dataset.arg === id)?.closest('tr');
    const actions = [...(row?.querySelectorAll('.toolbar > .icon-btn') || [])]
      .filter(button => !button.disabled)
      .map(button => `<button class="btn sm" data-act="${esc(button.dataset.act)}" data-arg="${esc(button.dataset.arg)}">${esc(button.title)}</button>`);
    openModal({
      title: rule.type,
      sub: [scope, rule.target].filter(Boolean).join(' · '),
      body: `<p class="rule-detail" id="skyRuleDetail">${esc(rule.payload || '*')}</p>`,
      foot: actions.join(''),
    });
  }

  currentExit = function () {
    const mode = MODES[S.mode][0];
    const group = S.mode === 'global' ? S.groups.find(g => g.name === 'GLOBAL') : S.groups[0];
    if (!S.running) return {mode, group, name: '核心已停止', detail: '启动后显示当前出口'};
    if (S.mode === 'direct') return {mode, name: '直连', detail: '直接连接目的地址', ip: S.exitIp};
    const name = group && resolveNode(group.now);
    const node = name && findNode(name);
    const detail = group && proxyGroupVisible(group) ? group.name : node?.proto;
    return {mode, group, name: name && name !== '前置协议' ? name : '暂无出站',
      detail: [detail, node?.delay > 0 && latTxt(node.delay)].filter(Boolean).join(' · '), ip: S.exitIp};
  };

  const prototypeTunnelStatus = tunnelStatus;
  tunnelStatus = function () {
    const wg = prototypeTunnelStatus();
    if (!wg.ready || !S.running || !S.tunnel.enabled) return wg;
    const status = S.tunnel.status || {};
    const interfaceFailed = status.errorCode === 'interfaceBindFailed';
    const directoryFailed = status.errorCode === 'directoryLookupFailed';
    const peer = status.running && typeof status.home === 'string' && status.home.trim() && status.home !== 'invalid AddrPort'
      ? status.home : null;
    const current = status.running && !interfaceFailed && !directoryFailed && Number.isInteger(status.directoryIndex)
      ? directoryEntries()[status.directoryIndex] : null;
    const age = Date.now() - status.lastReply;
    const receiving = Boolean(peer && status.physical && !interfaceFailed && status.received > 0 && age >= 0 && age < 60000);
    let label = '等待回包', tone = 'warn', state = 'waiting';
    if (interfaceFailed) { label = '网卡绑定失败'; tone = 'bad'; state = 'error'; }
    else if (receiving) { label = '已连通'; tone = 'good'; state = 'ok'; }
    else if (directoryFailed) { label = '目录查询失败'; }
    return {...wg, current, peer, lastReply: status.lastReply, receiving, directoryFailed, interfaceFailed, state, label, tone};
  };

  function route(name, arg) {
    if (name === 'toggleLogPause' && !S.openLogs) return 'settings';
    if (name === 'toggle') {
      if (arg === 'actPaused') return 'local';
      return ['sysProxy', 'tun'].includes(arg) ? 'takeover' : 'settings';
    }
    if (name === 'openImportProfile') return supported.has('profileImportUrl') ? 'profileImportUrl' : 'profileImportFile';
    return local.has(name) ? 'local' : routes[name];
  }

  function available(name, arg) {
    const action = route(name, arg);
    if (action === 'local') return true;
    if (!supported.has(action) || waiting.has(action)) return false;
    if (action === 'refreshExit') return !S.safeMode && S.running;
    if (action === 'tunnelImport') return S.activeProfileId != null;
    if (name === 'toggleRule') return ruleIndex.get(S.rtScope)?.get(arg)?.canToggle;
    if (name === 'moveRule' || name === 'delRule') {
      const id = name === 'delRule' ? arg : arg.slice(0, arg.lastIndexOf(':'));
      const rule = ruleIndex.get(S.rtScope)?.get(id);
      return Boolean(rule && !rule.locked);
    }
    if (name === 'connToRule') return S.activeProfileId != null;
    if (name === 'openAddRule' || name === 'submitAddRule') return S.rtScope === 'global' || S.activeProfileId != null;
    if (name === 'toggle' && arg === 'ipv6') return !S.ipv6ForcedByTunnel;
    if (name === 'toggleTunnel' || name === 'toggleWgRoutes') return tunnelReady();
    if (name === 'autoBest') return S.groups[S.groupIdx]?.all.some(n => n.delay > 0);
    if (name === 'updateProfile') {
      const p = S.profiles.find(p => String(p.id) === arg);
      return p?.type === 'url' && !p.updating;
    }
    return true;
  }

  function updateControls() {
    const logToggle = $('[data-act="toggleLogPause"]');
    if (logToggle) {
      const glyph = !S.openLogs || S.logPaused ? 'play' : 'pause';
      const label = !S.openLogs ? '开始记录' : S.logPaused ? '继续刷新' : '暂停刷新';
      setAttr($('use', logToggle), 'href', `#i-${glyph}`);
      const text = $('span', logToggle);
      if (text.textContent !== label) text.firstChild.nodeValue = label;
    }
    for (const el of document.querySelectorAll('[data-act]')) {
      if (!('disabled' in el)) continue;
      if (!available(el.dataset.act, el.dataset.arg)) {
        if (!el.dataset.hostDisabled) el.dataset.hostDisabled = el.disabled ? 'template' : 'true';
        if (!el.disabled) el.disabled = true;
      } else if (el.dataset.hostDisabled) {
        const select = selectControls.get(el);
        if (select && el.selectedIndex !== select.renderedIndex) el.selectedIndex = select.renderedIndex;
        if (el.dataset.hostDisabled !== 'template') el.disabled = false;
        delete el.dataset.hostDisabled;
      }
    }
    syncCustomSelects();
  }

  const renderPage = render;
  let showedRecentReply = false;
  render = function () {
    renderPage();
    showedRecentReply = (S.page === 'overview' || S.page === 'tunnel') && tunnelStatus().receiving;
    updateControls();
  };

  setInterval(() => {
    if (!hydrated || !S.running || document.hidden) return;
    if (showedRecentReply && !tunnelStatus().receiving) render();
    if (S.page === 'overview') {
      const uptime = $('#ovUptime');
      const value = fmtUptime();
      if (uptime && uptime.textContent !== value) uptime.textContent = value;
    }
  }, 1000);

  act = function (name, arg) {
    if (!available(name, arg)) return;
    if (name === 'ruleDetails') return showRuleDetails(arg);
    const action = route(name, arg);
    if (action === 'local' || modalOpeners.has(name)) {
      const page = S.page;
      present(name, arg);
      if (appearanceActions.has(name)) saveAppearance();
      if (name === 'go' || S.page !== page) post('refresh', {page: S.page});
      updateControls();
      return;
    }
    const group = S.groups[S.groupIdx];
    let params = {};
    switch (action) {
      case 'power': params = {enabled: !S.running}; break;
      case 'mode': params = {mode: arg}; break;
      case 'takeover': params = {key: arg, enabled: !S[arg]}; break;
      case 'settings': {
        const key = {setPort: 'mixedPort', setDnsMode: 'dnsMode', toggleLogPause: 'openLogs'}[name] || arg;
        params = {key, value: name === 'toggle' ? !S[key] : name === 'toggleLogPause' ? true : arg};
        break;
      }
      case 'selectNode': {
        const best = name === 'autoBest' && group.all.filter(n => n.delay > 0).sort((a,b) => a.delay - b.delay)[0];
        params = {group: group.name, node: best ? best.name : arg};
        break;
      }
      case 'testGroup': params = {group: group.name}; break;
      case 'favoriteNode': params = {group: group.name, node: arg}; break;
      case 'selectGroup': params = {group: S.groups[Number(arg)].name}; break;
      case 'profileSelect': case 'profileUpdate': case 'profilePreview': case 'closeConn': params = {id: arg}; break;
      case 'profileImportUrl': {
        const input = $('#newPfUrl');
        if (!input.value.trim() || !input.reportValidity()) return formError('请输入有效的订阅链接。');
        params = {name: $('#newPfName').value.trim(), url: input.value.trim()};
        break;
      }
      case 'ruleAdd': {
        const payload = $('#newRulePayload').value.trim();
        if (!payload) return formError('请输入匹配内容。');
        const target = $('#newRuleTarget');
        const {scope, profileId} = target.dataset;
        if (!target.value) return formError('请选择目标策略。');
        if (scope === 'profile' && profileId !== String(S.activeProfileId)) {
          return formError('活动配置已切换，请重新打开窗口。');
        }
        params = {scope, profileId: profileId || null, type: $('#newRuleType').value, payload, target: target.value};
        break;
      }
      case 'ruleToggle': case 'ruleDelete':
        params = {scope: S.rtScope, profileId: S.activeProfileId, id: arg};
        break;
      case 'ruleMove': {
        const split = arg.lastIndexOf(':');
        params = {scope: S.rtScope, profileId: S.activeProfileId, id: arg.slice(0,split), direction: Number(arg.slice(split+1))};
        break;
      }
      case 'tunnelImport': params = {json: $('#wgJsonInput').value}; break;
      case 'tunnelToggle': params = {enabled: !S.tunnel.enabled}; break;
      case 'tunnelDependency': params = {enabled: !S.tunnel.routes}; break;
      case 'tunnelBind': params = {id: arg || null}; break;
      case 'tunnelNic': params = {name: arg}; break;
    }
    waiting.set(action, modalRevision);
    updateControls();
    post(action, params);
  };

  document.addEventListener('change', event => {
    const el = event.target;
    if (!['setPort','setDnsMode','setWgProfile','setWgNic'].includes(el.dataset.act)) return;
    event.stopImmediatePropagation();
    if (el.reportValidity()) act(el.dataset.act, el.type === 'number' ? el.valueAsNumber : el.value);
  }, true);

  window.skyDone = (action, value) => {
    const revision = waiting.get(action);
    waiting.delete(action);
    if (value !== false && modalActions.has(action) && revision === modalRevision) closeModal();
    if ((action === 'ruleMove' || action === 'ruleDelete') && revision === modalRevision && $('#skyRuleDetail')) closeModal();
    if (action === 'closeConn') closeDrawer();
    updateControls();
  };
  window.skyError = (message, action) => {
    const revision = waiting.get(action);
    waiting.delete(action);
    if (revision === modalRevision && $('#formError')) formError(message);
    else toast(message, 'warn', 'alert');
    updateControls();
  };
  window.chrome.webview.addEventListener('message', ({data}) => {
    if (data.kind === 'snapshot') window.skyApply(data.value);
    else if (data.kind === 'done') window.skyDone(data.action, data.value);
    else if (data.kind === 'error') window.skyError(data.message, data.action);
    else if (data.kind === 'banner') {
      const normal = data.level === 'info';
      toast(data.text, normal ? 'good' : 'warn', normal ? 'info' : 'alert');
      if (data.id != null) {
        const item = $('#toasts').lastElementChild;
        const tap = () => window.chrome.webview.postMessage(JSON.stringify({
          token: skyHostToken, action: 'bannerTap', arg: {id: data.id}
        }));
        item.setAttribute('role', 'button');
        item.tabIndex = 0;
        item.addEventListener('click', tap);
        item.addEventListener('keydown', event => {
          if (event.key === 'Enter' || event.key === ' ') tap();
        });
      }
    }
  });

  Object.assign(S, {
    groups: [], profiles: [], activeProfileId: null, rules: [], conns: [], history: [], dnsList: [], logs: [],
    profileRuleTargets: ['DIRECT', 'REJECT'],
    favorites: new Set(), ruleTestHost: '', exitIp: null, memMb: null,
    tunnel: {config: null, enabled: false, routes: false, profileId: null, interfaces: [], nic: '', directory: -1},
  });
  window.skyApply = snapshot => {
    const group = S.groups[S.groupIdx]?.name;
    const previousProfileId = S.activeProfileId;
    const previousProfileName = activeProfile()?.name;
    const {actions, favorites, ...state} = snapshot;
    const nextRulesKey = JSON.stringify(state.rules);
    const rulesChanged = nextRulesKey !== rulesKey;
    const actionsChanged = actions.length !== supported.size || actions.some(action => !supported.has(action));
    if (rulesChanged) {
      rulesKey = nextRulesKey;
      ruleIndex = new Map();
      for (const rule of state.rules) {
        if (!ruleIndex.has(rule.scope)) ruleIndex.set(rule.scope, new Map());
        ruleIndex.get(rule.scope).set(String(rule.id), rule);
      }
    } else {
      state.rules = S.rules;
    }
    if (S.actPaused && hydrated && S.page === 'activity') {
      delete state.conns;
      delete state.history;
      delete state.dnsList;
    }
    Object.assign(S, state);
    S.favorites = new Set(favorites);
    supported = new Set(actions);
    S.groupIdx = S.groups.findIndex(g => proxyGroupVisible(g) && g.name === (S.groupName || group));
    if (S.groupIdx < 0) S.groupIdx = S.groups.findIndex(proxyGroupVisible);
    if (!hydrated) {
      hydrated = true;
      go('overview', false);
    } else {
      renderNav();
      if (S.page !== 'routing' || rulesChanged || actionsChanged ||
          previousProfileId !== S.activeProfileId || previousProfileName !== activeProfile()?.name) {
        render();
      }
    }
    renderLogs();
  };
  const title = $('#pageTitle');
  title.classList.add('sr-only');
  $('.topbar').replaceWith(title);
  restoreAppearance();
  post('ready');
})();

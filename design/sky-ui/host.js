/* sky-source
[
  ["activeProfile().name", "(activeProfile()?.name || '未选择配置')"],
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
  ["${S.hideIp ? masked : exit.ip}", "${S.hideIp ? masked : esc(exit.ip)}"],
  [": '<span class=\"dim\">—</span>';", ": '<span class=\"dim\">—</span><button class=\"icon-btn sm\" data-act=\"refreshExit\" aria-label=\"查询出口 IP\" title=\"查询出口 IP\">' + icon('refresh') + '</button>';"],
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
  ["模拟内核内存占用 ${S.memMb} MB", "内核内存占用 ${S.memMb == null ? '—' : esc(S.memMb) + ' MB'}"],
  ["演示更新 GeoIP", "更新 GeoIP"],
  ["演示地址", "服务地址"],
  ["${S.webdav.snapshots.length} 个演示快照。", ""],
  ["'v0.9.5 · mihomo 1.19.33 · GPL-3.0'", "`v${esc(S.version)} · GPL-3.0`"],
  ["${wg.current ? '' : 'disabled'}", "${canDiscover ? '' : 'disabled'}"],
  ["['发现目录', wg.current]", "['发现目录', tunnel.status?.lastQuery > 0]"],
  ["已发现对端 ${esc(wg.peer)}", "隧道对端 ${esc(wg.peer)}"],
  ["wg.peer ? '已就绪' : wg.current ? '等待回包' : canDiscover ? '等待目录' : '待启用'", "tunnel.status?.physical || (canDiscover ? '等待网卡' : '待启用')"],
  ["wg.current ? '已生效' : canDiscover ? '无活动目录' : '待启用'", "tunnel.status?.lastQuery > 0 ? '已查询' : canDiscover ? '等待目录' : '待启用'"],
  ["保存至${scope}，随后演示热应用。", "保存至${scope}。"],
  ["配置保留在本次原型会话中。也可以填入演示数据。", "选择文件或粘贴私有 JSON 配置。"],
  ["localIp、privateKey、primaryDirectory 与 fallbackDirectories", "WireGuard 私有 JSON"],
  ["目录条目包含 address、pin 与 token。导入后绑定当前活动配置。", "配置包含私钥和目录凭据。"],
  ["<button class=\"btn\" data-act=\"fillWgDemo\">填入演示数据</button>", ""],
  ["输入订阅链接或选择本地 YAML。原型保存来源，并使用演示节点预览策略组。", "输入订阅链接或选择本地 YAML。"],
  ["<input id=\"newPfFile\" type=\"file\" accept=\".yaml,.yml,text/yaml,application/yaml\" />", "<button class=\"btn\" data-act=\"profileImportFile\">选择本地文件</button>"]
]
*/
  // Only presentation actions reach the prototype's handlers. All mutations
  // of the core and persisted configuration go through the Flutter host.
  const present = act;
  const local = new Set([
    'go', 'rtScope', 'actTab', 'setJump', 'closeModal', 'closeDrawer',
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

  function post(action, arg = {}) {
    window.chrome.webview.postMessage(JSON.stringify({token: skyHostToken, action, arg}));
  }

  currentExit = function () {
    const mode = MODES[S.mode][0];
    const group = S.mode === 'global' ? S.groups.find(g => g.name === 'GLOBAL') : S.groups[0];
    if (!S.running) return {mode, group, name: '核心已停止', detail: '启动后显示当前出口'};
    if (S.mode === 'direct') return {mode, name: '直连', detail: '直接连接目的地址', ip: S.exitIp};
    const name = group && resolveNode(group.now);
    const node = name && findNode(name);
    return {mode, group, name: name || '暂无出站', detail: group ? group.name +
      (node?.delay > 0 ? ' · ' + latTxt(node.delay) : '') : '暂无策略组', ip: S.exitIp};
  };

  const prototypeTunnelStatus = tunnelStatus;
  tunnelStatus = function () {
    const wg = prototypeTunnelStatus();
    if (!wg.ready || !S.running || !S.tunnel.enabled) return wg;
    const status = S.tunnel.status || {};
    const receiving = status.running && status.received > 0 && Date.now() - status.lastReply < 60000;
    return {...wg, current: null, peer: status.running ? status.home : null, lastReply: status.lastReply,
      state: receiving ? 'ok' : 'waiting', tone: receiving ? 'good' : 'warn',
      label: receiving ? '已连通' : '等待回包', detail: receiving ? '已收到 WireGuard 对端回包。' : '正在等待隧道回包。'};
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
    if (name === 'toggleRule') return S.rules.some(r => r.scope === S.rtScope && String(r.id) === arg && r.canToggle);
    if (name === 'moveRule' || name === 'delRule') {
      const id = name === 'delRule' ? arg : arg.slice(0, arg.lastIndexOf(':'));
      return S.rules.some(r => r.scope === S.rtScope && String(r.id) === id && !r.locked);
    }
    if (name === 'openAddRule' || name === 'submitAddRule') return S.rtScope === 'global' || S.activeProfileId != null;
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
    if (logToggle && !S.openLogs) {
      logToggle.innerHTML = icon('play') + '<span>开始记录</span>';
    } else if (logToggle && !S.logPaused) {
      logToggle.innerHTML = icon('pause') + '<span>暂停刷新</span>';
    }
    for (const el of document.querySelectorAll('[data-act]')) {
      if (!('disabled' in el)) continue;
      if (!available(el.dataset.act, el.dataset.arg)) {
        if (!el.disabled) el.dataset.hostDisabled = 'true';
        el.disabled = true;
      } else if (el.dataset.hostDisabled) {
        delete el.dataset.hostDisabled;
        el.disabled = false;
      }
    }
  }

  const renderPage = render;
  render = function () {
    renderPage();
    updateControls();
  };

  act = function (name, arg) {
    if (!available(name, arg)) return;
    const action = route(name, arg);
    if (action === 'local' || modalOpeners.has(name)) {
      present(name, arg);
      if (name === 'go') post('refresh', {page: S.page});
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
        params = {scope: S.rtScope, type: $('#newRuleType').value, payload, target: $('#newRuleTarget').value};
        break;
      }
      case 'ruleToggle': case 'ruleDelete': params = {scope: S.rtScope, id: arg}; break;
      case 'ruleMove': {
        const split = arg.lastIndexOf(':');
        params = {scope: S.rtScope, id: arg.slice(0,split), direction: Number(arg.slice(split+1))};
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
    favorites: new Set(), ruleTestHost: '', exitIp: null, memMb: null,
    tunnel: {config: null, enabled: false, routes: false, profileId: null, interfaces: [], nic: '', directory: -1},
    webdav: {url: '—', snapshots: []},
  });
  window.skyApply = snapshot => {
    const group = S.groups[S.groupIdx]?.name;
    const {actions, favorites, ...state} = snapshot;
    if (S.actPaused && hydrated && S.page === 'activity') {
      delete state.conns;
      delete state.history;
      delete state.dnsList;
    }
    Object.assign(S, state);
    S.favorites = new Set(favorites);
    supported = new Set(actions);
    S.groupIdx = Math.max(0, S.groups.findIndex(g => g.name === (S.groupName || group)));
    if (!hydrated) {
      hydrated = true;
      go('overview', false);
    } else if (!document.activeElement?.matches('#mixedPortInput')) {
      renderNav();
      render();
    }
    updateTraffic();
    renderLogs();
    updateControls();
  };
  const title = $('#pageTitle');
  title.classList.add('sr-only');
  $('.topbar').replaceWith(title);
  setTheme('light');
  post('ready');
})();

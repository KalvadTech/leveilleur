(() => {
  const shell = document.querySelector('.app-shell');
  const csrf = shell ? shell.dataset.csrf || '' : '';
  let monitorType = 'http';
  let editingProject = null;

  function toast(message, isError = false) {
    let el = document.getElementById('toast');
    if (!el) {
      el = document.createElement('div');
      el.id = 'toast';
      document.body.appendChild(el);
    }
    el.className = `toast${isError ? ' form-error' : ''}`;
    el.textContent = message;
    clearTimeout(window.leveilleurToastTimer);
    window.leveilleurToastTimer = setTimeout(() => el.classList.add('hidden'), 3800);
  }

  async function request(path, options = {}) {
    const headers = new Headers(options.headers || {});
    headers.set('accept', 'application/json');
    if (options.body) headers.set('content-type', 'application/json');
    if (csrf) headers.set('x-csrf-token', csrf);
    const response = await fetch(path, {...options, headers, credentials: 'same-origin'});
    const text = await response.text();
    let body = {};
    if (text) {
      try { body = JSON.parse(text); } catch { body = {error: {message: text}}; }
    }
    if (!response.ok) {
      const error = body.error || {};
      const detail = error.field ? `${error.field}: ${error.message}` : (error.message || `HTTP ${response.status}`);
      throw new Error(detail);
    }
    return {status: response.status, body};
  }

  function value(id) {
    const el = document.getElementById(id);
    return el ? el.value.trim() : '';
  }

  function setValue(id, next) {
    const el = document.getElementById(id);
    if (el) el.value = next == null ? '' : String(next);
  }

  function setChecked(id, next) {
    const el = document.getElementById(id);
    if (el) el.checked = Boolean(next);
  }

  function numberValue(id, fallback = 0) {
    const parsed = Number.parseInt(value(id), 10);
    return Number.isFinite(parsed) ? parsed : fallback;
  }

  function headersValue(id) {
    const result = {};
    const lines = value(id).split('\n');
    for (const line of lines) {
      const index = line.indexOf(':');
      if (index > 0) result[line.slice(0, index).trim()] = line.slice(index + 1).trim();
    }
    return result;
  }

  function headersText(headers) {
    return Object.entries(headers || {}).map(([key, val]) => `${key}: ${val}`).join('\n');
  }

  function confirmDelete(label) {
    return window.confirm(`Delete ${label}? This cannot be undone.`);
  }

  function selectMonitorType(type) {
    monitorType = type;
    document.querySelectorAll('[data-monitor-type]').forEach(button => {
      button.classList.toggle('active', button.dataset.monitorType === type);
    });
    document.querySelectorAll('[data-config-section]').forEach(section => {
      section.classList.toggle('hidden', section.dataset.configSection !== type);
    });
    const result = document.getElementById('probe-result');
    if (result) result.textContent = '';
  }

  function selectChannelMedium() {
    const medium = value('channel-medium') || 'ntfy';
    document.querySelectorAll('[data-channel-section]').forEach(section => {
      section.classList.toggle('hidden', section.dataset.channelSection !== medium);
    });
  }

  function addAlertRule(rule = null) {
    const template = document.getElementById('alert-rule-template');
    const container = document.getElementById('alert-rules-container');
    if (!template || !container) return;
    const row = template.content.firstElementChild.cloneNode(true);
    if (rule) {
      row.querySelector('.rule-channel').value = rule.channel_id;
      row.querySelector('.rule-trigger').value = (rule.trigger_on || ['down']).sort().join(',');
      row.querySelector('.rule-threshold').value = rule.failure_threshold || 1;
      row.querySelector('.rule-recovery').checked = Boolean(rule.notify_recovery);
      row.querySelector('.rule-repeat').value = rule.repeat_every_ms || 0;
    }
    container.appendChild(row);
  }

  function collectRules() {
    return [...document.querySelectorAll('.rule-editor-row')].filter(row => !row.closest('template')).map(row => ({
      channel_id: row.querySelector('.rule-channel').value,
      trigger_on: row.querySelector('.rule-trigger').value.split(','),
      failure_threshold: Number.parseInt(row.querySelector('.rule-threshold').value, 10) || 1,
      notify_recovery: row.querySelector('.rule-recovery').checked,
      repeat_every_ms: Number.parseInt(row.querySelector('.rule-repeat').value, 10) || 0
    }));
  }

  function collectMonitor() {
    let config;
    if (monitorType === 'http') {
      const statusText = value('monitor-http-status') || '200';
      const statuses = statusText.split(',').map(part => Number.parseInt(part.trim(), 10)).filter(Number.isFinite);
      config = {
        url: value('monitor-http-url'),
        method: value('monitor-http-method'),
        expected_status: statuses.length === 1 ? statuses[0] : statuses,
        body_contains: value('monitor-http-body-contains'),
        headers: headersValue('monitor-http-headers'),
        body: value('monitor-http-body'),
        content_type: 'application/octet-stream',
        follow_redirects: document.getElementById('monitor-http-follow').checked
      };
    } else if (monitorType === 'tls_cert') {
      config = {
        host: value('monitor-tls-host'),
        resolve_to: value('monitor-tls-resolve'),
        port: numberValue('monitor-tls-port', 443),
        warn_days: numberValue('monitor-tls-warn', 14),
        critical_days: numberValue('monitor-tls-critical', 3)
      };
    } else {
      config = {url: value('monitor-node-url'), api_key: value('monitor-node-key')};
    }
    return {
      name: value('monitor-name'),
      project_slug: value('monitor-project'),
      type: monitorType,
      config,
      interval_ms: numberValue('monitor-interval', 30000),
      timeout_ms: numberValue('monitor-timeout', 5000),
      show_on_status_page: document.getElementById('monitor-status-page').checked,
      enabled: document.getElementById('monitor-enabled').checked,
      alert_rules: collectRules()
    };
  }

  function resetMonitor() {
    const form = document.getElementById('monitor-form');
    if (!form) return;
    form.reset();
    setValue('monitor-id', '');
    setValue('monitor-interval', 30000);
    setValue('monitor-timeout', 5000);
    setValue('monitor-http-status', 200);
    setValue('monitor-tls-port', 443);
    setValue('monitor-tls-warn', 14);
    setValue('monitor-tls-critical', 3);
    setChecked('monitor-status-page', true);
    setChecked('monitor-enabled', true);
    document.getElementById('alert-rules-container').replaceChildren();
    selectMonitorType('http');
  }

  async function editMonitor(id) {
    const {body} = await request(`/api/v1/monitors/${encodeURIComponent(id)}`);
    const monitor = body.data;
    resetMonitor();
    setValue('monitor-id', monitor.id);
    setValue('monitor-name', monitor.name);
    setValue('monitor-project', monitor.project_slug);
    setValue('monitor-interval', monitor.interval_ms);
    setValue('monitor-timeout', monitor.timeout_ms);
    setChecked('monitor-status-page', monitor.show_on_status_page);
    setChecked('monitor-enabled', monitor.enabled);
    selectMonitorType(monitor.type);
    const config = monitor.config || {};
    if (monitor.type === 'http') {
      setValue('monitor-http-url', config.url);
      setValue('monitor-http-method', String(config.method || 'GET').toUpperCase());
      setValue('monitor-http-status', Array.isArray(config.expected_status) ? config.expected_status.join(',') : config.expected_status);
      setValue('monitor-http-body-contains', config.body_contains);
      setValue('monitor-http-headers', headersText(config.headers));
      setValue('monitor-http-body', config.body);
      setChecked('monitor-http-follow', config.follow_redirects);
    } else if (monitor.type === 'tls_cert') {
      setValue('monitor-tls-host', config.host);
      setValue('monitor-tls-resolve', config.resolve_to);
      setValue('monitor-tls-port', config.port);
      setValue('monitor-tls-warn', config.warn_days);
      setValue('monitor-tls-critical', config.critical_days);
    } else {
      setValue('monitor-node-url', config.url);
      setValue('monitor-node-key', config.api_key);
    }
    const {body: ruleBody} = await request(`/api/v1/alert-rules?monitor_id=${encodeURIComponent(id)}`);
    (ruleBody.data || []).forEach(addAlertRule);
    document.getElementById('monitor-form').scrollIntoView({behavior: 'smooth', block: 'start'});
  }

  function resetProject() {
    editingProject = null;
    const form = document.getElementById('project-form');
    if (form) form.reset();
    const slug = document.getElementById('project-slug');
    if (slug) slug.disabled = false;
  }

  async function editProject(slug) {
    const {body} = await request(`/api/v1/projects/${encodeURIComponent(slug)}`);
    editingProject = slug;
    setValue('project-slug', body.data.slug);
    setValue('project-name', body.data.name);
    setValue('project-display', body.data.display_mode);
    setChecked('project-public', body.data.public);
    document.getElementById('project-slug').disabled = true;
  }

  function collectChannel() {
    const medium = value('channel-medium');
    let config;
    if (medium === 'email') {
      config = {
        relay: value('channel-email-relay'),
        port: numberValue('channel-email-port', 587),
        from: value('channel-email-from'),
        to: value('channel-email-to'),
        username: value('channel-email-username'),
        password: value('channel-email-password'),
        tls: value('channel-email-tls'),
        ssl: document.getElementById('channel-email-ssl').checked
      };
    } else if (medium === 'webhook') {
      config = {url: value('channel-webhook-url'), headers: headersValue('channel-webhook-headers')};
    } else {
      config = {
        url: value('channel-ntfy-url'),
        token: value('channel-ntfy-token'),
        priority: value('channel-ntfy-priority'),
        tags: value('channel-ntfy-tags')
      };
    }
    return {name: value('channel-name'), medium, config};
  }

  function resetChannel() {
    const form = document.getElementById('channel-form');
    if (form) form.reset();
    setValue('channel-id', '');
    setValue('channel-medium', 'ntfy');
    selectChannelMedium();
  }

  async function editChannel(id) {
    const {body} = await request(`/api/v1/alert-channels/${encodeURIComponent(id)}`);
    const channel = body.data;
    resetChannel();
    setValue('channel-id', channel.id);
    setValue('channel-name', channel.name);
    setValue('channel-medium', channel.medium);
    selectChannelMedium();
    const config = channel.config || {};
    if (channel.medium === 'email') {
      ['relay', 'port', 'from', 'to', 'username', 'password', 'tls'].forEach(key => {
        const val = Array.isArray(config[key]) ? config[key].join(',') : config[key];
        setValue(`channel-email-${key}`, val);
      });
      setChecked('channel-email-ssl', config.ssl);
    } else if (channel.medium === 'webhook') {
      setValue('channel-webhook-url', config.url);
      setValue('channel-webhook-headers', headersText(config.headers));
    } else {
      ['url', 'token', 'priority', 'tags'].forEach(key => setValue(`channel-ntfy-${key}`, config[key]));
    }
  }

  async function handleForm(form) {
    const kind = form.dataset.form;
    if (kind === 'monitor') {
      const id = value('monitor-id');
      const payload = collectMonitor();
      const {body} = await request(id ? `/api/v1/monitors/${encodeURIComponent(id)}` : '/api/v1/monitors', {
        method: id ? 'PUT' : 'POST', body: JSON.stringify(payload)
      });
      toast(id ? 'Monitor updated' : 'Monitor created');
      if (shell && shell.dataset.page === 'monitor-form') {
        window.location.href = `/monitors/${encodeURIComponent(body.data.id)}`;
        return;
      }
      resetMonitor();
    } else if (kind === 'project') {
      const slug = value('project-slug');
      const payload = {
        slug,
        name: value('project-name'),
        display_mode: value('project-display'),
        public: document.getElementById('project-public').checked
      };
      await request(editingProject ? `/api/v1/projects/${encodeURIComponent(editingProject)}` : '/api/v1/projects', {
        method: editingProject ? 'PUT' : 'POST', body: JSON.stringify(payload)
      });
      toast(editingProject ? 'Project updated' : 'Project created');
      resetProject();
    } else if (kind === 'channel') {
      const id = value('channel-id');
      await request(id ? `/api/v1/alert-channels/${encodeURIComponent(id)}` : '/api/v1/alert-channels', {
        method: id ? 'PUT' : 'POST', body: JSON.stringify(collectChannel())
      });
      toast(id ? 'Channel updated' : 'Channel created');
      resetChannel();
    } else if (kind === 'oidc') {
      await request('/api/v1/settings/oidc', {method: 'PUT', body: JSON.stringify({
        issuer: value('oidc-issuer'),
        client_id: value('oidc-client-id'),
        client_secret: value('oidc-client-secret'),
        redirect_uri: value('oidc-redirect'),
        scopes: value('oidc-scopes')
      })});
      toast('OIDC settings saved');
    } else if (kind === 'local-user') {
      const password = value('local-new-password');
      if (password !== value('local-new-password-confirmation')) throw new Error('password_confirmation: passwords do not match');
      await request('/api/v1/local-users', {
        method: 'POST', body: JSON.stringify({username: value('local-new-username'), password})
      });
      form.reset();
      toast('Local user created');
    } else if (kind === 'api-key') {
      const scopes = [...form.querySelectorAll('input[type="checkbox"]:checked')].map(input => input.name);
      const {body} = await request('/api/v1/api-keys', {
        method: 'POST', body: JSON.stringify({name: value('api-key-name'), scopes})
      });
      const result = document.getElementById('api-key-result');
      result.textContent = `${body.token}\n\nCopy this token now. It will not be shown again.`;
      result.classList.remove('hidden');
      form.reset();
      toast('API key created');
    } else if (kind === 'sentry') {
      await request('/api/v1/settings/sentry', {method: 'PUT', body: JSON.stringify({
        dsn: value('sentry-dsn'),
        environment: value('sentry-environment'),
        release: value('sentry-release'),
        enabled: document.getElementById('sentry-enabled').checked
      })});
      toast('Sentry settings saved');
    } else if (kind === 'general') {
      await request('/api/v1/settings/wallboard_public', {
        method: 'PUT', body: JSON.stringify(document.getElementById('setting-wallboard-public').checked)
      });
      await request('/api/v1/settings/retention_hours', {
        method: 'PUT', body: JSON.stringify(numberValue('setting-retention', 24))
      });
      toast('General settings saved');
    } else if (kind === 'smtp') {
      const payload = {};
      ['relay', 'from', 'username', 'password'].forEach(key => {
        const next = value(`smtp-${key}`);
        if (next) payload[key] = next;
      });
      const port = value('smtp-port');
      if (port) payload.port = Number.parseInt(port, 10);
      const to = value('smtp-to');
      if (to) payload.to = to.split(',').map(item => item.trim()).filter(Boolean);
      await request('/api/v1/settings/smtp_defaults', {method: 'PUT', body: JSON.stringify(payload)});
      toast('SMTP defaults saved');
    }
  }

  document.addEventListener('submit', async event => {
    const form = event.target.closest('[data-form]');
    if (!form) return;
    event.preventDefault();
    const button = form.querySelector('button[type="submit"]');
    if (button) button.disabled = true;
    try {
      await handleForm(form);
    } catch (error) {
      toast(error.message, true);
    } finally {
      if (button) button.disabled = false;
    }
  });

  document.addEventListener('change', async event => {
    const target = event.target;
    if (target.id === 'channel-medium') selectChannelMedium();
    if (target.matches('[data-project-filter], [data-search-input]')) applyFilters();
    if (target.matches('[data-action="update-role"]')) {
      try {
        await request(`/api/v1/users/${encodeURIComponent(target.dataset.id)}`, {
          method: 'PUT', body: JSON.stringify({role: target.value})
        });
        toast('User role updated');
      } catch (error) {
        toast(error.message, true);
      }
    }
  });

  document.addEventListener('input', event => {
    if (event.target.matches('[data-search-input]')) applyFilters();
  });

  document.addEventListener('click', async event => {
    const target = event.target.closest('[data-action], [data-monitor-type], [data-filter]');
    if (!target) return;
    const action = target.dataset.action;
    if (target.dataset.monitorType) selectMonitorType(target.dataset.monitorType);
    if (target.dataset.filter) {
      document.querySelectorAll('[data-filter]').forEach(button => button.classList.toggle('active', button === target));
      applyFilters();
    }
    if (action === 'theme') {
      const dark = !document.documentElement.classList.contains('dark');
      document.documentElement.classList.toggle('dark', dark);
      document.documentElement.dataset.theme = dark ? 'dark' : 'light';
      localStorage.setItem('leveilleur-theme', dark ? 'dark' : 'light');
      return;
    }
    if (action === 'add-rule') addAlertRule();
    if (action === 'remove-rule') target.closest('.rule-editor-row').remove();
    if (action === 'new-monitor') resetMonitor();
    if (action === 'new-project') resetProject();
    if (action === 'new-channel') resetChannel();
    try {
      if (action === 'logout') {
        await request('/logout', {method: 'POST'});
        window.location.href = '/';
      } else if (action === 'test-probe') {
        target.disabled = true;
        const output = document.getElementById('probe-result');
        output.textContent = 'Checking...';
        const {body} = await request('/api/v1/probe/test', {method: 'POST', body: JSON.stringify(collectMonitor())});
        output.textContent = `${body.data.status.toUpperCase()} / ${body.data.latency_ms}ms / ${body.data.reason}`;
      } else if (action === 'toggle-monitor') {
        target.disabled = true;
        const wasEnabled = target.dataset.enabled === 'true';
        await request(`/api/v1/monitors/${encodeURIComponent(target.dataset.id)}/${wasEnabled ? 'pause' : 'resume'}`, {method: 'POST'});
        target.dataset.enabled = wasEnabled ? 'false' : 'true';
        target.textContent = wasEnabled ? 'Unpause' : 'Pause';
        toast(wasEnabled ? 'Monitor paused' : 'Monitor unpaused');
      } else if (action === 'edit-monitor') {
        await editMonitor(target.dataset.id);
      } else if (action === 'delete-monitor' && confirmDelete('this monitor')) {
        await request(`/api/v1/monitors/${encodeURIComponent(target.dataset.id)}`, {method: 'DELETE'});
        toast('Monitor deleted');
      } else if (action === 'edit-project') {
        await editProject(target.dataset.id);
      } else if (action === 'delete-project' && confirmDelete('this project')) {
        await request(`/api/v1/projects/${encodeURIComponent(target.dataset.id)}`, {method: 'DELETE'});
        toast('Project deleted');
      } else if (action === 'edit-channel') {
        await editChannel(target.dataset.id);
      } else if (action === 'delete-channel' && confirmDelete('this channel')) {
        await request(`/api/v1/alert-channels/${encodeURIComponent(target.dataset.id)}`, {method: 'DELETE'});
        toast('Channel deleted');
      } else if (action === 'test-channel') {
        await request(`/api/v1/alert-channels/${encodeURIComponent(target.dataset.id)}/test`, {method: 'POST'});
        toast('Test notification sent');
      } else if (action === 'delete-api-key' && confirmDelete('this API key')) {
        await request(`/api/v1/api-keys/${encodeURIComponent(target.dataset.id)}`, {method: 'DELETE'});
        target.closest('.admin-row').remove();
        toast('API key deleted');
      }
    } catch (error) {
      toast(error.message, true);
    } finally {
      if (action === 'test-probe' || action === 'toggle-monitor') target.disabled = false;
    }
  });

  document.addEventListener('keydown', event => {
    if (event.key === '/' && !['INPUT', 'TEXTAREA', 'SELECT'].includes(document.activeElement.tagName)) {
      const search = document.querySelector('[data-search-input]');
      if (search) {
        event.preventDefault();
        search.focus();
      }
    }
  });

  function applyFilters() {
    const grid = document.querySelector('[data-monitor-grid]');
    if (!grid) return;
    const active = document.querySelector('[data-filter].active');
    const issueFilter = active ? active.dataset.filter : 'all';
    const projectSelect = document.querySelector('[data-project-filter]');
    const project = projectSelect ? projectSelect.value : 'all';
    const searchInput = document.querySelector('[data-search-input]');
    const search = searchInput ? searchInput.value.trim().toLowerCase() : '';
    let visible = 0;
    grid.querySelectorAll('[data-monitor-id]').forEach(card => {
      const issue = ['down', 'warn'].includes(card.dataset.status);
      const matchesIssue = issueFilter === 'all' || issue;
      const matchesProject = project === 'all' || card.dataset.project === project;
      const matchesSearch = !search || (card.dataset.search || '').includes(search);
      const show = matchesIssue && matchesProject && matchesSearch;
      card.classList.toggle('hidden', !show);
      if (show) visible += 1;
    });
    const empty = document.querySelector('[data-empty-filter]');
    if (empty) empty.classList.toggle('hidden', visible !== 0);
  }

  selectMonitorType('http');
  selectChannelMedium();
  if (shell && shell.dataset.page === 'monitor-form' && shell.dataset.monitorId) {
    editMonitor(shell.dataset.monitorId).catch(error => toast(error.message, true));
  }
  applyFilters();
  const liveGrid = document.querySelector('[data-monitor-grid]');
  if (liveGrid) {
    const observer = new MutationObserver(applyFilters);
    observer.observe(liveGrid, {childList: true, subtree: true, attributes: true, attributeFilter: ['data-status', 'data-search', 'data-project']});
  }
})();

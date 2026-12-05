'use strict';
'require view';
'require uci';
'require rpc';
'require poll';
'require ui';

/*
 * GL-MT6000 — Network quality.
 *
 * The LuCI port of the milkflint UI's "Speed & latency → Network quality"
 * page: the latency of the WAN gateway, of an internet target and of DNS
 * lookups, sampled every few seconds by the netquality probe, with the
 * same 0-100 score and the same windows (five minutes for the score and
 * the bars, an hour for the chart). History comes from the probe's minute
 * files through netquality history.
 */

var WINDOW = 300;
var HOUR = 3600;

/* LuCI has no `ubus` class any more: its ubus.js was folded into rpc.js,
 * where calls are declared and the declared function returns a Promise. */
var rpcStatus = rpc.declare({
	object: 'netquality',
	method: 'status',
	params: [ 'since' ]
});

var rpcHistory = rpc.declare({
	object: 'netquality',
	method: 'history',
	params: [ 'span', 'step' ]
});
var MAX_MS = 2500;

function num(v) {
	return (typeof v === 'number' && isFinite(v)) ? v : null;
}

function possibleTime(v) {
	var n = num(v);

	if (v === null || v === undefined)
		return true;

	return n !== null && n >= 0 && n <= MAX_MS;
}

function possibleSample(s) {
	if (!s || !possibleTime(s.gateway) || !possibleTime(s.internet) || !possibleTime(s.dns))
		return false;

	var k;

	if (s.dns_servers)
		for (k in s.dns_servers)
			if (!possibleTime(s.dns_servers[k]))
				return false;

	if (s.routes)
		for (k in s.routes)
			if (!possibleTime(s.routes[k]))
				return false;

	return true;
}

function possibleStat(st) {
	if (st === null || st === undefined)
		return null;

	if (!possibleTime(st[0]))
		return null;

	return possibleTime(st[1]) ? st : [ st[0], null, st[2], st[3] ];
}

function quantile(sorted, q) {
	if (!sorted.length)
		return undefined;

	var i = Math.min(sorted.length - 1, Math.max(0, Math.round(q * (sorted.length - 1))));
	return sorted[i];
}

function summarizeValues(values) {
	var answered = [], i;

	for (i = 0; i < values.length; i++)
		if (num(values[i]) !== null)
			answered.push(values[i]);

	answered.sort(function(a, b) { return a - b; });

	return {
		current: values.length ? num(values[values.length - 1]) : null,
		typical: quantile(answered, 0.5),
		worst: quantile(answered, 0.95),
		peak: answered.length ? answered[answered.length - 1] : undefined,
		loss: values.length ? 1 - answered.length / values.length : 0,
		answered: answered.length
	};
}

function summarize(samples, gatewayAnswers) {
	var ok = samples.filter(possibleSample);
	var probes = {
		gateway: summarizeValues(ok.map(function(s) { return s.gateway; })),
		internet: summarizeValues(ok.map(function(s) { return s.internet; })),
		dns: summarizeValues(ok.map(function(s) { return s.dns; }))
	};

	var jitterSum = 0, jitterCount = 0, previous = null;

	ok.forEach(function(s) {
		if (num(s.internet) !== null && previous !== null) {
			jitterSum += Math.abs(s.internet - previous);
			jitterCount++;
		}
		previous = num(s.internet);
	});

	var jitter = jitterCount ? jitterSum / jitterCount : undefined;

	var gatewaySilent = gatewayAnswers === false ||
		((gatewayAnswers === null || gatewayAnswers === undefined) &&
		 ok.length >= 3 && probes.gateway.answered === 0 && probes.internet.answered > 0);

	function scale(value, good, bad) {
		if (value <= good)
			return 100;
		if (value >= bad)
			return 0;
		return 100 * (1 - (value - good) / (bad - good));
	}

	var parts = [], net = probes.internet;

	parts.push([ 0.25, scale(net.loss, 0, 0.1) ]);
	parts.push([ 0.3, net.typical !== undefined ? scale(net.typical, 20, 200) : 0 ]);
	parts.push([ 0.15, jitter !== undefined ? scale(jitter, 3, 50) : 0 ]);
	parts.push([ 0.15, probes.dns.typical === undefined ? 0 :
		scale(probes.dns.typical, 30, 400) * (1 - probes.dns.loss) ]);

	if (!gatewaySilent)
		parts.push([ 0.15, probes.gateway.typical === undefined ? 0 :
			scale(probes.gateway.typical, 3, 50) * (1 - probes.gateway.loss) ]);

	var weight = parts.reduce(function(w, p) { return w + p[0]; }, 0);
	var score = ok.length === 0 ? undefined :
		Math.round(parts.reduce(function(s, p) { return s + p[0] * p[1]; }, 0) / weight);

	return { probes: probes, jitter: jitter, score: score, gatewaySilent: gatewaySilent };
}

function rating(score) {
	if (score >= 85)
		return { label: _('Excellent'), color: '#2e7d32' };
	if (score >= 70)
		return { label: _('Good'), color: '#558b2f' };
	if (score >= 50)
		return { label: _('Fair'), color: '#ef6c00' };
	return { label: _('Poor'), color: '#c62828' };
}

function ms(v) {
	if (num(v) === null)
		return '—';

	return (v < 10 ? v.toFixed(1) : String(Math.round(v))) + ' ms';
}

function pct(v) {
	return (v * 100).toFixed(1) + ' %';
}

function timeLabel(t) {
	return new Date(t * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}

function segments(points) {
	var segs = [], cur = [];

	points.forEach(function(p) {
		if (num(p.v) === null) {
			if (cur.length)
				segs.push(cur);
			cur = [];
		}
		else {
			cur.push(p);
		}
	});

	if (cur.length)
		segs.push(cur);

	return segs;
}

function chart(points, fields, t0, t1, yMax) {
	var W = 840, H = 230, ML = 46, MR = 12, MT = 12, MB = 26;
	var ymax = yMax || 20, i;

	points.forEach(function(p) {
		fields.forEach(function(f) {
			if (num(p[f.key]) !== null && p[f.key] > ymax)
				ymax = p[f.key];
		});
	});

	ymax = Math.ceil(ymax / 10) * 10;
	if (ymax < 10)
		ymax = 10;

	var span = Math.max(1, t1 - t0);

	function x(t) {
		return ML + (Math.max(0, Math.min(t1, t)) - t0) / span * (W - ML - MR);
	}

	function y(v) {
		return MT + (1 - v / ymax) * (H - MT - MB);
	}

	var svg = [ '<svg viewBox="0 0 ' + W + ' ' + H + '" width="100%" height="' + H + '">' ];

	for (i = 0; i <= 4; i++) {
		var gv = ymax * i / 4, gy = y(gv);

		svg.push('<line x1="' + ML + '" y1="' + gy.toFixed(1) + '" x2="' + (W - MR) +
			'" y2="' + gy.toFixed(1) + '" stroke="currentColor" stroke-opacity="0.12"/>');
		svg.push('<text x="' + (ML - 6) + '" y="' + (gy + 4).toFixed(1) +
			'" text-anchor="end" font-size="11" fill="currentColor" fill-opacity="0.7">' +
			Math.round(gv) + '</text>');
	}

	for (i = 0; i <= 3; i++) {
		var t = t0 + span * i / 3;

		svg.push('<text x="' + x(t).toFixed(1) + '" y="' + (H - 8) +
			'" text-anchor="middle" font-size="11" fill="currentColor" fill-opacity="0.7">' +
			timeLabel(t) + '</text>');
	}

	fields.forEach(function(f) {
		segments(points.map(function(p) { return { t: p.t, v: p[f.key] }; })).forEach(function(seg) {
			svg.push('<polyline fill="none" stroke="' + f.color + '" stroke-width="' +
				(f.width || 1.6) + '"' + (f.dash ? ' stroke-dasharray="4 3"' : '') + ' points="' +
				seg.map(function(p) { return x(p.t).toFixed(1) + ',' + y(p.v).toFixed(1); }).join(' ') +
				'"/>');
		});
	});

	svg.push('</svg>');

	return E('div', {}, [
		E('div', { 'class': 'nq-legend', 'style': 'margin:4px 0' },
			fields.map(function(f) {
				return E('span', { 'style': 'margin-right:16px;color:' + f.color }, '● ' + f.label);
			})),
		E('div', { 'innerHTML': svg.join('') })
	]);
}

return view.extend({
	load: function() {
		var self = this;

		this.samples = [];
		this.status = null;
		this.history = null;
		this.spanSec = 21600;
		this.stepSec = 60;
		this.lastHistory = 0;

		return uci.load('netquality').then(function() {
			return Promise.all([
				self.callStatus(0),
				self.callHistory(self.spanSec, self.stepSec)
			]);
		}).then(function(r) {
			self.applyStatus(r[0], true);
			self.history = r[1];
		});
	},

	callStatus: function(since) {
		return rpcStatus({ since: since || 0 })
			.catch(function() { return null; });
	},

	callHistory: function(span, step) {
		return rpcHistory({ span: span, step: step })
			.catch(function() { return null; });
	},

	applyStatus: function(st, reset) {
		if (!st)
			return;

		this.status = st;

		var held = reset ? [] : this.samples;
		var newest = held.length ? held[held.length - 1].t : 0;
		var cutoff = st.now - HOUR;
		var self = this;

		(st.samples || []).forEach(function(s) {
			if (s && typeof s.t === 'number' && s.t > newest && possibleSample(s))
				held.push(s);
		});

		this.samples = held
			.filter(function(s) { return s.t > cutoff; })
			.sort(function(a, b) { return a.t - b.t; });
	},

	windowSamples: function() {
		var now = this.status ? this.status.now : Math.floor(Date.now() / 1000);
		var self = this;

		return this.samples.filter(function(s) { return s.t >= now - WINDOW; });
	},

	refresh: function() {
		var self = this;
		var since = this.samples.length ? this.samples[this.samples.length - 1].t : 0;

		return this.callStatus(since).then(function(st) {
			self.applyStatus(st, false);
			self.updateLive();
		}).catch(function() {});
	},

	updateLive: function() {
		if (!this.nodes)
			return;

		var summary = summarize(this.windowSamples(),
			this.status ? this.status.gateway_answers : null);

		this.nodes.score.innerHTML = '';
		this.nodes.score.appendChild(this.renderScore(summary));

		this.nodes.probes.innerHTML = '';
		this.nodes.probes.appendChild(this.renderProbes(summary));

		var now = this.status ? this.status.now : Math.floor(Date.now() / 1000);
		var pts = this.samples.filter(function(s) { return s.t >= now - HOUR; });

		this.nodes.chart.innerHTML = '';
		this.nodes.chart.appendChild(chart(pts, [
			{ key: 'internet', label: _('Internet'), color: '#1976d2' },
			{ key: 'dns', label: _('DNS'), color: '#7b1fa2' },
			{ key: 'gateway', label: _('Gateway'), color: '#388e3c' }
		], now - HOUR, now));

		this.nodes.dnstable.innerHTML = '';
		this.nodes.dnstable.appendChild(this.renderDnsTable(summary));

		this.nodes.routestable.innerHTML = '';
		this.nodes.routestable.appendChild(this.renderRoutes(summary));

		this.nodes.state.textContent = !this.status
			? _('No data from the probe.')
			: (this.status.enabled
				? _('Probing every %s s').format(this.status.interval || '?')
				: _('Probe disabled'));
	},

	renderScore: function(summary) {
		var score = summary.score;
		var r = score !== undefined ? rating(score) : { label: _('No data'), color: '#9e9e9e' };
		var deg = score !== undefined ? Math.round(score * 3.6) : 0;

		var ring = '<div style="width:120px;height:120px;border-radius:50%;margin:auto;' +
			'background:conic-gradient(' + r.color + ' ' + deg + 'deg, rgba(128,128,128,0.18) ' + deg + 'deg);' +
			'display:flex;align-items:center;justify-content:center">' +
			'<div style="width:92px;height:92px;border-radius:50%;background:var(--background-color, #fff);' +
			'display:flex;align-items:center;justify-content:center;flex-direction:column">' +
			'<span style="font-size:30px;font-weight:600;line-height:1">' +
			(score !== undefined ? score : '—') + '</span>' +
			'<span style="font-size:13px;color:' + r.color + '">' + r.label + '</span>' +
			'</div></div>';

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Score')),
			E('div', { 'innerHTML': ring }),
			E('p', { 'style': 'text-align:center;margin-top:8px;color:inherit;opacity:0.75' },
				_('Last five minutes')),
			E('p', { 'style': 'text-align:center;margin:4px 0' },
				_('Jitter: %s').format(summary.jitter !== undefined ? ms(summary.jitter) : '—'))
		]);
	},

	probeRow: function(label, p, extra) {
		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td' }, label),
			E('td', { 'class': 'td' }, ms(p.current)),
			E('td', { 'class': 'td' }, ms(p.typical)),
			E('td', { 'class': 'td' }, ms(p.worst)),
			E('td', { 'class': 'td' }, pct(p.loss)),
			E('td', { 'class': 'td' }, extra || '')
		]);
	},

	renderProbes: function(summary) {
		var rows = [];

		rows.push(E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th' }, _('Probe')),
			E('th', { 'class': 'th' }, _('Now')),
			E('th', { 'class': 'th' }, _('Typical')),
			E('th', { 'class': 'th' }, _('Worst (p95)')),
			E('th', { 'class': 'th' }, _('Loss')),
			E('th', { 'class': 'th' }, '')
		]));

		rows.push(this.probeRow(_('Internet'), summary.probes.internet));
		rows.push(this.probeRow(_('DNS'), summary.probes.dns));

		if (summary.gatewaySilent)
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, _('Gateway')),
				E('td', { 'class': 'td', 'colspan': 5 }, _('Does not answer pings; left out of the score.'))
			]));
		else
			rows.push(this.probeRow(_('Gateway'), summary.probes.gateway));

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Probes')),
			E('table', { 'class': 'table' }, rows)
		]);
	},

	renderDnsTable: function(summary) {
		var ok = this.windowSamples().filter(possibleSample);
		var keys = [], groups = {}, self = this;

		ok.forEach(function(s) {
			if (!s.dns_servers)
				return;
			for (var k in s.dns_servers) {
				if (!groups[k]) {
					groups[k] = [];
					keys.push(k);
				}
				groups[k].push(s.dns_servers[k]);
			}
		});

		if (!keys.length)
			return E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('DNS servers')),
				E('p', {}, _('No DNS server reported by the probe yet.'))
			]);

		var rows = [ E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th' }, _('Server')),
			E('th', { 'class': 'th' }, _('Typical')),
			E('th', { 'class': 'th' }, _('Worst (p95)')),
			E('th', { 'class': 'th' }, _('Loss'))
		]) ];

		keys.forEach(function(k) {
			var p = summarizeValues(groups[k]);
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, k),
				E('td', { 'class': 'td' }, ms(p.typical)),
				E('td', { 'class': 'td' }, ms(p.worst)),
				E('td', { 'class': 'td' }, pct(p.loss))
			]));
		});

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('DNS servers')),
			E('table', { 'class': 'table' }, rows)
		]);
	},

	renderRoutes: function(summary) {
		var ok = this.windowSamples().filter(possibleSample);
		var labels = {}, keys = [], groups = {};

		if (this.status && this.status.targets && this.status.targets.routes)
			this.status.targets.routes.forEach(function(r) { labels[r.key] = r.label; });

		ok.forEach(function(s) {
			if (!s.routes)
				return;
			for (var k in s.routes) {
				if (!groups[k]) {
					groups[k] = [];
					keys.push(k);
				}
				groups[k].push(s.routes[k]);
			}
		});

		if (!keys.length)
			return E('div');

		var rows = [ E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th' }, _('Route')),
			E('th', { 'class': 'th' }, _('Typical')),
			E('th', { 'class': 'th' }, _('Worst (p95)')),
			E('th', { 'class': 'th' }, _('Loss'))
		]) ];

		keys.forEach(function(k) {
			var p = summarizeValues(groups[k]);
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, labels[k] || k),
				E('td', { 'class': 'td' }, ms(p.typical)),
				E('td', { 'class': 'td' }, ms(p.worst)),
				E('td', { 'class': 'td' }, pct(p.loss))
			]));
		});

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Route servers')),
			E('table', { 'class': 'table' }, rows)
		]);
	},

	renderHistory: function() {
		var h = this.history;

		if (!h || !h.buckets || !h.buckets.length)
			return E('p', {}, _('No history yet.'));

		var pts = h.buckets.map(function(b) {
			var net = possibleStat(b.internet);
			var dns = possibleStat(b.dns);

			return {
				t: h.start + b.i * h.step,
				internet: net ? net[0] : null,
				worst: net ? net[1] : null,
				dns: dns ? dns[0] : null,
				loss: (net && net[3]) ? net[2] / net[3] : null
			};
		});

		return chart(pts, [
			{ key: 'internet', label: _('Internet, typical'), color: '#1976d2' },
			{ key: 'dns', label: _('DNS, typical'), color: '#7b1fa2' },
			{ key: 'worst', label: _('Internet, worst'), color: '#90a4ae', dash: true, width: 1.2 }
		], h.start, h.now);
	},

	loadHistory: function(span, step) {
		var self = this;

		this.spanSec = span;
		this.stepSec = step;

		return this.callHistory(span, step).then(function(h) {
			self.history = h;
			self.lastHistory = Math.floor(Date.now() / 1000);

			if (self.nodes) {
				self.nodes.histchart.innerHTML = '';
				self.nodes.histchart.appendChild(self.renderHistory());
			}
		});
	},

	handleSave: function() {
		var self = this;
		var enabled = this.inputs.enabled.checked;
		var interval = parseInt(this.inputs.interval.value, 10);
		var days = parseInt(this.inputs.days.value, 10);
		var target = this.inputs.target.value;
		var custom = this.inputs.custom.value.trim();
		var dnsDomain = this.inputs.dnsDomain.value.trim();
		var dnsServer = this.inputs.dnsServer.value.trim();
		var routes = this.inputs.routes.checked;

		if (!(interval >= 2 && interval <= 300)) {
			ui.addNotification(null, E('p', _('Interval must be between 2 and 300 seconds.')), 'error');
			return Promise.resolve();
		}

		if (!(days >= 0 && days <= 31)) {
			ui.addNotification(null, E('p', _('History days must be between 0 and 31.')), 'error');
			return Promise.resolve();
		}

		if (target === 'custom' && (!/^[A-Za-z0-9.:-]+$/.test(custom) || custom.charAt(0) === '-')) {
			ui.addNotification(null, E('p', _('The custom target must be an IP address or host name.')), 'error');
			return Promise.resolve();
		}

		if (!/^[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}$/.test(dnsDomain)) {
			ui.addNotification(null, E('p', _('The DNS domain must be a name such as openwrt.org.')), 'error');
			return Promise.resolve();
		}

		if (dnsServer !== '' && !/^([0-9]{1,3}\.){3}[0-9]{1,3}(#[0-9]{1,5})?$/.test(dnsServer)) {
			ui.addNotification(null, E('p', _('The DNS server must be an IPv4 address, #port optional.')), 'error');
			return Promise.resolve();
		}

		uci.unload('netquality');

		return uci.load('netquality').then(function() {
			uci.set('netquality', 'netquality', 'enabled', enabled ? '1' : '0');
			uci.set('netquality', 'netquality', 'interval', String(interval));
			uci.set('netquality', 'netquality', 'history_days', String(days));
			uci.set('netquality', 'netquality', 'ping_target', target === 'custom' ? custom : target);
			uci.set('netquality', 'netquality', 'dns_domain', dnsDomain);
			uci.set('netquality', 'netquality', 'routes', routes ? '1' : '0');

			if (dnsServer === '')
				uci.unset('netquality', 'netquality', 'dns_server');
			else
				uci.set('netquality', 'netquality', 'dns_server', dnsServer);

			return uci.save();
		}).then(function() {
			return uci.apply();
		}).then(function() {
			ui.addNotification(null, E('p', _('Settings saved.')), 'info');
			self.status = null;
			return self.callStatus(0);
		}).then(function(st) {
			self.applyStatus(st, true);
			self.updateLive();
		}).catch(function(e) {
			ui.addNotification(null, E('p', _('Save failed: %s').format(e)), 'error');
		});
	},

	renderSettings: function() {
		var self = this;
		var get = function(o, def) { var v = uci.get('netquality', 'netquality', o); return (v != null) ? v : def; };

		var target = get('ping_target', '1.1.1.1');
		var presets = [ '1.1.1.1', '8.8.8.8', '9.9.9.9' ];
		var isPreset = presets.indexOf(target) >= 0;

		this.inputs = {};

		this.inputs.enabled = E('input', { type: 'checkbox', checked: (get('enabled', '0') === '1') ? 'checked' : null });
		this.inputs.interval = E('input', { type: 'number', min: 2, max: 300, value: get('interval', '5'), style: 'width:6em' });
		this.inputs.days = E('input', { type: 'number', min: 0, max: 31, value: get('history_days', '7'), style: 'width:6em' });
		this.inputs.target = E('select', {}, presets.map(function(p) {
			return E('option', { value: p, selected: (isPreset && target === p) ? 'selected' : null }, p);
		}).concat([
			E('option', { value: 'custom', selected: !isPreset ? 'selected' : null }, _('Custom…'))
		]));
		this.inputs.custom = E('input', { type: 'text', value: isPreset ? '' : target, placeholder: 'IP or host name', style: 'width:16em' });
		this.inputs.dnsDomain = E('input', { type: 'text', value: get('dns_domain', 'openwrt.org'), style: 'width:16em' });
		this.inputs.dnsServer = E('input', { type: 'text', value: get('dns_server', ''), placeholder: _('router resolver'), style: 'width:16em' });
		this.inputs.routes = E('input', { type: 'checkbox', checked: (get('routes', '1') === '1') ? 'checked' : null });

		var row = function(label, input, help) {
			return E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, label),
				E('div', { 'class': 'cbi-value-field' }, [ input, help ? E('div', { 'class': 'cbi-value-description' }, help) : '' ])
			]);
		};

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Settings')),
			row(_('Enabled'), this.inputs.enabled, _('When off, the probe keeps its last hour and stops measuring.')),
			row(_('Interval (seconds)'), this.inputs.interval, _('Between 2 and 300.')),
			row(_('Internet target'), this.inputs.target),
			row(_('Custom target'), this.inputs.custom, _('Used when the target above is "Custom…".')),
			row(_('DNS domain'), this.inputs.dnsDomain, _('The name looked up, e.g. openwrt.org.')),
			row(_('DNS server'), this.inputs.dnsServer, _('IPv4 address, #port optional. Empty: the router resolver from /etc/resolv.conf.')),
			row(_('Route servers'), this.inputs.routes, _('Ping a Vultr host in the UK, Europe and the US every minute.')),
			row(_('History days'), this.inputs.days, _('Minute history kept on flash, 0 to 31 days.')),
			E('div', { 'class': 'cbi-page-actions' }, [
				E('button', {
					'class': 'btn cbi-button cbi-button-save',
					'click': ui.createHandlerFn(this, this.handleSave)
				}, _('Save & Apply'))
			])
		]);
	},

	render: function() {
		var self = this;

		this.nodes = {};

		this.nodes.state = E('span', { 'class': 'label' }, '…');
		this.nodes.score = E('div', { 'class': 'nq-score' });
		this.nodes.probes = E('div');
		this.nodes.chart = E('div');
		this.nodes.histchart = E('div');
		this.nodes.dnstable = E('div');
		this.nodes.routestable = E('div');

		var spanButtons = [
			[ 21600, 60, _('6 hours') ],
			[ 86400, 300, _('24 hours') ],
			[ 604800, 3600, _('7 days') ]
		].map(function(b) {
			return E('button', {
				'class': 'btn cbi-button',
				'style': 'margin-right:6px',
				'click': ui.createHandlerFn(self, function() {
					return self.loadHistory(b[0], b[1]);
				})
			}, b[2]);
		});

		var page = E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('Network quality')),
			E('div', { 'class': 'cbi-map-descr' }, [
				_('Latency to the gateway, to the internet and to DNS, measured continuously.'),
				' ',
				this.nodes.state
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Status')),
				this.nodes.score,
				this.nodes.probes
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Latency, last hour')),
				this.nodes.chart
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('History')),
				E('div', { 'style': 'margin-bottom:8px' }, spanButtons),
				this.nodes.histchart
			]),
			E('div', { 'class': 'cbi-section' }, [
				this.nodes.dnstable,
				this.nodes.routestable
			]),
			this.renderSettings()
		]);

		this.nodes.histchart.appendChild(this.renderHistory());
		this.updateLive();

		poll.add(L.bind(function() {
			return this.refresh();
		}, this), 5);

		return page;
	},

	handleSaveApply: null,
	handleReset: null
});

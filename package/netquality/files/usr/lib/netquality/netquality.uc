#!/usr/bin/ucode
'use strict';

/*
 * netquality probe.
 *
 * Times a ping to the WAN gateway, one to an internet target and a DNS
 * lookup through the router's resolver every `interval` seconds, plus a
 * ping to each route target (`list route`, default UK, Europe, US) every
 * minute. Keeps the
 * last hour of samples in /tmp/netquality/state.json and a minute (and
 * quarter-hour) history in /root/netquality/.
 *
 * The model is the "Network quality" probe of the milkflint UI: same
 * settings, same sample and stat formats, so its page ports to LuCI
 * without changing what is measured. Deviations: the DNS targets are the
 * router's resolv.conf servers (no dnsmask/SmartDNS introspection), the
 * DNS time is dig's own "Query time", the gateway is pinged with busybox
 * ping, and `enabled` stops the measurements (the milkflint probe kept
 * probing).
 */

let fs = require('fs');
let uci = require('uci');

let STATE = '/tmp/netquality/state.json';
let DIR = '/tmp/netquality';
let HISTORY = '/root/netquality';
let HOUR = 3600;
let QUARTER = 900;
let DAY = 86400;

let ROUTE_EVERY = 60;
let RESOLVE_EVERY = 3600;
let RESOLVE_RETRY = 60;

let ROUTES = [
	{ key: 'uk', label: 'UK', host: 'lon-gb-ping.vultr.com' },
	{ key: 'eu', label: 'Europe', host: 'fra-de-ping.vultr.com' },
	{ key: 'us', label: 'US', host: 'nj-us-ping.vultr.com' }
];

let HOST_RE = /^[A-Za-z0-9.:-]+$/;
let KEY_RE = /^[A-Za-z0-9_-]+$/;
let LABEL_RE = /^[A-Za-z0-9 ._-]+$/;

function host_ok(h) {
	return type(h) == 'string' && length(h) > 0 && substr(h, 0, 1) != '-' && match(h, HOST_RE);
}

function slug(v) {
	let s = lc(v);
	s = replace(s, /[^a-z0-9_-]+/g, '-');
	s = replace(s, /^-+|-+$/g, '');
	return length(s) > 0 ? s : null;
}

/*
 * Targets of the route measurements, from `list route` in /etc/config/netquality.
 * Two forms: "Label=host" (key = slug of the label) and "key=Label=host" (the
 * key names the series in the history; changing it starts a new series). An
 * invalid, duplicate or empty list falls back to the three defaults.
 */
function routes_from(s) {
	let list = s.route;
	if (type(list) != 'array')
		list = list != null ? [list] : [];

	if (length(list) == 0)
		return ROUTES;

	let out = [], seen = {};
	for (let entry in list) {
		let parts = split(entry ?? '', '=');
		let key, label, host;

		if (length(parts) == 3) {
			key = parts[0];
			label = parts[1];
			host = parts[2];
		} else if (length(parts) == 2) {
			label = parts[0];
			host = parts[1];
			key = slug(label);
		} else {
			continue;
		}

		key = trim(key ?? '');
		label = trim(label ?? '');
		host = trim(host ?? '');

		if (!match(key, KEY_RE) || substr(key, 0, 1) == '-' ||
		    !match(label, LABEL_RE) || substr(label, 0, 1) == '-' ||
		    !host_ok(host) || seen[key] != null)
			continue;

		seen[key] = true;
		push(out, { key: key, label: label, host: host });
	}

	return length(out) > 0 ? out : ROUTES;
}

/*
 * State carried across restarts: the samples younger than an hour, and whether
 * the gateway answers. Declared before the functions: ucode has no hoisting, a
 * free variable is resolved when the function is compiled, so a `let` placed
 * after them stays a global lookup and the strict mode error ("access to
 * undeclared variable st") is raised at the first round.
 */
let st = {
	samples: [],
	gw_addr: null,
	gw_answers: null,
	route_at: 0,
	addrs: {},
	minute: null,
	minute_rounds: [],
	quarter: null,
	quarter_minutes: [],
	last_pruned: null,
	history_dir_ready: false,
	state_dir_ready: false
};

function settings() {
	let s = {};
	try {
		let c = uci.cursor();
		s = c.get_all('netquality', 'netquality') ?? {};
	} catch (e) {
		s = {};
	}

	let interval = int(s.interval ?? 5);
	if (!(interval >= 2 && interval <= 300))
		interval = 5;

	let days = int(s.history_days ?? 7);
	if (!(days >= 0 && days <= 31))
		days = 7;

	return {
		enabled: (s.enabled ?? '1') == '1',
		interval: interval,
		history_days: days,
		ping_target: s.ping_target ?? '1.1.1.1',
		dns_domain: s.dns_domain ?? 'openwrt.org',
		dns_cold: (s.dns_cold ?? '1') == '1',
		dns_server: s.dns_server,
		routes: (s.routes ?? '1') == '1' ? routes_from(s) : []
	};
}

function day_name(t) {
	/* UTC days: the history loop steps by 86400 s, so the file names and the loop must agree */
	let d = gmtime(t);
	return sprintf('%04d-%02d-%02d', d.year, d.mon, d.mday);
}

function r1(v) {
	if (v == null)
		return null;
	return int(v * 10 + 0.5) / 10;
}

let DOMAIN_RE = /^[A-Za-z0-9.-]+$/;
let V4_RE = /^([0-9]{1,3}\.){3}[0-9]{1,3}$/;

function domain_ok(d) {
	return type(d) == 'string' && length(d) > 0 && substr(d, 0, 1) != '-' && match(d, DOMAIN_RE);
}

/* One ping's round-trip time in ms, null when nothing answered. */
function ping(host, timeout) {
	if (!host_ok(host))
		return null;

	let p = fs.popen(sprintf('/bin/ping -c 1 -W %d %s', timeout, host));
	if (!p)
		return null;

	let out = p.read('all') ?? '';
	p.close();

	let m = match(out, /time=([0-9.]+) ?ms/);
	return m ? m[1] * 1 : null;
}

/* The IPv4 default gateway from /proc/net/route. */
function gateway() {
	let text = fs.readfile('/proc/net/route') ?? '';

	for (let line in split(text, '\n')) {
		let f = split(line, '\t');

		if (length(f) >= 8 && f[1] == '00000000' && f[7] == '00000000' && f[2] != '00000000') {
			let h = f[2];
			return sprintf('%d.%d.%d.%d',
				hex(substr(h, 6, 2)), hex(substr(h, 4, 2)),
				hex(substr(h, 2, 2)), hex(substr(h, 0, 2)));
		}
	}

	return null;
}

/*
 * The DNS servers devices' lookups go to: the router's resolv.conf, or the
 * dns_server setting (an address, #port optional).
 */
function dns_targets(s) {
	let out = [];

	if (type(s.dns_server) == 'string' && length(s.dns_server) > 0) {
		let parts = split(s.dns_server, '#');
		push(out, {
			key: s.dns_server,
			host: parts[0],
			port: length(parts) > 1 ? int(parts[1]) : null
		});
		return out;
	}

	let seen = {};
	let add = function(a) {
		if (!seen[a]) {
			seen[a] = true;
			push(out, { key: a, host: a, port: null });
		}
	};

	let conf = fs.readfile('/etc/resolv.conf') ?? '';
	for (let line in split(conf, '\n')) {
		let m = match(line, /^nameserver[ \t]+([0-9.]+)[ \t]*$/);
		if (m)
			add(m[1]);
	}

	if (length(out) == 0)
		add('127.0.0.1');

	return out;
}

/* Time to resolve `domain` at a server, in ms; null when there is no answer. */
function dns_time(domain, target) {
	if (!domain_ok(domain) || !host_ok(target.host))
		return null;

	let port = target.port && target.port > 0 && target.port < 65536
		? sprintf(' -p %d', target.port) : '';

	let p = fs.popen(sprintf('/usr/bin/dig +time=2 +tries=1 @%s%s %s A',
		target.host, port, domain));
	if (!p)
		return null;

	let out = p.read('all') ?? '';
	p.close();

	let m = match(out, /Query time: ([0-9]+) msec/);
	return m ? m[1] * 1 : null;
}

/* A host name's first IPv4 address through the router's resolver. */
function resolve(host) {
	if (!host_ok(host))
		return null;

	let p = fs.popen(sprintf('/usr/bin/dig +short +time=2 +tries=1 %s A', host));
	if (!p)
		return null;

	let out = p.read('all') ?? '';
	p.close();

	for (let line in split(out, '\n')) {
		let a = trim(line);
		if (match(a, V4_RE))
			return a;
	}

	return null;
}

/* A minute or quarter stat: [typical (median), worst, lost, rounds]. */
function minute_stat(values) {
	let got = [];

	for (let v in values)
		if (v != null)
			push(got, v);

	let rounds = length(values);
	let lost = rounds - length(got);

	if (length(got) == 0)
		return [null, null, lost, rounds];

	sort(got, (a, b) => a - b);

	return [
		r1(got[int((length(got) - 1) / 2)]),
		r1(got[length(got) - 1]),
		lost,
		rounds
	];
}

/* Minutes merged: median of the typicals, worst worst, losses and rounds added. */
function merge(stats) {
	let any = false, typ = [], worst = null, lost = 0, rounds = 0;

	for (let smp in stats) {
		if (smp == null)
			continue;

		any = true;

		if (smp[0] != null)
			push(typ, smp[0]);
		if (smp[1] != null && (worst == null || smp[1] > worst))
			worst = smp[1];

		lost += smp[2] ?? 0;
		rounds += smp[3] ?? 0;
	}

	if (!any)
		return null;

	sort(typ, (a, b) => a - b);

	return [
		length(typ) ? typ[int((length(typ) - 1) / 2)] : null,
		worst,
		lost,
		rounds
	];
}

/* A minute summarized from its rounds. */
function minute_line(t, rounds, routes, with_gateway) {
	let pick = function(name) {
		let v = [];
		for (let r in rounds)
			push(v, r[name] ?? null);
		return minute_stat(v);
	};

	let line = { t: t, internet: pick('internet'), dns: pick('dns') };

	if (with_gateway)
		line.gateway = pick('gateway');

	let pinged = [];
	for (let r in rounds)
		if (r.routes != null)
			push(pinged, r);

	if (length(pinged) > 0) {
		let by = {};
		for (let rt in routes) {
			let v = [];
			for (let r in pinged)
				push(v, r.routes[rt.key] ?? null);
			by[rt.key] = minute_stat(v);
		}
		line.routes = by;
	}

	let keys = [], groups = {};
	for (let r in rounds) {
		let ds = r.dns_servers;
		if (ds == null)
			continue;
		for (let k, v in ds) {
			if (!groups[k]) {
				groups[k] = [];
				push(keys, k);
			}
			push(groups[k], v);
		}
	}

	if (length(keys) > 0) {
		let by = {};
		for (let k in keys)
			by[k] = minute_stat(groups[k]);
		line.dns_servers = by;
	}

	return line;
}

/* The stat fields of several minute lines merged into one. */
function summary_line(t, minutes) {
	let pick = function(name) {
		let v = [];
		for (let m in minutes)
			push(v, m[name] ?? null);
		return merge(v);
	};

	let line = { t: t, internet: pick('internet'), dns: pick('dns') };
	let gw = pick('gateway');

	if (gw != null)
		line.gateway = gw;

	for (let name in ['routes', 'dns_servers']) {
		let keys = [], groups = {};
		for (let m in minutes) {
			let o = m[name];
			if (o == null)
				continue;
			for (let k, v in o) {
				if (!groups[k]) {
					groups[k] = [];
					push(keys, k);
				}
				push(groups[k], v);
			}
		}
		if (length(keys) > 0) {
			let by = {};
			for (let k in keys)
				by[k] = merge(groups[k]);
			line[name] = by;
		}
	}

	return line;
}

function append(name, line) {
	if (!st.history_dir_ready) {
		if (fs.stat(HISTORY) == null)
			fs.mkdir(HISTORY);
		st.history_dir_ready = fs.stat(HISTORY) != null;
	}

	let f = fs.open(sprintf('%s/%s', HISTORY, name), 'a');
	if (f) {
		f.write(sprintf('%J\n', line));
		f.close();
	}
}

function record_quarter(line) {
	let q = int(line.t / QUARTER) * QUARTER;

	if (st.quarter != null && st.quarter != q && length(st.quarter_minutes) > 0) {
		/* the minutes are the previous quarter's: stamp and file them as such */
		let summary = summary_line(st.quarter, st.quarter_minutes);
		append(sprintf('%s-15m.jsonl', day_name(st.quarter)), summary);
	}

	if (st.quarter != q) {
		st.quarter_minutes = [];
		st.quarter = q;
	}

	push(st.quarter_minutes, line);
}

function prune(t, days) {
	st.last_pruned = { day: day_name(t), days: days };

	let names = fs.lsdir(HISTORY) ?? [];
	let cutoff = days > 0 ? day_name(t - (days - 1) * DAY) : '';

	for (let name in names) {
		let m = match(name, /^([0-9]{4}-[0-9]{2}-[0-9]{2})(-15m)?\.jsonl$/);
		if (!m)
			continue;

		if (days <= 0 || m[1] < cutoff)
			fs.unlink(sprintf('%s/%s', HISTORY, name));
	}
}

function record_minute(t, s) {
	let line = minute_line(t, st.minute_rounds, s.routes, st.gw_answers == true);
	append(sprintf('%s.jsonl', day_name(t)), line);
	record_quarter(line);
}

function write_state(s, gw, targets) {
	let routes = [];
	for (let r in s.routes) {
		let c = st.addrs[r.host];
		push(routes, {
			key: r.key,
			label: r.label,
			host: r.host,
			addr: c != null ? c.addr : null
		});
	}

	let head = {
		interval: s.interval,
		targets: {
			gateway: gw,
			internet: s.ping_target,
			dns_server: length(targets) > 0 ? targets[0].key : null,
			dns_domain: s.dns_domain,
			/* the page's schema wants key/host/addr, as for the routes */
			dns_servers: map(targets, function(t) {
				return { key: t.key, host: t.host, addr: t.host };
			}),
			routes: routes
		},
		resolver: 'resolv',
		gateway_answers: gw != null ? st.gw_answers : null,
		samples: st.samples
	};

	if (!st.state_dir_ready) {
		if (fs.stat(DIR) == null)
			fs.mkdir(DIR);
		st.state_dir_ready = fs.stat(DIR) != null;
	}
	let tmp = STATE + '.tmp';
	if (fs.writefile(tmp, sprintf('%J', head)) != null)
		fs.rename(tmp, STATE);
}

function route_round(s) {
	let hosts = [];
	for (let r in s.routes) {
		let now = time();
		let c = st.addrs[r.host];

		if (c == null || now >= c.next || c.next - now > RESOLVE_EVERY) {
			let a = resolve(r.host);
			st.addrs[r.host] = {
				addr: a ?? (c != null ? c.addr : null),
				next: now + (a != null ? RESOLVE_EVERY : RESOLVE_RETRY)
			};
			c = st.addrs[r.host];
		}

		push(hosts, c.addr);
	}

	let got = {};
	for (let i, r in s.routes)
		got[r.key] = ping(hosts[i], 2);

	return got;
}

/*
 * A label never queried before, under the configured domain: no resolver can
 * answer it from a cache, so dig's "Query time" is the resolver's real round
 * trip (with dns_cold='0', the configured name itself is measured and a cache
 * hit shows 0 ms).
 */
function cold_name(base, t, i) {
	return sprintf('cold%x%x.%s', t, i, base);
}

function round(s) {
	let gw = gateway();

	if (gw != st.gw_addr) {
		st.gw_addr = gw;
		st.gw_answers = false;
	}

	let gw_ms = ping(gw, 1);
	let t = time();
	let internet = ping(s.ping_target, 2);

	let targets = dns_targets(s);
	let servers = {};
	let main = null;

	for (let i, tgt in targets) {
		let name = s.dns_cold ? cold_name(s.dns_domain, t, i) : s.dns_domain;
		let v = dns_time(name, tgt);
		servers[tgt.key] = v;
		if (i == 0)
			main = v;
	}

	let routes_val = null;
	if (length(s.routes) > 0 && t - st.route_at >= ROUTE_EVERY) {
		st.route_at = t;
		routes_val = route_round(s);
	}

	if (gw_ms != null)
		st.gw_answers = true;

	let sample = {
		t: t,
		gateway: gw_ms,
		internet: internet,
		dns_servers: servers,
		dns: main
	};

	if (routes_val != null)
		sample.routes = routes_val;

	push(st.samples, sample);

	let m = t - t % 60;
	if (st.minute != null && st.minute != m && s.history_days > 0)
		record_minute(st.minute, s);

	/* prune once a day, or when the setting changed: also with history_days = 0, where
	 * record_minute() never runs and the old files still have to go */
	let day = day_name(t);
	if (st.last_pruned == null || st.last_pruned.day != day || st.last_pruned.days != s.history_days)
		prune(t, s.history_days);

	if (st.minute != m)
		st.minute_rounds = [];

	st.minute = m;
	push(st.minute_rounds, sample);

	let keep = int(HOUR / s.interval);
	if (keep < 1)
		keep = 1;
	while (length(st.samples) > keep)
		shift(st.samples);

	write_state(s, gw, targets);
}

try {
	let old = json(fs.readfile(STATE) ?? '');

	if (type(old) == 'object') {
		let cutoff = time() - HOUR;

		if (type(old.samples) == 'array')
			for (let s in old.samples)
				if (type(s) == 'object' && (type(s.t) == 'int' || type(s.t) == 'double') && s.t > cutoff)
					push(st.samples, s);

		if (type(old.gateway_answers) == 'bool')
			st.gw_answers = old.gateway_answers;

		if (type(old.targets) == 'object' && type(old.targets.gateway) == 'string')
			st.gw_addr = old.targets.gateway;
	}
} catch (e) {
}

/*
 * The quarter in progress is only in memory. After a restart (respawn or boot)
 * it would start empty, and the -15m summary written at the next boundary
 * would cover only the time since the restart: the history plugin trusts a
 * -15m line to cover its whole quarter, so the earlier minutes of that quarter
 * would vanish from the 7-day view. Rebuild it from today's minute file.
 */
try {
	let q = int(time() / QUARTER) * QUARTER;
	let text = fs.readfile(sprintf('%s/%s.jsonl', HISTORY, day_name(q))) ?? '';

	for (let line in split(text, '\n')) {
		let l = trim(line);
		if (length(l) == 0)
			continue;
		try {
			let m = json(l);
			if (type(m) == 'object' && (type(m.t) == 'int' || type(m.t) == 'double') &&
			    m.t >= q && m.t < q + QUARTER)
				push(st.quarter_minutes, m);
		} catch (e) {
		}
	}

	if (length(st.quarter_minutes) > 0)
		st.quarter = q;
} catch (e) {
}

for (;;) {
	let s = settings();

	if (!s.enabled) {
		sleep(1000 * s.interval);
		continue;
	}

	let started = time();
	round(s);

	let took = time() - started;
	let wait = s.interval - took;
	if (wait < 1)
		wait = 1;

	sleep(1000 * wait);
}

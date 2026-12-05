#!/usr/bin/ucode
'use strict';

/*
 * rpcd ucode plugin: `netquality` ubus object, the probe's state and
 * history for the LuCI page.
 *
 *   netquality status  {"since": <epoch>}   -> { enabled, now, interval,
 *                                              targets, gateway_answers,
 *                                              samples }
 *   netquality history {"span": <s>, "step": <s>} -> { now, start, step,
 *                                              days, buckets }
 *
 * Same wire format as the milkflint UI's milkflint.netquality object.
 */

let fs = require('fs');
let uci = require('uci');

let STATE = '/tmp/netquality/state.json';
let HISTORY = '/root/netquality';
let QUARTER = 900;
let DAY = 86400;

function day_name(t) {
	/* UTC days: the history loop steps by 86400 s, so the file names and the loop must agree */
	let d = gmtime(t);
	return sprintf('%04d-%02d-%02d', d.year, d.mon, d.mday);
}

function read_state() {
	try {
		let st = json(fs.readfile(STATE) ?? '');
		return type(st) == 'object' ? st : null;
	} catch (e) {
		return null;
	}
}

function day_lines(name) {
	let text = fs.readfile(sprintf('%s/%s.jsonl', HISTORY, name)) ?? '';
	let out = [];

	for (let line in split(text, '\n')) {
		let l = trim(line);
		if (length(l) == 0)
			continue;
		try {
			let v = json(l);
			if (type(v) == 'object')
				push(out, v);
		} catch (e) {
		}
	}

	return out;
}

/* Minutes merged: median of the typicals, worst worst, losses and rounds added. */
function merge(stats) {
	let any = false, typ = [], worst = null, lost = 0, rounds = 0;

	for (let st in stats) {
		if (st == null)
			continue;

		any = true;

		if (st[0] != null)
			push(typ, st[0]);
		if (st[1] != null && (worst == null || st[1] > worst))
			worst = st[1];

		lost += st[2] ?? 0;
		rounds += st[3] ?? 0;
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

function bucket_make(i, lines) {
	let pick = function(name) {
		let v = [];
		for (let m in lines)
			push(v, m[name] ?? null);
		return merge(v);
	};

	let b = { i: i, internet: pick('internet'), dns: pick('dns') };
	let gw = pick('gateway');

	if (gw != null)
		b.gateway = gw;

	for (let name in ['routes', 'dns_servers']) {
		let keys = [], groups = {};
		for (let m in lines) {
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
			b[name] = by;
		}
	}

	return b;
}

function history(args) {
	let span = int(args.span ?? DAY);
	if (!(span >= 3600 && span <= 8 * DAY))
		span = DAY;

	let step = int(args.step ?? 120);
	if (!(step >= 60))
		step = 120;

	let now = time();
	let start = now - span;
	let quarters = step % QUARTER == 0;
	let groups = {};

	for (let day = start - start % DAY; day <= now; day += DAY) {
		let name = day_name(day);
		let lines = day_lines(quarters ? name + '-15m' : name);
		let covered = length(lines) > 0 ? lines[length(lines) - 1].t + QUARTER : day;

		if (quarters && (day + DAY < now ? day + DAY : now) > covered) {
			for (let m in day_lines(name))
				if (m.t >= covered)
					push(lines, m);
		}

		for (let m in lines) {
			let t = m.t;
			if (type(t) != 'int' && type(t) != 'double')
				continue;
			if (t < start)
				continue;
			let i = int((t - start) / step);
			if (!groups[i])
				groups[i] = [];
			push(groups[i], m);
		}
	}

	let idx = keys(groups);
	sort(idx, (a, b) => int(a) - int(b));

	let buckets = [];
	for (let i in idx)
		push(buckets, bucket_make(int(i), groups[i]));

	let days = 7;
	try {
		let c = uci.cursor();
		let v = int(c.get('netquality', 'netquality', 'history_days') ?? 7);
		if (v >= 0 && v <= 31)
			days = v;
	} catch (e) {
	}

	return { now: now, start: start, step: step, days: days, buckets: buckets };
}

function status(args) {
	let stored = read_state() ?? {};
	let since = int(args.since ?? 0);
	let samples = [];

	if (type(stored.samples) == 'array')
		for (let s in stored.samples)
			if (type(s) == 'object' && s.t != null && s.t > since)
				push(samples, s);

	let enabled = false;
	try {
		let c = uci.cursor();
		enabled = c.get('netquality', 'netquality', 'enabled') == '1';
	} catch (e) {
	}

	return {
		enabled: enabled,
		now: time(),
		interval: stored.interval ?? null,
		targets: stored.targets ?? null,
		gateway_answers: stored.gateway_answers ?? null,
		samples: samples
	};
}

return {
	netquality: {
		status: {
			args: { since: 0 },
			call: function(request) { return status(request.args ?? {}); }
		},
		history: {
			args: { span: 0, step: 0 },
			call: function(request) { return history(request.args ?? {}); }
		}
	}
};

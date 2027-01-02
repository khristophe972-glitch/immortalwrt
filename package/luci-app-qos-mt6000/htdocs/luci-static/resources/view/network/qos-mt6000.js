'use strict';
'require view';
'require form';
'require fs';
'require poll';

/*
 * GL-MT6000 QoS : formulaire de /etc/config/qos-mt6000.
 * Les validations ci-dessous reprennent celles de qos-mt6000.sh, qui reste
 * l'autorite : une valeur refusee ici l'est aussi par le script.
 */

var SCRIPT = '/usr/lib/qos-mt6000/qos-mt6000.sh';
var QOSMARK_SCRIPT = '/usr/lib/qosmark/qosmark.sh';

function escHtml(v) {
	return v.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

function validateRate(section_id, value) {
	if (value == null || value === '')
		return _('Required');

	if (value === 'unlimited' || /^[0-9]+(\.[0-9]+)?[kKmMgGtT]?bit$/.test(value))
		return true;

	return _('Use a rate with a unit, for example 850Mbit, or "unlimited".');
}

function validateRtt(section_id, value) {
	if (value == null || value === '')
		return _('Required');

	if (/^(datacentre|lan|metro|regional|internet|oceanic|satellite|interplanetary)$/.test(value) ||
	    /^[0-9]+(us|ms|s)$/.test(value))
		return true;

	return _('Use a duration such as 30ms, or a keyword such as regional.');
}

function validateRange(min, max, label) {
	return function(section_id, value) {
		if (value == null || value === '')
			return true;

		if (!/^-?[0-9]+$/.test(value) || +value < min || +value > max)
			return _('%s must be an integer from %d to %d.').format(label, min, max);

		return true;
	};
}

function validateMemlimit(section_id, value) {
	if (value == null || value === '')
		return true;

	return /^[0-9]+([kKmMgG][bB]?)?$/.test(value) ? true : _('Use a size such as 32Mb.');
}

function validIPv6(a) {
	if (a.length > 39 || !/^[0-9a-fA-F:]+$/.test(a) || a.indexOf(':') < 0 || a.indexOf(':::') >= 0)
		return false;

	var sides = a.split('::');
	if (sides.length > 2)
		return false;

	var groups = function(s) {
		if (s === '')
			return 0;
		var g = s.split(':');
		for (var i = 0; i < g.length; i++)
			if (!/^[0-9a-fA-F]{1,4}$/.test(g[i]))
				return -1;
		return g.length;
	};

	var l = groups(sides[0]);
	var r = sides.length === 2 ? groups(sides[1]) : 0;
	if (l < 0 || r < 0)
		return false;

	return sides.length === 2 ? (l + r) <= 7 : l === 8;
}

function validateDevice(section_id, value) {
	if (value == null || value === '')
		return _('Required');

	if (value === 'any')
		return true;

	if (/^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/.test(value))
		return true;

	var parts = value.split('/');

	if (value.indexOf(':') >= 0) {
		if (parts.length > 2)
			return _('Use an IPv6 address, an IPv6 prefix, a MAC address or "any".');

		if (!validIPv6(parts[0]))
			return _('Invalid IPv6 address.');

		if (parts.length === 2 && (!/^[0-9]+$/.test(parts[1]) || /^0[0-9]/.test(parts[1]) || +parts[1] > 128))
			return _('Use an IPv6 prefix length from 0 to 128.');

		return true;
	}

	if (parts.length > 2 || !/^([0-9]{1,3}\.){3}[0-9]{1,3}$/.test(parts[0]))
		return _('Use an IPv4 address, an IPv4 prefix, an IPv6 address, a MAC address or "any".');

	var oct = parts[0].split('.');
	for (var i = 0; i < oct.length; i++) {
		if (+oct[i] > 255 || /^0[0-9]/.test(oct[i]))
			return _('Invalid IPv4 address.');
	}

	if (parts.length === 2 && (!/^[0-9]+$/.test(parts[1]) || /^0[0-9]/.test(parts[1]) || +parts[1] > 32))
		return _('Use an IPv4 prefix length from 0 to 32.');

	return true;
}

function validatePorts(section_id, value) {
	if (value == null || value === '')
		return true;

	var m = /^([0-9]{1,5})(?:-([0-9]{1,5}))?$/.exec(value);
	if (!m || /^0/.test(m[1]) || (m[2] && /^0/.test(m[2])))
		return _('Use a port (1-65535) or a range such as 3478-3481.');

	var lo = +m[1], hi = m[2] ? +m[2] : lo;
	if (lo < 1 || hi > 65535)
		return _('Use a port (1-65535) or a range such as 3478-3481.');
	if (lo > hi)
		return _('The range start must not exceed its end.');

	return true;
}

function parseQueueSetups(text) {
	var out = [];
	(text || '').split(/\n/).forEach(function(line) {
		var p = line.split('|');
		if (!p[0] || !/^[A-Za-z0-9_-]+$/.test(p[0]))
			return;
		out.push({ name: p[0], desc: p[1] || '', path: p[2] || '' });
	});
	return out;
}

return view.extend({
	load: function() {
		return Promise.all([
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'chain' ]), ''),
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'status' ]), ''),
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'stats' ]), ''),
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'dscp' ]), ''),
			L.resolveDefault(fs.exec_direct(QOSMARK_SCRIPT, [ 'status' ]), ''),
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'system-status' ]), ''),
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'owner-status' ]), ''),
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'snapshot-status' ]), ''),
			fs.exec_direct(QOSMARK_SCRIPT, [ 'check' ]).catch(function(e) {
				return _('qosmark check failed: ') + ((e && e.message) || String(e));
			}),
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'queue-setups', 'list' ]), ''),
			L.resolveDefault(fs.exec_direct(SCRIPT, [ 'poc', 'status' ]), '')
		]);
	},

	render: function(data) {
		var chain = (data && data[0]) || '';
		var status = (data && data[1]) || '';
		var statsText = (data && data[2]) || '';
		var dscpText = (data && data[3]) || '';
		var qosmarkText = (data && data[4]) || '';
		var sysText = (data && data[5]) || '';
		var ownerText = (data && data[6]) || '';
		var snapText = (data && data[7]) || '';
		var qosmarkCheckText = (data && data[8]) || '';
		var qsText = (data && data[9]) || '';
		var pocText = (data && data[10]) || '';
		var pocActiveForForm = /^active=1$/m.test(pocText);
		var qsList = parseQueueSetups(qsText);
		var m, s, o;

		m = new form.Map('qos-mt6000', _('GL-MT6000 QoS'),
			_('Root cake_mq qdisc of the WAN port. Saving applies the configuration: the script validates ' +
			  'every value, replaces the root qdisc when it changed (tc qdisc replace) and writes the cake_mq tuning. ' +
			  'It is also applied again each time the trigger interface comes up.'));

		s = m.section(form.NamedSection, 'global', 'global');
		s.addremove = false;
		s.tab('qdisc', _('Root qdisc'));
		s.tab('tuning', _('cake_mq tuning'));
		s.tab('wifi', _('Wi-Fi'));
		s.tab('qosex', _('QoS-Ex'));
		s.tab('system', _('System'));
		s.tab('chain', _('Download chain'));
		s.tab('dscp', _('DSCP'));

		o = s.taboption('qdisc', form.Flag, 'enabled', _('Enable'),
			_('When off, the root qdisc is left untouched.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('qdisc', form.Value, 'device', _('Device'),
			_('Network device that carries the qdisc (the WAN port).'));
		o.datatype = 'netdevname';
		o.placeholder = 'eth1';
		o.default = 'eth1';
		o.rmempty = false;

		o = s.taboption('qdisc', form.Value, 'trigger_iface', _('Trigger interface'),
			_('The configuration is applied again when this interface comes up.'));
		o.datatype = 'uciname';
		o.placeholder = 'wan';
		o.default = 'wan';
		o.rmempty = false;

		o = s.taboption('qdisc', form.ListValue, 'qdisc', _('Qdisc'));
		o.value('cake_mq', _('cake_mq (one instance per queue)'));
		o.value('cake', _('cake (single instance)'));
		o.value('cake-wnd', _('cake_mq with the TCP window clamp (cake-wnd)'));
		o.default = 'cake-wnd';
		o.rmempty = false;

		o = s.taboption('qdisc', form.ListValue, 'queue_setup_script', _('Queue setup script'),
			_('Script de queue choisi par mt6000_QOS-script.sh (repertoires queue-setup et ' +
			  '/etc/qos-mt6000/queue-setup.d). Le script reste l\'autorite : un nom inconnu ou ' +
			  'invalide est refuse avant toute ecriture tc.'));
		if (!qsList.length)
			qsList = [ { name: 'cake_mq', desc: 'Root cake_mq/cake/cake-wnd (historique qos-mt6000)' } ];
		try {
			var sd = JSON.parse(statsText || '');
			var curQs = sd && sd.config && sd.config.queue_setup_script;
			if (curQs && /^[A-Za-z0-9_-]+$/.test(curQs) && !qsList.some(function(q) { return q.name === curQs; }))
				qsList.push({ name: curQs, desc: _('configured (not found in queue-setup directories)') });
		} catch (e) {}
		qsList.forEach(function(q) {
			o.value(q.name, q.desc ? (q.name + ' — ' + q.desc) : q.name);
		});
		o.default = 'cake_mq';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			if (value == null || value === '')
				return true;
			return /^[A-Za-z0-9_-]+$/.test(value) ? true :
				_('Use a queue setup script name (letters, digits, _ or -).');
		};

		o = s.taboption('qdisc', form.Value, 'ingress_bandwidth', _('Ingress bandwidth (cake_ingress)'),
			_('Bande du cake ingress pose sur l\'IFB dedie ifb4wan par le script cake_ingress. ' +
			  '"unlimited" ou une valeur avec unite, par exemple 950Mbit. Sans effet avec les autres scripts.'));
		o.placeholder = 'unlimited';
		o.default = 'unlimited';
		o.validate = validateRate;

		o = s.taboption('qdisc', form.ListValue, 'qdma_tx_dim', _('QDMA TX moderation'),
			_('Layout of QDMA\'s delay interrupt register: off keeps the in-tree one, on writes it as upstream. ' +
			  'No effect on a kernel without the parameter (999-2731).'));
		o.value('0', _('off (in-tree layout)'));
		o.value('1', _('on (as upstream)'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('qdisc', form.ListValue, 'rx_dim_per_ring', _('QDMA RX moderation'),
			_('Adaptive RX interrupt moderation: off keeps one setting for all RX rings, ' +
			  'on follows each RX ring\'s own traffic on its own delay register. ' +
			  'No effect on a kernel without the parameter (999-9940).'));
		o.value('0', _('off (one DIM for all RX rings)'));
		o.value('1', _('on (one DIM per RX ring)'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('qdisc', form.Value, 'bandwidth', _('Bandwidth'),
			_('Shaper rate with its unit, for example 850Mbit, or "unlimited".'));
		o.placeholder = '550Mbit';
		o.default = '550Mbit';
		o.rmempty = false;
		o.validate = validateRate;

		o = s.taboption('qdisc', form.ListValue, 'diffserv', _('Priority tins'));
		o.value('besteffort', _('besteffort (1 tin)'));
		o.value('precedence', _('precedence'));
		o.value('diffserv3', _('diffserv3 (3 tins)'));
		o.value('diffserv4', _('diffserv4 (4 tins)'));
		o.value('diffserv8', _('diffserv8 (8 tins)'));
		o.default = 'diffserv4';
		o.rmempty = false;

		o = s.taboption('qdisc', form.ListValue, 'flow_isolation', _('Flow isolation'));
		o.value('triple-isolate', 'triple-isolate');
		o.value('dual-srchost', 'dual-srchost');
		o.value('dual-dsthost', 'dual-dsthost');
		o.value('hosts', 'hosts');
		o.value('srchost', 'srchost');
		o.value('dsthost', 'dsthost');
		o.value('flows', 'flows');
		o.value('flowblind', 'flowblind');
		o.default = 'dual-srchost';
		o.rmempty = false;

		o = s.taboption('qdisc', form.Flag, 'nat', _('NAT lookup'),
			_('Look up the pre-NAT addresses in conntrack for flow isolation.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('qdisc', form.Flag, 'wash', _('Wash DSCP'),
			_('Clear the DSCP field of outgoing packets after classification.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('qdisc', form.ListValue, 'ecn_egress', _('ECN, outgoing'),
			_('Clear the two ECN bits of outgoing packets before the qdisc: cake then sees no ECN ' +
			  'and marks no CE on this direction. The DSCP is preserved. Uses the slow path.'));
		o.value('keep', _('Keep ECN (cake marks CE)'));
		o.value('clear', _('Clear the ECN bits'));
		o.default = 'keep';
		o.rmempty = false;

		o = s.taboption('qdisc', form.ListValue, 'ecn_ingress', _('ECN, incoming'),
			_('Clear the two ECN bits of incoming packets, so the LAN never sees the marks set ' +
			  'upstream. The DSCP is preserved. Uses the slow path.'));
		o.value('keep', _('Keep ECN'));
		o.value('clear', _('Clear the ECN bits'));
		o.default = 'keep';
		o.rmempty = false;

		o = s.taboption('qdisc', form.ListValue, 'ack_filter', _('ACK filter'));
		o.value('none', _('Off'));
		o.value('ack-filter', 'ack-filter');
		o.value('ack-filter-aggressive', 'ack-filter-aggressive');
		o.default = 'ack-filter';
		o.rmempty = false;

		o = s.taboption('qdisc', form.Flag, 'split_gso', _('Split GSO'),
			_('Split GSO super-packets so that each flow is shaped by real packets.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('qdisc', form.Value, 'rtt', _('RTT'),
			_('Round-trip time that the AQM assumes: a duration such as 30ms, or a keyword ' +
			  '(metro 10ms, regional 30ms, internet 100ms). It should cover the RTT of the flows ' +
			  'that must keep their full throughput.'));
		o.placeholder = '20ms';
		o.default = '20ms';
		o.rmempty = false;
		o.validate = validateRtt;

		o = s.taboption('qdisc', form.ListValue, 'link_type', _('Link layer'));
		o.value('noatm', _('Ethernet (noatm)'));
		o.value('ptm', _('PTM (VDSL2)'));
		o.value('atm', _('ATM'));
		o.default = 'noatm';
		o.rmempty = false;

		o = s.taboption('qdisc', form.Value, 'overhead', _('Overhead (bytes)'),
			_('Per-packet overhead added by the link layer.'));
		o.placeholder = '18';
		o.default = '18';
		o.rmempty = false;
		o.validate = validateRange(-64, 256, _('Overhead'));

		o = s.taboption('qdisc', form.Value, 'mpu', _('Minimum packet unit (bytes)'));
		o.placeholder = '64';
		o.default = '64';
		o.rmempty = false;
		o.validate = validateRange(0, 256, _('MPU'));

		o = s.taboption('qdisc', form.Value, 'memlimit', _('Memory limit'),
			_('Optional, for example 32Mb. Left empty, cake chooses.'));
		o.placeholder = '32Mb';
		o.optional = true;
		o.validate = validateMemlimit;

		o = s.taboption('tuning', form.Value, 'sync_time_ns', _('Sync time (ns)'),
			_('Interval between two synchronizations of the cake_mq instances. 1 to 1000000000.'));
		o.datatype = 'range(1,1000000000)';
		o.placeholder = '200000';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'active_window_ns', _('Activity window (ns)'),
			_('How long an instance still counts as active after its last packet.'));
		o.datatype = 'uinteger';
		o.placeholder = '1000000';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'active_release', _('Activity release'),
			_('Hysteresis of the activity count. Left empty, the kernel value is kept.'));
		o.datatype = 'uinteger';
		o.placeholder = '5';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'active_hold', _('Activity hold (sync periods)'),
			_('How many sync periods an instance stays active after its last packet. 0 keeps the upstream rule. ' +
			  'Bounded so that active_hold x sync_time_ns stays at or below 1000000000 ns.'));
		o.datatype = 'range(0,1000000000)';
		o.placeholder = '8';
		o.optional = true;

		o = s.taboption('tuning', form.ListValue, 'tin_share', _('Per-tin share'),
			_('Divide each tin threshold by the instances that recently served that tin.'));
		o.value('0', _('Off'));
		o.value('1', _('On'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('tuning', form.Value, 'tin_hold', _('Tin hold (sync periods)'),
			_('How many sync periods a tin stays active on an instance after its last packet.'));
		o.datatype = 'min(1)';
		o.placeholder = '8';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'tin_cap', _('Tin cap (%)'),
			_('With per-tin share, a limited tin never exceeds this share of its instance rate. 0 disables.'));
		o.datatype = 'range(0,100)';
		o.placeholder = '90';
		o.optional = true;

		o = s.taboption('tuning', form.ListValue, 'rebalance', _('Demand rebalance'),
			_('How a saturated instance gets more than its equal share. Off keeps the upstream equal split.'));
		o.value('0', _('Off'));
		o.value('1', _('v1: reserve the headroom of the light instances'));
		o.value('2', _('v2: never below the equal share'));
		o.default = '2';
		o.rmempty = false;

		o = s.taboption('tuning', form.Value, 'ewma_shift', _('Served rate smoothing shift'),
			_('Smoothing of the served rate, as a power of two. 1 to 8.'));
		o.datatype = 'range(1,8)';
		o.placeholder = '2';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'v1_headroom_shift', _('v1 headroom shift'),
			_('v1: smoothing of the headroom reserved by a light instance. 1 to 8.'));
		o.datatype = 'range(1,8)';
		o.placeholder = '2';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'v1_sat_shift', _('v1 saturation shift'),
			_('v1: how close to its cap an instance counts as saturated. 1 to 8.'));
		o.datatype = 'range(1,8)';
		o.placeholder = '3';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'v2_spare_pct', _('v2 spare (%)'),
			_('v2: share of the unused equal share handed to the saturated instances. 0 to 100.'));
		o.datatype = 'range(0,100)';
		o.placeholder = '50';
		o.optional = true;

		o = s.taboption('tuning', form.ListValue, 'flow_weight', _('Flow-weighted share'),
			_('Among the saturated instances, split the rate by the bulk flows each one carries ' +
			  'instead of equally. Only applies when demand rebalance is on.'));
		o.value('0', _('Off: equal share'));
		o.value('1', _('On: weighted by bulk flows'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('tuning', form.Value, 'wnd_min_bytes', _('Window clamp floor (bytes)'),
			_('Module parameter wnd_min_bytes (999-723, global to sch_cake): the TCP window clamp ' +
			  'never goes below this. Only acts with the window clamp on (cake-wnd).'));
		o.datatype = 'range(0,4294967295)';
		o.placeholder = '5792';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'wnd_hold_ms', _('Window clamp hold (ms)'),
			_('Module parameter wnd_hold_ms (999-723, global to sch_cake): how long a clamp flag ' +
			  'lasts after the last slow packet. Only acts with the window clamp on (cake-wnd).'));
		o.datatype = 'range(0,4294967295)';
		o.placeholder = '200';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'wake_slack_us', _('Shaper watchdog slack (us)'),
			_('Module parameter wake_slack_us (999-725, global to sch_cake): how late the shaper ' +
			  'watchdog may wake. 0 wakes on time.'));
		o.datatype = 'range(0,4294967295)';
		o.placeholder = '300';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'ecn_fail_count', _('ECN failure strikes'),
			_('Module parameter ecn_fail_count (999-729, global to sch_cake): COBALT count at ' +
			  'which a flow that ignores ECN marks is dropped instead. 0 always marks.'));
		o.datatype = 'range(0,4294967295)';
		o.placeholder = '8';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'l4s_ramp', _('L4S ramp (%)'),
			_('Module parameter l4s_ramp (999-729, global to sch_cake): where marking ECT(1) ' +
			  'packets CE starts, in percent of CAKE\'s target. 0 disables the ramp.'));
		o.datatype = 'range(0,4294967295)';
		o.placeholder = '100';
		o.optional = true;

		o = s.taboption('tuning', form.ListValue, 'mq_bulk_ahead', _('Bulk hold bypass'),
			_('Module parameter mq_bulk_ahead (999-735, global to sch_cake): cake_mq lets small ' +
			  'sparse Voice and Video packets pass a Bulk hold.'));
		o.value('0', _('Off'));
		o.value('1', _('On'));
		o.default = '1';
		o.rmempty = false;
		o = s.taboption('tuning', form.ListValue, 'rtt_track', _('RTT tracking'),
			_('Module parameter rtt_track (999-741, global to sch_cake): follow each TCP ' +
			  'connection\'s WAN and LAN round trips for rtt_conns/rtt_stats. An estimate ' +
			  'needs the flow redirected to ifb4eth1 (targeted mirred flows since 19/12).'));
		o.value('0', _('Off'));
		o.value('1', _('On'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('tuning', form.Value, 'rtt_wan', _('WAN devices for RTT tracking'),
			_('Module parameter rtt_wan (999-741, global to sch_cake): up to four WAN device names, ' +
			  'comma-separated (e.g. eth1). Required for rtt_interval and rwnd_clamp. Leaving it ' +
			  'empty does not clear it; set rtt_track off to stop tracking.'));
		o.placeholder = 'eth1';
		o.optional = true;
		o.validate = function(section_id, value) {
			if (!value || value.trim() === '')
				return true;
			if (value.length > 63 || !/^[A-Za-z0-9_.@-]+(,[A-Za-z0-9_.@-]+){0,3}$/.test(value))
				return _('Expected 1 to 4 interface names separated by commas');
			var names = value.split(',');
			for (var i = 0; i < names.length; i++) {
				if (names[i].length > 15 || names[i] === '.' || names[i] === '..')
					return _('Invalid interface name') + ': ' + names[i];
			}
			return true;
		};

		o = s.taboption('tuning', form.Value, 'rtt_interval', _('RTT-based COBALT interval (%)'),
			_('Module parameter rtt_interval (999-741, global to sch_cake): each TCP flow\'s ' +
			  'COBALT interval from its own round trip, as this percent of the loop plus the ' +
			  'target (0 off, up to 1000). Needs rtt_track and rtt_wan and a measured flow: after ' +
			  'the 19/12 catch-all removal only targeted mirred flows (redirected to ifb4eth1) ' +
			  'have an estimate.'));
		o.datatype = 'range(0,1000)';
		o.placeholder = '200';
		o.optional = true;

		o = s.taboption('tuning', form.Value, 'rwnd_clamp', _('Receive-window clamp (ms)'),
			_('Module parameter rwnd_clamp (999-741, global to sch_cake): the upload CAKE lowers ' +
			  'the receive window in the ACKs it sends back, from the download CAKE\'s measured ' +
			  'RTT and served rate, plus this standing queue allowance (0 off, 1 to 4 ms). ' +
			  'Requires rtt_track and rtt_wan; coexists with cake-wnd (both are armed live).'));
		o.datatype = 'range(0,4)';
		o.placeholder = '1';
		o.optional = true;

		/*
		 * Wi-Fi : reprise des reglages que rc.local portait (socle AQL,
		 * total radio, AQM, airtime_flags, data_tx_count) et du switch
		 * d'agregation VO (module mt76_connac_lib vo_aggr, 9999-fs).
		 * Le socle AQL s'applique a tous les phy, tous AC ; le vecteur par
		 * AC tenu par qdma-autorate sur phy1 reste a part (section QDMA).
		 */
		o = s.taboption('wifi', form.ListValue, 'wifi_aql', _('Queue limit (AQL)'),
			_('Airtime a device may have waiting in the Wi-Fi driver (AQL), per access category, ' +
			  'on every radio at once. Shorter keeps latency down when a device\'s Wi-Fi is slower ' +
			  'than the download. "mac80211" uses the kernel\'s own 5 000 / 12 000 µs.'));
		o.value('default', _('2 500 / 5 000 µs (socle)'));
		o.value('off', _('5 000 / 12 000 µs (mac80211\'s own)'));
		o.value('custom', _('Custom'));
		o.default = 'custom';
		o.rmempty = false;

		o = s.taboption('wifi', form.Value, 'wifi_aql_low', _('Low limit (µs)'),
			_('µs per device while the radio has more than its total below waiting: usually two or ' +
			  'more busy devices. 500 to 50 000.'));
		o.datatype = 'range(500,50000)';
		o.placeholder = '2000';
		o.optional = true;
		o.depends('wifi_aql', 'custom');

		o = s.taboption('wifi', form.Value, 'wifi_aql_high', _('High limit (µs)'),
			_('µs per device the rest of the time: with one busy device, nearly always. 500 to 50 000, ' +
			  'at least the low limit.'));
		o.datatype = 'range(500,50000)';
		o.placeholder = '4000';
		o.optional = true;
		o.depends('wifi_aql', 'custom');

		o = s.taboption('wifi', form.ListValue, 'wifi_aql_threshold', _('Radio\'s total'),
			_('Once this much airtime is waiting for all devices together, each is held to its low ' +
			  'limit, so several busy devices share this total rather than each keeping the high ' +
			  'limit waiting. Smaller keeps latency down when the Wi-Fi is full, at a little speed. ' +
			  'It never holds back a device on its own, and every radio takes it at once.'));
		o.value('auto', _('Automatic: 1.2 times the high limit (4 800 µs with 4 000)'));
		o.value('own', _('24 000 µs (mac80211\'s own, live default)'));
		o.value('custom', _('Custom'));
		o.default = 'own';
		o.rmempty = false;

		o = s.taboption('wifi', form.Value, 'wifi_aql_threshold_us', _('Custom total (µs)'),
			_('µs, from the high limit to 50 000.'));
		o.datatype = 'range(1,50000)';
		o.placeholder = '6000';
		o.optional = true;
		o.depends('wifi_aql_threshold', 'custom');

		o = s.taboption('wifi', form.ListValue, 'wifi_data_tx_count', _('Sends per frame'),
			_('How many times the driver sends a data frame before it gives up on it (mt76_connac_lib ' +
			  'data_tx_count, 1 to 31). Fewer: when the air is busy, a device\'s later frames wait ' +
			  'less behind one that keeps failing, and TCP resends what was given up. For a crowded ' +
			  'neighbourhood; 15 is stock and the live default (7 was validated on 19/12).'));
		o.value('15', _('15 sends (stock, live default)'));
		o.value('10', _('10 sends'));
		o.value('7', _('7 sends'));
		o.value('4', _('4 sends'));
		o.default = '15';
		o.rmempty = false;

		o = s.taboption('wifi', form.ListValue, 'wifi_vo_aggr', _('Voice queue aggregation'),
			_('Sends traffic marked as voice in groups of frames, as everything else is sent ' +
			  '(mt76_connac_lib vo_aggr, 9999-fs). Without it, a device that has just joined and gets ' +
			  'nothing else can stay at the lowest rate, and even a modest flow then takes the air ' +
			  'from everyone. Stock OpenWrt leaves it off: turn it off if a device starts dropping ' +
			  'out during calls.'));
		o.value('1', _('On (default)'));
		o.value('0', _('Off'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('wifi', form.Value, 'wifi_fq_limit', _('fq_limit (AQM)'),
			_('Debugfs aqm fq_limit (default 4096), applied to every radio. Leave empty to keep ' +
			  'the current value.'));
		o.datatype = 'range(0,4294967295)';
		o.placeholder = '4096';
		o.optional = true;

		o = s.taboption('wifi', form.Value, 'wifi_fq_memory_limit', _('fq_memory_limit (AQM, bytes)'),
			_('Debugfs aqm fq_memory_limit (default 33 554 432), applied to every radio.'));
		o.datatype = 'range(0,4294967295)';
		o.placeholder = '33554432';
		o.optional = true;

		o = s.taboption('wifi', form.Value, 'wifi_fq_quantum', _('fq_quantum (AQM)'),
			_('Debugfs aqm fq_quantum (kernel default 300 ; live 1500), applied to every radio.'));
		o.datatype = 'range(0,4294967295)';
		o.placeholder = '1500';
		o.optional = true;

		o = s.taboption('wifi', form.ListValue, 'wifi_airtime_flags', _('Airtime fairness'),
			_('Debugfs airtime_flags (0 off, 1 TX, 2 RX, 3 TX and RX), applied to every radio.'));
		o.value('3', _('TX and RX (3)'));
		o.value('1', _('TX only (1)'));
		o.value('2', _('RX only (2)'));
		o.value('0', _('Off (0)'));
		o.default = '3';
		o.rmempty = false;

		o = s.taboption('qosex', form.Flag, 'ownership_guard', _('Root qdisc ownership guard'),
			_('Ported from QoS-Ex: when on (1), start refuses to replace a root qdisc it did not ' +
			  'build (cake, cake_mq, hfsc, htb or another non-default kind) and stop only removes ' +
			  'its own root; when off (0), the previous behaviour replaces/deletes by kind.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('qosex', form.Flag, 'ownership_strict', _('Strict: unknown kinds are foreign'),
			_('When on (1), any root kind not listed in the default kinds and not owned by ' +
			  'qos-mt6000 is treated as foreign (refused by start, not removed by stop). When ' +
			  'off (0), only the protected kinds below are checked; other kinds are replaceable.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('qosex', form.Value, 'ownership_protected_kinds', _('Protected root kinds'),
			_('Space-separated tc qdisc kinds whose root is replaced/removed only when it carries ' +
			  'the qos-mt6000 owner marker (or STATE fingerprint). Default: cake cake_mq hfsc htb.'));
		o.default = 'cake cake_mq hfsc htb';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			if (value == null || value.trim() === '')
				return _('Use space-separated kind names such as cake cake_mq hfsc htb.');
			var parts = value.trim().split(/\s+/);
			for (var i = 0; i < parts.length; i++) {
				if (!/^[A-Za-z0-9_-]+$/.test(parts[i]))
					return _('Use space-separated kind names (letters, digits, _ and -).');
			}
			return true;
		};

		o = s.taboption('qosex', form.Value, 'ownership_default_kinds', _('Kernel default kinds (free)'),
			_('Space-separated tc qdisc kinds that are always replaceable without an owner marker ' +
			  '(kernel defaults). Default: none mq mqprio pfifo_fast fq_codel noqueue.'));
		o.default = 'none mq mqprio pfifo_fast fq_codel noqueue';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			if (value == null || value.trim() === '')
				return _('Use space-separated kind names such as none mq fq_codel.');
			var parts = value.trim().split(/\s+/);
			for (var i = 0; i < parts.length; i++) {
				if (!/^[A-Za-z0-9_-]+$/.test(parts[i]))
					return _('Use space-separated kind names (letters, digits, _ and -).');
			}
			return true;
		};

		o = s.taboption('qosex', form.DummyValue, '_owner', _('Root ownership (live)'),
			_('Read-only view (snapshot at page load): ownership_guard, owner marker ' +
			  '(/var/run/qos-mt6000.started), live root line and verdict ' +
			  '(nous / etranger / defaut / none).'));
		o.rawhtml = true;
		o.cfgvalue = function() {
			return '<pre style="overflow:auto">' +
				(ownerText && ownerText.trim() ? escHtml(ownerText) : _('No ownership view available.')) + '</pre>';
		};

		o = s.taboption('qosex', form.DummyValue, '_snapshot', _('Snapshot / undo (QoS-Ex undo)'),
			_('Targeted backup of qos-mt6000, qosmark and the firewall flow_offloading* keys ' +
			  'in /etc/qos-mt6000/backup. Read-only state below; use the "Backup configuration" ' +
			  'and "Restore last backup" buttons at the bottom of the page to write / restore. ' +
			  'Undo restores saved sections/options and removes options added since; empty or ' +
			  'unreadable backups are refused.'));
		o.rawhtml = true;
		o.cfgvalue = function() {
			return '<pre style="overflow:auto">' +
				(snapText && snapText.trim() ? escHtml(snapText) : _('No snapshot state available.')) + '</pre>';
		};

		o = s.taboption('qosex', form.DummyValue, '_nfcheck', _('Atomic nft transaction (qosmark check)'),
			_('Read-only dry-run of the qosmark ruleset: qosmark builds the whole table ' +
			  '(table + delete table + table { ... }) and sends it in one nft -f transaction ' +
			  'with a prior validation. Editing/writing the rules is done in the "DSCP priorities ' +
			  '(qosmark)" section below.'));
		o.rawhtml = true;
		o.cfgvalue = function() {
			return '<pre style="overflow:auto">' +
				(qosmarkCheckText && qosmarkCheckText.trim() ? escHtml(qosmarkCheckText) : _('No qosmark check output available.')) + '</pre>';
		};

		o = s.taboption('system', form.Value, 'sys_ifb_xps', _('IFB TX XPS masks'),
			_('Hex CPU masks applied in turn to the TX queues of ifb4eth1 (tx-0, tx-1, ...), ' +
			  'separated by commas. Empty: default 1,2,4,8.'));
		o.datatype = 'string';
		o.default = '1,2,4,8';
		o.optional = true;
		o.rmempty = true;
		o.validate = function(section_id, value) {
			if (value == null || value.trim() === '')
				return true;
			var parts = value.trim().split(',');
			for (var i = 0; i < parts.length; i++) {
				if (!/^[0-9a-fA-F]{1,2}$/.test(parts[i]) || parseInt(parts[i], 16) < 1 || parseInt(parts[i], 16) > 15)
					return _('Use hex masks between 1 and f, separated by commas.');
			}
			return true;
		};

		o = s.taboption('system', form.Value, 'sys_ifb_queues', _('IFB TX queues (expected)'),
			_('Number of TX queues ifb4eth1 should have (1-16). Checked against the live ' +
			  'interface; changing it requires recreating ifb4eth1, which is not done automatically.'));
		o.datatype = 'range(1,16)';
		o.default = '16';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('system', form.Value, 'sys_rps', _('RPS mask (RX queues)'),
			_('Value written to rps_cpus of every RX queue of eth0, eth1, phy0-ap0 and phy1-ap0 ' +
			  '(hex, 0 = RPS off). Empty: default 0.'));
		o.datatype = 'string';
		o.default = '0';
		o.optional = true;
		o.rmempty = true;
		o.validate = function(section_id, value) {
			if (value == null || value === '')
				return true;
			if (value !== value.trim())
				return _('No leading or trailing spaces.');
			if (!/^[0-9a-fA-F]{1,2}$/.test(value) || parseInt(value, 16) > 15)
				return _('Use a hex mask between 0 and f.');
			return true;
		};

		o = s.taboption('system', form.TextValue, 'sys_irq_affinity', _('IRQ affinity (irq:mask)'),
			_('Space-separated irq:mask pairs written to /proc/irq/<irq>/smp_affinity (hex CPU ' +
			  'bitmask: 1=CPU0, 2=CPU1, 4=CPU2, 8=CPU3, 6=CPU1+CPU2). Example: ' +
			  '119:2 120:4 121:4 122:8 123:8 128:1 137:6. Empty: default pins.'));
		o.rows = 2;
		o.monospace = true;
		o.default = '119:2 120:4 121:4 122:8 123:8 128:1 137:6';
		o.optional = true;
		o.rmempty = true;
		o.validate = function(section_id, value) {
			if (value == null || value.trim() === '')
				return true;
			var parts = value.trim().split(/\s+/);
			for (var i = 0; i < parts.length; i++) {
				var m = /^([0-9]{1,4}):([0-9a-fA-F]{1,2})$/.exec(parts[i]);
				if (!m || +m[1] < 1 || +m[1] > 4095 || parseInt(m[2], 16) < 1 || parseInt(m[2], 16) > 15)
					return _('Use irq:mask pairs such as 119:2 (mask between 1 and f).');
			}
			return true;
		};

		o = s.taboption('system', form.Value, 'sys_napi_phy0', _('napi/phy0-0 CPUs'),
			_('Comma separated CPUs (0-3) assigned round-robin to the napi/phy0-0 threads. ' +
			  'Empty: default 0,2,3.'));
		o.default = '0,2,3';
		o.optional = true;
		o.rmempty = true;
		o.validate = function(section_id, value) {
			if (value == null || value === '')
				return true;
			if (value !== value.trim())
				return _('No leading or trailing spaces.');
			return /^[0-3](,[0-3])*$/.test(value) ? true : _('Use CPUs 0-3 separated by commas.');
		};

		o = s.taboption('system', form.Value, 'sys_napi_mtketh', _('napi/mtk_eth-0 CPUs'),
			_('CPU set (cpuset, e.g. 0-3 or 0,1) for the napi/mtk_eth-0 threads. Empty: default 0-3.'));
		o.default = '0-3';
		o.optional = true;
		o.rmempty = true;
		o.validate = function(section_id, value) {
			if (value == null || value === '')
				return true;
			if (value !== value.trim())
				return _('No leading or trailing spaces.');
			return /^[0-3](-[0-3])?(,[0-3](-[0-3])?)*$/.test(value) ? true : _('Use a cpuset such as 0-3 or 0,1.');
		};

		o = s.taboption('system', form.Value, 'sys_mt76_tx_cpu', _('mt76-tx CPU'),
			_('CPU (0-3) for the mt76-tx threads. Empty: default 1.'));
		o.datatype = 'range(0,3)';
		o.default = '1';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('system', form.Value, 'sys_rss_hash', _('RSS hash type'),
			_('MTK RSS hash type written to mtk_rss/hash_type as "<ipv4> <ipv6>" (0-7 each), ' +
			  'e.g. 3 6. Also reapplied by the ifup hotplug. Empty: default 3 6.'));
		o.default = '3 6';
		o.optional = true;
		o.rmempty = true;
		o.validate = function(section_id, value) {
			if (value == null || value === '')
				return true;
			if (value !== value.trim())
				return _('No leading or trailing spaces.');
			return /^[0-7]\x20[0-7]$/.test(value) ? true : _('Use two values 0-7 separated by a space.');
		};

		o = s.taboption('system', form.ListValue, 'sys_egress_qm', _('eth1 egress queue steering'),
			_('tc filter egress pref 100 skbedit queue_mapping on eth1: 0 off, or TX queue 8-15 ' +
			  '(12 = parent 8001:d). Empty: default 12.'));
		o.value('0', _('Off'));
		for (var qm = 8; qm <= 15; qm++)
			o.value(String(qm), _('TX queue %d').format(qm));
		o.default = '12';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('system', form.DummyValue, '_sys', _('System tuning (live)'),
			_('Read-only view (snapshot taken when the page was loaded): live RSS hash, RPS, ' +
			  'IRQ affinities, NAPI/mt76-tx CPU sets, ifb4eth1 queue count/XPS and egress ' +
			  'queue_mapping.'));
		o.rawhtml = true;
		o.cfgvalue = function() {
			return '<pre style="overflow:auto">' +
				(sysText && sysText.trim() ? escHtml(sysText) : _('No system view available.')) + '</pre>';
		};

		o = s.taboption('chain', form.DummyValue, '_chain', _('Download chain'),
			_('Stages of the download path: the ifb4eth1 and its mirred (rc.local), the QDMA cap and the ' +
			  'LAN queues (qdma-autorate). Read-only: this service does not own them.'));
		o.rawhtml = true;
		o.cfgvalue = function() {
			return '<pre style="overflow:auto">' +
				(chain && chain.trim() ? escHtml(chain) : _('No chain available.')) + '</pre>';
		};

		o = s.taboption('dscp', form.Flag, 'dscp_learn', _('Learn the DSCP per direction (953)'),
			_('Kernel parameter nf_conntrack dscp_learn: keep, for each direction of a ' +
			  'connection, the DSCP its packets last left the router with. Required for the ' +
			  'two restores below. Applied when saved.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('dscp', form.Flag, 'dscp_restore', _('Restore the DSCP in sch_cake (999-733)'),
			_('Kernel parameter sch_cake dscp_restore: a packet redirected from an ingress ' +
			  'device and washed by CAKE gets the DSCP the connection\'s other direction left ' +
			  'with (0 if never learned). Only acts on a CAKE with wash on. Applied when saved.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('dscp', form.Flag, 'dscp_restore_nf', _('Restore the reply DSCP in netfilter (999-736)'),
			_('Kernel parameter nf_conntrack dscp_restore_nf: on reply packets, put back the ' +
			  'DSCP the LAN original direction left with (slow path and software flowtable ' +
			  'fast path; replies of port-forward/hairpin flows and hardware-offloaded or ' +
			  'bridged flows are left alone). Needs dscp_learn. Absent if the kernel does ' +
			  'not carry 999-736; a missing parameter is ignored. Applied when saved.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('dscp', form.DummyValue, '_dscp', _('DSCP marking and flowtable gate'),
			_('Read-only view: the qosmark rules (DSCP EF and ct mark bit), the fw4 flowtable gate ' +
			  'options, the live flow add @ft rules and the DSCP kernel parameters with their ' +
			  'UCI value (live is what sysfs shows, Y/N or 1/0; UCI is 0/1 or -). Snapshot ' +
			  'taken when the page was loaded.'));
		o.rawhtml = true;
		o.cfgvalue = function() {
			return '<pre style="overflow:auto">' +
				(dscpText && dscpText.trim() ? escHtml(dscpText) : _('No DSCP view available.')) + '</pre>';
		};

		var m3 = new form.Map('firewall', _('Flowtable gate (fw4)'),
			_('Options of /etc/config/firewall used by fw4 to decide which flows enter the ' +
			  'flowtable (ft). Saved with Save & Apply: the firewall service reloads and ' +
			  'regenerates the flow add @ft rules. Baseline chosen regime is software offloading ' +
			  '(SFO, Hardware offloading 0): both the flowtable fast path and the slow path traverse ' +
			  'cake_mq; the gate selects the slow netfilter path (where qosmark runs; 999-736 DSCP ' +
			  'restore runs there and also on the software flowtable fast path) rather than removing ' +
			  'traffic from cake_mq, so flows kept out by ct mark (qosmark protect=1) cost the full ' +
			  'netfilter path, even for bulk CS0. When the PPE Wi-Fi XDP PoC is enabled, the WAN ' +
			  'regime is HFO (Hardware offloading must stay on) with the XDP handoff; the gate still ' +
			  'decides which flows enter the PPE flowtable. Turning Hardware offloading off while ' +
			  'the PoC is active is refused here: use the PoC Disable button first.'));
		var s3 = m3.section(form.TypedSection, 'defaults', _('Defaults'),
			_('Flow offloading options of the anonymous defaults section of /etc/config/firewall.'));
		s3.anonymous = true;
		s3.addremove = false;

		o = s3.option(form.Flag, 'flow_offloading', _('Flow offloading'),
			_('Master switch: add eligible flows to the flowtable. Saved as 1 or 0 so that an ' +
			  'uncheck never deletes the option. Required on for the PPE Wi-Fi XDP PoC.'));
		o.default = '0';
		o.rmempty = false;

		o = s3.option(form.Flag, 'flow_offloading_hw', _('Hardware offloading'),
			_('Off (0) is the baseline SFO regime: software flowtable only. On hands flows to the ' +
			  'PPE (which bypasses cake_mq); with the PPE Wi-Fi XDP PoC enabled, flows are delivered ' +
			  'to Wi-Fi through the XDP handoff, so Hardware offloading must stay on (1) while the ' +
			  'PoC is active. To return to SFO use the PoC Disable button.'));
		o.default = '0';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			if (pocActiveForForm && (value === '0' || value === 0 || value === false))
				return _('The PPE Wi-Fi XDP PoC is active: keep Hardware offloading on (1), or use the PoC Disable button to return to SFO.');
			return true;
		};

		o = s3.option(form.Flag, 'bridge_flow_offloading', _('Bridge flow offloading'),
			_('Software flowtable for bridged LAN traffic (bridge fw4 flowtable). Must follow ' +
			  'the WAN setting: keep on (1) = SFO on both.'));
		o.default = '1';
		o.rmempty = false;

		o = s3.option(form.Flag, 'bridge_flow_offloading_hw', _('Bridge hardware offloading'),
			_('Must follow the WAN setting: keep off (0) = SFO on both. On would ask for hardware ' +
			  'offload on the bridge flowtable (flags offload on fb); keep it 0 so the bridge ' +
			  'follows the WAN SFO regime. stats reports a problem if it is 1.'));
		o.default = '0';
		o.rmempty = false;

		o = s3.option(form.Flag, 'flow_offloading_bulk', _('Bulk flows only'),
			_('Only add flows whose per-direction byte count and average packet size exceed the ' +
			  'thresholds below.'));
		o.default = '0';
		o.rmempty = false;

		o = s3.option(form.Value, 'flow_offloading_bulk_bytes', _('Bulk minimum bytes'),
			_('Bytes (in the original or reply direction) a flow must exceed to enter the flowtable ' +
			  'when "Bulk flows only" is on. Default 262144.'));
		o.datatype = 'uinteger';
		o.placeholder = '262144';
		o.optional = true;

		o = s3.option(form.Value, 'flow_offloading_bulk_avgpkt', _('Bulk minimum average packet size'),
			_('Average packet size a flow must exceed (same direction). Default 700.'));
		o.datatype = 'uinteger';
		o.placeholder = '700';
		o.optional = true;

		o = s3.option(form.Flag, 'flow_offloading_dscp0', _('DSCP 0 only'),
			_('Only add flows whose packets carry DSCP CS0 (0). Alone this does not protect a ' +
			  'flow: the reply direction may arrive with another DSCP.'));
		o.default = '0';
		o.rmempty = false;

		o = s3.option(form.Value, 'flow_offloading_ctmark', _('Conntrack mark mask'),
			_('Integer mask: a flow is added only when ct mark & MASK == 0. 0 disables the test; ' +
			  '1 (0x01) excludes the flows marked by qosmark.'));
		o.datatype = 'uinteger';
		o.placeholder = '1';
		o.optional = true;

		var m4 = new form.Map('qosmark', _('DSCP priorities (qosmark)'),
			_('Mark forwarded flows with a DSCP (nft table inet qosmark, forward hook priority -150) ' +
			  'and optionally keep them out of the flowtable (ct mark |= 0x01). Saving reloads the ' +
			  'qosmark service. Rules are evaluated in order: the last matching rule sets the DSCP; ' +
			  'the protection bit is additive.'));
		var g4 = m4.section(form.NamedSection, 'global', 'global', _('Marking'));
		g4.addremove = false;

		o = g4.option(form.Flag, 'enabled', _('Enable marking'),
			_('When off, the qosmark table is removed: no DSCP change and no ct mark.'));
		o.default = '1';
		o.rmempty = false;

		o = g4.option(form.DummyValue, '_status', _('Rules and live table'),
			_('Snapshot taken when the page was loaded: the UCI rules and the live inet qosmark table.'));
		o.rawhtml = true;
		o.cfgvalue = function() {
			return '<pre style="overflow:auto">' +
				(qosmarkText && qosmarkText.trim() ? escHtml(qosmarkText) : _('No qosmark view available.')) + '</pre>';
		};

		var s4 = m4.section(form.GridSection, 'rule', _('Rules'),
			_('Without protocol or ports an IP rule marks both directions (source and destination). ' +
			  'With protocol/ports, or with a MAC device, only the outgoing direction is marked: ' +
			  'ports are the service destination ports. Replies are only restored to that DSCP when ' +
			  'dscp_learn and dscp_restore_nf are enabled (DSCP tab of the main page); otherwise ' +
			  'they keep the DSCP received from the WAN.'));
		s4.anonymous = true;
		s4.addremove = true;

		o = s4.option(form.Flag, 'enabled', _('Enabled'));
		o.default = '1';
		o.rmempty = false;

		o = s4.option(form.Value, 'name', _('Name'),
			_('Label only (display).'));
		o.optional = true;

		o = s4.option(form.Value, 'device', _('Device'),
			_('IPv4, IPv4 prefix, IPv6, IPv6 prefix, MAC address or "any".'));
		o.rmempty = false;
		o.validate = validateDevice;

		o = s4.option(form.ListValue, 'protocol', _('Protocol'));
		o.value('any', _('any'));
		o.value('tcp', _('tcp'));
		o.value('udp', _('udp'));
		o.default = 'any';
		o.rmempty = false;

		o = s4.option(form.Value, 'ports', _('Destination ports'),
			_('Optional: one port or a range, for example 3074 or 3478-3481.'));
		o.optional = true;
		o.validate = validatePorts;
		o.placeholder = _('any');

		o = s4.option(form.ListValue, 'priority', _('Priority'));
		o.value('normal', _('Normal (CS0, DSCP 0)'));
		o.value('bulk', _('Bulk (CS1, DSCP 8)'));
		o.value('gaming', _('Gaming (CS4, DSCP 32)'));
		o.value('video', _('Video (AF41, DSCP 34)'));
		o.value('voice', _('Voice (EF, DSCP 46)'));
		o.rmempty = false;

		o = s4.option(form.Flag, 'protect', _('Keep out of flowtable'),
			_('Adds ct mark |= 0x01: the fw4 flowtable gate (ctmark mask 1) keeps the flow on the ' +
			  'slow path in both directions (qosmark and netfilter hooks; 999-736 DSCP restore ' +
			  'runs there and also on the flowtable fast path). ' +
			  'In SFO this does not change whether cake_mq sees the flow, only exposes it to ' +
			  'those hooks at a CPU cost; the qosmark base rules keep .230/.231 on the slow path.'));
		o.default = '1';
		o.rmempty = false;

		var m2 = new form.Map('qdma-autorate', _('QDMA offload (qdma-autorate)'),
			_('Hardware cap of the LAN queues (kmod-qdma-rl) and the Wi-Fi AQL loop. Every value is ' +
			  'checked again by the service before it reaches the hardware.'));
		var s2 = m2.section(form.NamedSection, 'main', 'qdma-autorate');
		s2.addremove = false;

		o = s2.option(form.Flag, 'enabled', _('Enabled'),
			_('Run at boot. The service itself must be enabled too (it is, unless you disabled it).'));
		o.default = '1';
		o.rmempty = true;

		o = s2.option(form.ListValue, 'target', _('Direction'),
			_('wired drives the QDMA cap, wifi the AQL limiter, both run on their own hardware path.'));
		o.value('wired', _('Wired only'));
		o.value('wifi', _('Wi-Fi only'));
		o.value('wired wifi', _('Wired and Wi-Fi'));
		o.default = 'wired';
		o.rmempty = false;

		o = s2.option(form.Value, 'wan_rate', _('WAN hardware cap (Mbit/s)'),
			_('Cap of QDMA TX queue 1 (WAN/GMAC1) by the qdma_rl module: the only hardware pacing ' +
			  'of the forwarded upload. 0 = no cap (rate 0 written), 850 = the chosen cap. ' +
			  'Persists across reboot; values outside 0-10000 are treated as 0 by the service.'));
		o.datatype = 'range(0,10000)';
		o.placeholder = '0';
		o.optional = true;

		o = s2.option(form.ListValue, 'mode', _('QDMA mode'),
			_('What the rate means: per queue, or shared by the queues of one scheduler.'));
		o.value('queue', _('queue: each queue gets its own cap (the aggregate is N times it)'));
		o.value('scheduler', _('scheduler: the queues share one cap (the aggregate is the rate)'));
		o.default = 'scheduler';
		o.rmempty = false;

		o = s2.option(form.Value, 'queues', _('LAN queues'),
			_('QDMA TX queues of the LAN ports, comma separated (DSA p0-p3, p5 = 3,4,5,6,8).'));
		o.datatype = 'string';
		o.placeholder = '3,4,5,6,8';
		o.validate = function(section_id, value) {
			if (value == null || value === '')
				return _('Required');
			return /^[0-9]+(,[0-9]+)*$/.test(value) ? true
				: _('Use a comma separated list such as 3,4,5,6,8.');
		};
		o.rmempty = false;

		o = s2.option(form.Value, 'weight', _('WFQ weight'),
			_('Weight of the listed queues, 0 to 15, shared by the queues of one scheduler when ' +
			  'they contend. It arbitrates between queues, never between flows. Leave empty to ' +
			  'keep the driver value (1 for a slow port, 10 for a gigabit one).'));
		o.datatype = 'range(0,15)';
		o.optional = true;
		o.placeholder = _('empty: driver value');

		o = s2.option(form.Value, 'watchdog_ms', _('Watchdog (ms)'),
			_('The module restores the original registers when the controller stops writing for ' +
			  'this long. A rate set once by hand is reverted after it.'));
		o.datatype = 'range(1,60000)';
		o.placeholder = '2000';

		o = s2.option(form.Value, 'lan_dev', _('LAN device'),
			_('Device carrying the LAN behind the switch (eth0).'));
		o.datatype = 'string';

		o = s2.option(form.Value, 'wan', _('WAN interface'),
			_('Logical interface whose ifup restarts the service.'));
		o.datatype = 'string';

		o = s2.option(form.Value, 'wifi_phy', _('Wi-Fi phy'),
			_('Radio whose per-station queue depth the loop reads and whose AQL limits it writes, ' +
			  'by mac80211 name: phy0 is the 2.4 GHz radio, phy1 the 5 GHz one here. Only one radio ' +
			  'is driven at a time, and the name is used as given: a wrong one makes every write ' +
			  'fail silently and the loop runs idle. The names are the directories under ' +
			  '/sys/kernel/debug/ieee80211/.'));
		o.datatype = 'string';
		o.placeholder = 'phy1';

		o = s2.option(form.Value, 'wifi_target_us', _('Wi-Fi queue target (us)'),
			_('Airtime, in microseconds, queued for a station above which the loop lowers the AQL ' +
			  'limits; under half of it, it raises them again. Measured per station in .../stations/' +
			  '<mac>/aql, so it is a real queue depth, not an estimate.'));
		o.datatype = 'range(100,60000)';
		o.placeholder = '2000';

		o = s2.option(form.Value, 'wifi_tick', _('Wi-Fi tick (s)'),
			_('Seconds between two corrections: each tick reads the queue depth per station, compares ' +
			  'it with the target below and moves the AQL limits by 10 % (down when above the target, ' +
			  'up when below half of it, hold in between). A shorter tick reacts faster but re-reads ' +
			  'debugfs more often; a longer one lets a latency rise last several seconds. All it sets ' +
			  'is the rate: the step is fixed and the bounds come from the aql_txq_limit rc.local ' +
			  'poses. logread -e qdma-autorate shows depth=…us limits=…/… action=inc|dec|hold.'));
		o.datatype = 'range(1,60)';
		o.placeholder = '1';

		o = s2.option(form.Value, 'wifi_ac_scale', _('AQL scale per AC (%)'),
			_('Adaptive AQL loop (wifi_ac_limits empty): four percentages VO,VI,BE,BK "base x scale", ' +
			  'e.g. 50,75,100,100 (100 everywhere = no change). Empty = default 100 each. ' +
			  'Each value is clamped to 400 by the loop; invalid values fall back to 100.'));
		o.placeholder = '50,75,100,100';
		o.optional = true;
		o.validate = function(section_id, value) {
			if (value == null || value === '')
				return true;
			var parts = value.split(',');
			if (parts.length !== 4)
				return _('Use four percentages separated by commas, e.g. 50,75,100,100.');
			for (var i = 0; i < parts.length; i++) {
				if (!/^[0-9]+$/.test(parts[i]) || +parts[i] < 1 || +parts[i] > 400)
					return _('Each scale must be an integer between 1 and 400 (0 would stop the AQL loop).');
			}
			return true;
		};

		o = s2.option(form.TextValue, 'wifi_ac_limits', _('AQL vector per AC (phy1, qdma-autorate)'),
			_('Explicit AQL limits per access category, low/high pairs in VO,VI,BE,BK order, for ' +
			  'example 1250/2500,1875/3750,2500/5000,2500/5000. When set, qdma-autorate holds ' +
			  'exactly these values on wifi_phy (its own tick); empty falls back to base x scale. ' +
			  'When set, qos-mt6000 leaves wifi_phy to qdma-autorate: the base limits of the Wi-Fi ' +
			  'tab apply to the other radios only.'));
		o.optional = true;
		o.rows = 2;
		o.monospace = true;
		o.validate = function(section_id, value) {
			if (value == null || value === '')
				return true;
			if (!/^[0-9]+\/[0-9]+(,[0-9]+\/[0-9]+){3}$/.test(value))
				return _('Use four low/high pairs separated by commas, e.g. 1250/2500,1875/3750,2500/5000,2500/5000.');
			var pairs = value.split(',');
			for (var i = 0; i < pairs.length; i++) {
				var p = pairs[i].split('/');
				if (parseInt(p[0], 10) > parseInt(p[1], 10))
					return _('Each pair must have low <= high (%s).').format(pairs[i]);
			}
			return true;
		};

		o = s2.option(form.TextValue, 'args', _('Controller flags'),
			_('Passed to the controller as-is; they set its start, floor and ceiling rates.'));
		o.optional = true;
		o.rows = 3;
		o.monospace = true;

		o = s2.option(form.DummyValue, 'sqm_download_orig', _('SQM download rate before the service'),
			_('Recorded by the init script, restored when the service stops.'));
		o.optional = true;

		o = s2.option(form.DummyValue, 'sqm_section', _('SQM section'),
			_('Recorded by the init script alongside the rate.'));
		o.optional = true;

		/*
		 * Etat live : l'action `stats` du script (lecture seule) compare la
		 * configuration au qdisc, aux knobs debugfs et a la chaine descendante
		 * reellement poses. Un ecart est signale, le formulaire n'est pas modifie.
		 */
		var liveNode = E('div', { 'class': 'cbi-section' });

		function badge(ok, label) {
			/* The bootstrap theme of this image knows .label.success/.label.warning,
			 * not the .label-success/.label-danger names. */
			return E('span', {
				'class': ok ? 'label success' : 'label warning',
				'style': 'margin-right:6px'
			}, label);
		}

		function text(v) {
			/* E() puts a lone string through innerHTML; an array of strings goes
			 * through createTextNode, so a value from UCI/tc is never parsed. */
			return [ v ];
		}

		function table(head, rows) {
			var trs = [ E('tr', { 'class': 'tr table-titles' }, head.map(function(h) {
				return E('th', { 'class': 'th' }, text(h));
			})) ];

			rows.forEach(function(r) {
				trs.push(E('tr', { 'class': 'tr' }, r.map(function(v) {
					return E('td', { 'class': 'td' }, text(v));
				})));
			});

			return E('table', { 'class': 'table' }, trs);
		}

		var liveText = null;

		function renderLive(raw) {
			/* Same text: leave the DOM alone, so a selection or a scroll position
			 * in the <pre> blocks survives an idle poll tick. */
			if (raw === liveText)
				return;

			liveText = raw;

			var d = null, out = [];

			try {
				d = JSON.parse(raw || '');
			}
			catch (e) {
				d = null;
			}

			out.push(E('h3', {}, _('Live')));

			if (!d || !d.config || !d.live) {
				out.push(E('p', { 'class': 'alert-message warning' },
					_('No live state: is the service installed and enabled?')));
			}
			else {
				var c = d.config, l = d.live;
				var problems = Array.isArray(d.problems) ? d.problems : [];
				var knobsC = (c.knobs && typeof(c.knobs) === 'object') ? c.knobs : {};
				var knobsL = (l.knobs && typeof(l.knobs) === 'object') ? l.knobs : {};
				var allKnobs = [], seen = {};

				Object.keys(knobsC).concat(Object.keys(knobsL)).forEach(function(k) {
					if (!seen[k]) {
						seen[k] = true;
						allKnobs.push(k);
					}
				});

				if (problems.length) {
					out.push(E('div', { 'class': 'alert-message warning' }, [
						E('strong', {}, _('The live state does not match the configuration:')),
						E('ul', {}, problems.map(function(p) {
							return E('li', {}, text(p));
						}))
					]));
				}
				else {
					out.push(E('div', { 'class': 'alert-message success' },
						_('The live state matches the configuration.')));
				}

				var bw = l.root ? (/\bbandwidth\s+(\S+)/.exec(l.root) || [])[1] : null;

				out.push(table([ _('Setting'), _('Configuration'), _('Live') ], [
					[ _('Enabled'),
					  c.enabled == null ? '-' : (c.enabled ? _('yes') : _('no')),
					  '-' ],
					[ _('Root qdisc'), c.qdisc || '-',
					  l.root_kind ? l.root_kind : _('none') ],
					[ _('Queue setup script'),
					  c.queue_setup_script || 'cake_mq',
					  d.queue_setup ? (d.queue_setup.valid === false ? _('invalid') : (d.queue_setup.active || '-')) : '-' ],
					[ _('Device'), c.device || '-', '-' ],
					[ _('Bandwidth'), c.bandwidth || _('default'),
					  bw ? bw : '-' ],
					[ _('ECN'), _('out %s / in %s').format(c.ecn_egress, c.ecn_ingress),
					  l.ecn ? _('out %s / in %s').format(l.ecn.egress, l.ecn.ingress) : '-' ],
					[ _('QDMA TX moderation'),
					  c.qdma_tx_dim == null ? '-' : c.qdma_tx_dim,
					  l.qdma_tx_dim == null ? '-' : l.qdma_tx_dim ],
					[ _('QDMA RX moderation'),
					  c.rx_dim_per_ring == null ? '-' : c.rx_dim_per_ring,
					  l.rx_dim_per_ring == null ? '-' : l.rx_dim_per_ring ],
					[ _('TCP window clamp (cake-wnd)'),
					  c.qdisc === 'cake-wnd' ? _('on') : _('off'),
					  l.wnd_clamp == null ? _('no module parameter') : l.wnd_clamp ]
				]));

				var wcfg = (c.wifi && typeof(c.wifi) === 'object') ? c.wifi : {};
				var wliv = (l.wifi && typeof(l.wifi) === 'object') ? l.wifi : {};
				var wphys = (wliv.phys && typeof(wliv.phys) === 'object') ? Object.keys(wliv.phys) : [];

				if (Object.keys(wcfg).length || wphys.length) {
					out.push(E('h4', {}, _('Wi-Fi driver, configuration against live')));
					var wrows = [
						[ _('Queue limit (AQL)'),
						  wcfg.wifi_aql || _('unset'),
						  wphys.length ? wphys.map(function(p) {
						  	return p + ': ' + ((wliv.phys[p] && wliv.phys[p].aql_txq_limit) || '-');
						  }).join(' | ') : '-' ],
						[ _('qdma-autorate AQL vector (per AC)'),
						  wcfg.qdma_wifi_ac_limits || _('unset'),
						  wcfg.qdma_wifi_ac_limits ? _('checked by stats on the qdma radio') : '-' ],
						[ _('Radio\'s total'),
						  (wcfg.wifi_aql_threshold || 'auto') +
						    (wcfg.wifi_aql_threshold_us ? ' (' + wcfg.wifi_aql_threshold_us + ' µs)' : ''),
						  wphys.length ? wphys.map(function(p) {
						  	return p + ': ' + (wliv.phys[p] && wliv.phys[p].aql_threshold != null ? wliv.phys[p].aql_threshold + ' µs' : '-');
						  }).join(' | ') : '-' ],
						[ _('Sends per frame'),
						  wcfg.wifi_data_tx_count || _('kernel default'),
						  wliv.data_tx_count == null ? _('absent') : wliv.data_tx_count + ' ' + _('sends') ],
						[ _('Voice queue aggregation'),
						  wcfg.wifi_vo_aggr == null ? _('kernel default') : (wcfg.wifi_vo_aggr == '1' ? _('On') : _('Off')),
						  wliv.vo_aggr == null ? _('absent (no vo_aggr)') : (wliv.vo_aggr ? _('On') : _('Off')) ],
						[ _('Indexed Wi-Fi TX tokens'),
						  _('load time (not set by qos-mt6000)'),
						  wliv.indexed_tokens == null ? _('absent') :
						    (wliv.wed_enable ? _('driver load: %s (wed_enable=Y: WED active means the driver ignores it)').format(wliv.indexed_tokens ? _('On') : _('Off'))
						                   : _('driver load: %s').format(wliv.indexed_tokens ? _('On') : _('Off'))) ],
						[ _('AQM (fq_limit / memory / quantum)'),
						  [ wcfg.wifi_fq_limit || '-', wcfg.wifi_fq_memory_limit || '-', wcfg.wifi_fq_quantum || '-' ].join(' / '),
						  wphys.length ? wphys.map(function(p) {
						  	return p + ': ' + ((wliv.phys[p] && wliv.phys[p].aqm) || '-');
						  }).join(' | ') : '-' ],
						[ _('Airtime fairness'),
						  wcfg.wifi_airtime_flags == null ? _('kernel default') : wcfg.wifi_airtime_flags,
						  wphys.length ? wphys.map(function(p) {
						  	return p + ': ' + (wliv.phys[p] && wliv.phys[p].airtime_flags != null ? wliv.phys[p].airtime_flags : '-');
						  }).join(' | ') : '-' ]
					];
					out.push(table([ _('Setting'), _('Configuration'), _('Live') ], wrows));
				}

				if (allKnobs.length) {
					out.push(E('h4', {}, _('cake_mq tuning, configuration against debugfs')));
					out.push(table([ _('Knob'), _('Configuration'), _('Live') ],
						allKnobs.map(function(k) {
							var cv = k in knobsC ? knobsC[k] : '';
							var lv = k in knobsL ? knobsL[k] : '';
							return [ k, cv === '' ? _('kernel default') : cv,
							         lv === '' ? _('empty') : lv ];
						})));
				}

				var scC = (c.sch_params && typeof(c.sch_params) === 'object') ? c.sch_params : {};
				var scL = (l.sch_params && typeof(l.sch_params) === 'object') ? l.sch_params : {};
				var scKeys = [];
				Object.keys(scC).concat(Object.keys(scL)).forEach(function(k) {
					if (scKeys.indexOf(k) < 0)
						scKeys.push(k);
				});

				if (scKeys.length) {
					out.push(E('h4', {}, _('sch_cake module parameters, configuration against sysfs')));
					out.push(table([ _('Parameter'), _('Configuration'), _('Live') ],
						scKeys.map(function(k) {
							var cv = k in scC ? scC[k] : '';
							var lv = k in scL ? scL[k] : null;
							return [ k, cv === '' ? _('kernel default') : cv,
							         lv == null ? _('absent') : String(lv) ];
						})));
				}

				var wc = (l.wnd_counters && typeof(l.wnd_counters) === 'object') ? l.wnd_counters : {};
				var wcKeys = Object.keys(wc).filter(function(k) {
					return wc[k] != null;
				});

				if (wcKeys.length) {
					out.push(E('h4', {}, _('Window clamp counters (read only)')));
					out.push(table([ _('Counter'), _('Live') ],
						wcKeys.map(function(k) {
							return [ k, wc[k] == null ? _('absent') : String(wc[k]) ];
						})));
				}

				var knobsAll = (l.knobs_all && typeof(l.knobs_all) === 'object') ? l.knobs_all : {};
				var extraKnobs = Object.keys(knobsAll).filter(function(k) {
					return !(k in knobsC);
				});

				if (extraKnobs.length) {
					out.push(E('h4', {}, _('Other cake_mq knobs (module defaults, not set by the service)')));
					out.push(table([ _('Knob'), _('Live') ],
						extraKnobs.map(function(k) {
							return [ k, knobsAll[k] === '' ? _('empty') : knobsAll[k] ];
						})));
				}

				out.push(E('h4', {}, _('Download chain')));
				out.push(E('p', {}, [
					badge(l.ifb && l.ifb.present, _('ifb4eth1 present')),
					badge(l.ifb && l.ifb.up, _('up')),
					badge(l.ifb && l.ifb.cake, _('cake')),
					badge(l.ifb && l.ifb.cake_ingress, _('ingress')),
					badge(l.ifb && l.ifb.clsact, _('clsact')),
					badge(l.mirred, _('mirred eth1'))
				]));

				if (Array.isArray(l.qdiscs) && l.qdiscs.length) {
					out.push(E('h4', {}, _('Qdiscs on %s').format(c.device || '')));
					out.push(E('pre', { 'style': 'overflow:auto' }, text(l.qdiscs.join('\n'))));
				}

				if (Array.isArray(l.stats_lines) && l.stats_lines.length) {
					out.push(E('h4', {}, _('cake_mq counters')));
					out.push(E('pre', { 'style': 'overflow:auto' }, text(l.stats_lines.join('\n'))));
				}
			}

			while (liveNode.firstChild)
				liveNode.removeChild(liveNode.firstChild);

			for (var i = 0; i < out.length; i++)
				liveNode.appendChild(out[i]);
		}

		try {
			renderLive(statsText);
		}
		catch (e) {
			liveText = null;
			renderLive('');
		}

		poll.add(function() {
			return fs.exec_direct(SCRIPT, [ 'stats' ]).then(function(text) {
				renderLive(text);
			}, function() {
				renderLive('');
			});
		}, 5);

		var bkMsg = E('pre', { 'style': 'overflow:auto' }, '');
		var bkSnapBtn, bkUndoBtn, bkAdoptBtn, bkClearBtn;
		function bkBusy(v) {
			bkSnapBtn.disabled = v;
			bkUndoBtn.disabled = v;
			bkAdoptBtn.disabled = v;
			bkClearBtn.disabled = v;
		}
		function runBk(verb) {
			bkBusy(true);
			bkMsg.textContent = _('Running...');
			var done = function(txt) {
				bkBusy(false);
				bkMsg.textContent = txt;
			};
			return fs.exec_direct(SCRIPT, [ verb ]).then(function(out) {
				done((out && out.trim()) || _('Done.'));
			}, function(e) {
				done((e && e.message) || String(e));
			});
		}
		bkSnapBtn = E('button', { 'class': 'btn cbi-button cbi-button-action', 'click': function() { return runBk('snapshot'); } }, _('Backup configuration'));
		bkUndoBtn = E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function() {
			if (!window.confirm(_('Restore the last backup? The saved options of qos-mt6000, qosmark and the flowtable gate will be put back, and options added since will be removed.')))
				return;
			return runBk('undo');
		} }, _('Restore last backup'));
		bkAdoptBtn = E('button', { 'class': 'btn cbi-button cbi-button-action', 'click': function() {
			if (!window.confirm(_('Write the owner marker (OWNER) from the current live root qdisc? This marks the live root as built by qos-mt6000, so start may replace it and stop may remove it.')))
				return;
			return runBk('owner-adopt');
		} }, _('Adopt current root'));
		bkClearBtn = E('button', { 'class': 'btn cbi-button cbi-button-reset', 'click': function() {
			if (!window.confirm(_('Clear the ownership markers (OWNER and STATE fingerprint)? The qdisc itself is not touched. WARNING: a live root qdisc built by qos-mt6000 then becomes foreign, so start/stop will refuse it (and Save & Apply will stop applying) until you press "Adopt current root" or the qdisc is replaced/removed.')))
				return;
			return runBk('owner-clear');
		} }, _('Clear owner marker'));
		var bkButtons = E('div', { 'class': 'cbi-page-actions' }, [ bkSnapBtn, ' ', bkUndoBtn, ' ', bkAdoptBtn, ' ', bkClearBtn ]);
		var qsMsg = E('pre', { 'style': 'overflow:auto' }, '');
		var qsPreviewBtn = E('button', { 'class': 'btn cbi-button', 'click': function() {
			qsMsg.textContent = _('Running...');
			return fs.exec_direct(SCRIPT, [ 'plan' ]).then(function(out) {
				qsMsg.textContent = (out && out.trim()) || _('Done.');
			}, function(e) {
				qsMsg.textContent = (e && e.message) || String(e);
			});
		} }, _('Preview queue setup'));
		var qsApplyBtn = E('button', { 'class': 'btn cbi-button cbi-button-apply', 'click': function() {
			if (!window.confirm(_('Apply the saved queue setup script now (reload the root qdisc and tuning)?')))
				return;
			qsMsg.textContent = _('Running...');
			return fs.exec_direct(SCRIPT, [ 'reload' ]).then(function(out) {
				qsMsg.textContent = (out && out.trim()) || _('Done.');
			}, function(e) {
				qsMsg.textContent = (e && e.message) || String(e);
			});
		} }, _('Apply queue setup'));
		var qsButtons = E('div', { 'class': 'cbi-page-actions' }, [ qsPreviewBtn, ' ', qsApplyBtn ]);

		var pocState = 'inactive';
		var pocBusy = false;
		var pocStatusNode = E('pre', { 'style': 'overflow:auto' }, '');
		var pocMsg = E('pre', { 'style': 'overflow:auto' }, '');
		function pocSetBusy(v) {
			pocBusy = v;
			pocEnableBtn.disabled = v || pocState === 'active';
			pocDisableBtn.disabled = v || pocState === 'inactive';
		}
		function pocRun(want) {
			var q = want === 'off'
				? _('Disable the PPE Wi-Fi XDP PoC and return to SFO (ppe_wifi_xdp=0, flow_offloading_hw=0, fw4 reload)?')
				: _('Enable the PPE Wi-Fi XDP PoC (HFO: flow_offloading_hw=1 + fw4 reload, then ppe_wifi_xdp=1)? This is experimental.');
			if (!window.confirm(q))
				return Promise.resolve();
			pocSetBusy(true);
			pocMsg.textContent = _('Running...');
			return fs.exec_direct(SCRIPT, [ 'poc', want ]).then(function() {
				// Recharge la page : l'UCI firewall a change cote script et le
				// formulaire "Flowtable gate" doit relire flow_offloading_hw.
				window.location.reload();
			}, function(e) {
				pocMsg.textContent = (e && e.message) || String(e);
				return L.resolveDefault(fs.exec_direct(SCRIPT, [ 'poc', 'status' ]), null).then(function(txt) {
					if (typeof txt === 'string' && txt.trim())
						pocRender(txt);
					pocSetBusy(false);
				});
			});
		}
		var pocEnableBtn = E('button', {
			'class': 'btn cbi-button cbi-button-apply',
			'click': function() { return pocRun('on'); }
		}, _('Enable PoC (HFO + XDP handoff)'));
		var pocDisableBtn = E('button', {
			'class': 'btn cbi-button cbi-button-reset',
			'click': function() { return pocRun('off'); }
		}, _('Disable PoC (back to SFO)'));
		function pocRender(text) {
			pocText = text || '';
			var m = /^state=([a-z]+)$/m.exec(pocText);
			if (m)
				pocState = m[1];
			else
				pocState = /^active=1$/m.test(pocText) ? 'active' : 'inactive';
			pocStatusNode.textContent = (pocText && pocText.trim()) || _('No PoC status available.');
			pocSetBusy(pocBusy);
		}
		pocRender(pocText);
		var pocButtons = E('div', { 'class': 'cbi-page-actions' }, [ pocEnableBtn, ' ', pocDisableBtn ]);

		return Promise.all([ m.render(), m2.render(), m3.render(), L.resolveDefault(m4.render(), null) ]).then(function(nodes) {
			var all = [ nodes[0], nodes[2] ];
			if (nodes[3])
				all.push(nodes[3]);
			all.push(nodes[1], liveNode,
				E('h3', {}, _('PoC PPE Wi-Fi XDP (handoff)')),
				pocButtons, pocMsg, pocStatusNode,
				E('h3', {}, _('Queue setup script (mt6000_QOS-script)')),
				qsButtons, qsMsg,
				E('h3', {}, _('QoS-Ex actions (snapshot / undo / ownership)')),
				bkButtons, bkMsg,
				E('h3', {}, _('Status')),
				E('pre', { 'style': 'overflow:auto' }, (status && status.trim()) || _('No status available.')));
			return E('div', {}, all);
		});
	}
});

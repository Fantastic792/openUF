'use strict';
'require view';
'require poll';
'require ui';
'require openuf.common as common';

// Every prefix openUF's modules log under, since the daemon logs as the
// module that spoke, not as one name. Filtered here, not by logread -e: on
// OpenWrt 25.12 (ubox logread) `-e daemon` matched nothing while `-e ^`
// matched everything, so the whole ring buffer is fetched the way LuCI's own
// System Log page does and the lines are picked out client-side.
const PATTERN = /openuf|inform|announce|l2guard|roamassist|sysconf|airtime|usteer|rrmscan|switchvlan|bcfilter|shaper/i;

function fetchLog() {
	return common.execRetry('/sbin/logread', [ '-e', '^' ]).then(function(all) {
		return String(all || '').split('\n').filter(function(l) { return PATTERN.test(l); }).join('\n');
	}).catch(function(e) {
		return _('Unable to read the log: %s').format(e.message);
	});
}

return view.extend({
	load: fetchLog,

	render: function(log) {
		const ta = E('textarea', {
			'id': 'openuf-log',
			'style': 'width:100%; height:65vh; font-family:monospace; font-size:12px',
			'readonly': 'readonly',
			'wrap': 'off'
		}, [ log || '' ]);
		poll.add(function() {
			return fetchLog().then(function(l) {
				ta.value = l;
				ta.scrollTop = ta.scrollHeight;
			});
		}, 5);
		ta.scrollTop = ta.scrollHeight;
		return E('div', {}, [
			E('h2', {}, _('openUF log')),
			E('p', { 'class': 'cbi-section-descr' }, _('Everything openUF wrote to the system log, newest at the bottom. Refreshes every five seconds.')),
			E('p', {}, [
				E('button', { 'class': 'cbi-button cbi-button-action', 'click': ui.createHandlerFn(this, 'handleSupport') }, _('Download support log')),
				' ', _('One text file with everything needed to look into a problem. Addresses, MACs, names and keys in it are replaced by tokens like IP-3. Send it with a few words on what happened.')
			]),
			ta
		]);
	},

	// `openuf support --stdout` scrubs on the router; the browser only saves it.
	handleSupport: function() {
		return common.execRetry('/usr/bin/openuf', [ 'support', '--stdout' ]).then(function(text) {
			const a = E('a', {
				'href': URL.createObjectURL(new Blob([ text ], { type: 'text/plain' })),
				'download': 'openuf-support-' + new Date().toISOString().slice(0, 19).replace(/[-:T]/g, '') + '.txt'
			});
			document.body.appendChild(a);
			a.click();
			a.remove();
		}).catch(function(e) {
			ui.addNotification(null, E('p', _('Could not make the support log: %s').format(e.message)), 'error');
		});
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});

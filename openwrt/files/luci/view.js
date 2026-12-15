'use strict';
'require view';

return view.extend({
	render: function() {
		var host = window.location.hostname || '192.168.1.1';
		var url = 'http://' + host + ':9090';
		var isHttps = window.location.protocol === 'https:';

		var children = [
			E('h2', {}, _('NoXray')),
			E('p', {}, [
				E('a', {
					'class': 'btn cbi-button cbi-button-apply',
					'href': url,
					'target': '_blank',
					'rel': 'noopener noreferrer'
				}, _('Open NoXray Web UI (' + url + ')'))
			])
		];

		if (!isHttps) {
			children.push(E('iframe', {
				'src': url,
				'style': 'width:100%;height:78vh;border:1px solid rgba(255,255,255,.12);border-radius:10px;background:#0c0f16;'
			}));
		} else {
			children.push(E('p', { 'class': 'alert-message warning' },
				_('LuCI is served over HTTPS, so browsers block embedding the local HTTP UI. Click the button above to open NoXray in a new tab.')));
		}

		return E('div', { 'class': 'cbi-map' }, children);
	},
	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});

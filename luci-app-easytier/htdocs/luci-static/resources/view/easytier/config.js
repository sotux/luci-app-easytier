'use strict';

'require view';

return view.extend({
	render: function() {
		return E('h2', {}, _('EasyTier Configuration'));
	}
});

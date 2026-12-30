#!/usr/bin/env ucode
'use strict';

import { render_config, validate_config } from './config_lib.uc';

let action = shift(ARGV) ?? 'render';

if (action == 'render') {
	print(render_config());
}
else if (action == 'validate') {
	let result = validate_config();
	if (!result.ok)
		die(result.message);
	print("ok\n");
}
else {
	die('usage: config.uc [render|validate]\n');
}

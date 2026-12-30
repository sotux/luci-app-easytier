#!/usr/bin/env ucode
'use strict';

import { render_config, validate_config, migrate_legacy_config } from './config_lib.uc';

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
else if (action == 'migrate') {
	let result = migrate_legacy_config();
	if (result.migrated)
		print("migrated\n");
	else
		print("skipped\n");
}
else {
	die('usage: config.uc [render|validate|migrate]\n');
}

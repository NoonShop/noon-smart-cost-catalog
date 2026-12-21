// يعمل مشروع أندرويد (Trusted Web Activity) لتطبيق BeCare من manifest الموقع.
// node generate.mjs <site-url> <out-dir> <version-code>
import { createRequire } from 'node:module';
import { TwaManifest, TwaGenerator, ConsoleLog } from '@bubblewrap/core';
const Color = createRequire(import.meta.url)('color');

const [site = 'https://system.usamaselim.com', out = 'twa', code = '1'] = process.argv.slice(2);
const url = new URL('/manifest.webmanifest', site).href;
const m = await TwaManifest.fromWebManifest(url);
m.packageId = 'com.becare.app';
m.name = 'BeCare';
m.launcherName = 'BeCare';
m.host = new URL(site).host;
m.startUrl = '/';
m.themeColor = Color('#0b3d2e');
m.navigationColor = Color('#ffffff');
m.navigationColorDark = Color('#ffffff');
m.navigationDividerColor = Color('#ffffff');
m.navigationDividerColorDark = Color('#ffffff');
m.backgroundColor = Color('#ffffff');
m.enableNotifications = true;          // إشعارات الموقع بتوصل على الموبايل زي أي تطبيق
m.fallbackType = 'customtabs';
m.appVersionCode = Number(code);
m.appVersionName = `1.0.${code}`;
m.signingKey = { path: '../becare.keystore', alias: 'becare' };
m.generatorApp = 'becare-ci';
const err = m.validate();
if (err) { console.error(err); process.exit(1); }
await new TwaGenerator().createTwaProject(out, m, new ConsoleLog('twa'));
console.log('project ready in', out);

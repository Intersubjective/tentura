// `node --test <directory>` resolves index.js on Node 22. Run the same files
// as CI, keeping each browser fake isolated in its own test process.
const { spawnSync } = require('node:child_process');
const { readdirSync } = require('node:fs');
const { join } = require('node:path');

const files = readdirSync(__dirname)
  .filter((name) => name.endsWith('.mjs'))
  .sort()
  .map((name) => join(__dirname, name));
if (files.length === 0) throw new Error('No landing test files found');

// The child is an independent runner, not a test worker of the parent.
const env = { ...process.env };
delete env.NODE_TEST_CONTEXT;
const result = spawnSync(process.execPath, ['--test', ...files], {
  env,
  stdio: 'inherit',
});
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;

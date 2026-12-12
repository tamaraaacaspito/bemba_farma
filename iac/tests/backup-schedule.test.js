const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const backup = fs.readFileSync(path.join(root, 'backup.tf'), 'utf8');
const database = fs.readFileSync(path.join(root, 'database.tf'), 'utf8');

test('AWS Backup runs daily so RDS snapshots stay within the account quota', () => {
  assert.match(backup, /backup_schedule\s*=\s*"cron\(0 5 \* \* \? \*\)"/);
  assert.match(backup, /backup_primary_retention\s*=\s*30\b/);
});

test('continuous PITR remains enabled for RDS and DynamoDB', () => {
  assert.match(database, /backup_retention_period\s*=\s*30\b/);
  assert.match(database, /point_in_time_recovery\s*\{\s*enabled\s*=\s*true/);
});

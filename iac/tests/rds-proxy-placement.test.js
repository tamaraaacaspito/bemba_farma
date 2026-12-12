const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const database = fs.readFileSync(path.join(root, 'database.tf'), 'utf8');

test('RDS Proxy runs in the private compute subnets', () => {
  const proxy = database.split('resource "aws_db_proxy" "main"')[1].split('\n}')[0];
  assert.match(proxy, /vpc_subnet_ids\s*=\s*\[aws_subnet\.private_a\.id,\s*aws_subnet\.private_b\.id\]/);
});

test('RDS and Redis stay in the data subnets', () => {
  const groups = database.match(/(?<!vpc_)subnet_ids\s*=\s*\[[^\]]*\]/g);
  assert.equal(groups.length, 2);
  for (const line of groups) assert.match(line, /aws_subnet\.data_a\.id,\s*aws_subnet\.data_b\.id/);
});

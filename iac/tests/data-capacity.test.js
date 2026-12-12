const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const database = fs.readFileSync(path.join(root, 'database.tf'), 'utf8');
const production = fs.readFileSync(path.join(root, 'production.tfvars.example'), 'utf8');

test('RDS Proxy uses at most 70 percent of database connections', () => {
  const pool = database.split('connection_pool_config {')[1].split('}')[0];
  assert.match(pool, /max_connections_percent\s*=\s*70\b/);
  const idle = Number(pool.match(/max_idle_connections_percent\s*=\s*(\d+)/)[1]);
  assert.ok(idle <= 70);
});

test('Production profile uses diagram instance classes', () => {
  assert.match(production, /db_instance_class\s*=\s*"db\.r6g\.xlarge"/);
  assert.match(production, /redis_node_type\s*=\s*"cache\.r6g\.large"/);
});

test('PostgreSQL caps max_connections at 400 so the proxy budget of 280 holds', () => {
  const group = fs.readFileSync(path.join(__dirname, '..', 'database.tf'), 'utf8')
    .split('resource "aws_db_parameter_group" "main"')[1].split('\n}')[0];
  assert.match(group, /name\s*=\s*"max_connections"\s*\n\s*value\s*=\s*"400"\s*\n\s*apply_method\s*=\s*"pending-reboot"/);
});

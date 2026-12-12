const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const auth = fs.readFileSync(path.join(__dirname, '..', 'auth.tf'), 'utf8');

test('workers cannot change their own role, branch or email', () => {
  const client = auth.split('resource "aws_cognito_user_pool_client" "trabajadores_web"')[1].split('\n}')[0];
  const write = client.match(/write_attributes\s*=\s*\[([^\]]*)\]/);
  assert.ok(write, 'write_attributes must be explicit');
  assert.doesNotMatch(write[1], /custom:rol|custom:sucursal_id|"email"/);
});

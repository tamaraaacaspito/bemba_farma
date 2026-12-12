const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

test('APP-01 can close active worker sessions when deactivating an account', () => {
  const role = fs.readFileSync(path.resolve(__dirname, '..', 'ecs.tf'), 'utf8')
    .split('data "aws_iam_policy_document" "app01_task"')[1].split('\n}\n')[0];
  assert.match(role, /"cognito-idp:AdminDisableUser"/);
  assert.match(role, /"cognito-idp:AdminUserGlobalSignOut"/);
});

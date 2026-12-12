const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const endpoint = fs.readFileSync(path.join(root, 'network.tf'), 'utf8').split('data "aws_iam_policy_document" "vpce_s3"')[1].split('\n}\n')[0];
const ecs = fs.readFileSync(path.join(root, 'ecs.tf'), 'utf8');

test('the S3 gateway endpoint allows every docs bucket action granted to APP-01', () => {
  const role = ecs.split('data "aws_iam_policy_document" "app01_task"')[1].split('\n}\n')[0];
  const actions = new Set((role.match(/actions\s*=\s*\[[^\]]*\]/g) || []).join(' ').match(/"s3:[A-Za-z]+"/g));
  for (const action of actions) {
    assert.ok(endpoint.includes(action), `${action} se deniega en el endpoint S3`);
  }
  assert.match(endpoint, /"s3:ListBucket"[\s\S]*?resources\s*=\s*\[aws_s3_bucket\.docs\.arn\]/);
});

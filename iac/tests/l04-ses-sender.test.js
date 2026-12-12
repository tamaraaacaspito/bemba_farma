const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');

test('L04 receives the SES sender it reads at runtime', () => {
  const code = fs.readFileSync(path.join(root, 'lambdas', 'l04', 'index.py'), 'utf8');
  assert.match(code, /SES_SENDER_EMAIL/);
  const l04 = fs.readFileSync(path.join(root, 'compute.tf'), 'utf8').split('resource "aws_lambda_function" "l04"')[1].split('\n}')[0];
  assert.match(l04, /SES_SENDER_EMAIL\s*=\s*var\.ses_sender_email/);
});

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const auth = fs.readFileSync(path.join(root, 'auth.tf'), 'utf8');
const variables = fs.readFileSync(path.join(root, 'variables.tf'), 'utf8');
const worker = auth.split('resource "aws_cognito_user_pool" "trabajadores"')[1]
  .split('resource "aws_cognito_user_pool_client" "trabajadores_web"')[0];

test('Workers always require MFA and select TOTP or email explicitly', () => {
  assert.match(worker, /mfa_configuration\s*=\s*"ON"/);
  assert.match(worker, /enabled\s*=\s*var\.worker_mfa_mode\s*==\s*"totp"/);
  assert.match(worker, /var\.worker_mfa_mode\s*==\s*"email"\s*\?\s*"DEVELOPER"\s*:\s*"COGNITO_DEFAULT"/);
  assert.match(worker, /aws_ses_email_identity\.sender\[0\]\.arn/);
  assert.match(worker, /email_mfa_configuration/);
  assert.match(variables, /variable\s+"worker_mfa_mode"/);
});

test('Email MFA requires sender and an explicit alternate account recovery method', () => {
  assert.match(worker, /var\.ses_sender_email/);
  assert.match(worker, /var\.worker_account_recovery/);
  assert.match(worker, /"verified_phone_number"/);
  assert.match(worker, /"admin_only"/);
  assert.match(worker, /precondition/);
  assert.match(variables, /variable\s+"worker_account_recovery"/);
});

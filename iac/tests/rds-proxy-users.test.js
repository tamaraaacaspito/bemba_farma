const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const database = fs.readFileSync(path.join(__dirname, '..', 'database.tf'), 'utf8');
const block = (header) => database.split(header)[1].split('\n}')[0];

test('each SQL capability user has its own secret', () => {
  assert.match(database, /db_proxy_users\s*=\s*toset\(\[local\.app_db_user,\s*local\.db_user_pagos,\s*local\.db_user_fiscal,\s*local\.db_user_jobs\]\)/);
  assert.match(block('resource "aws_secretsmanager_secret" "db_users"'), /for_each\s*=\s*local\.db_proxy_users/);
  const version = block('resource "aws_secretsmanager_secret_version" "db_users"');
  assert.match(version, /username\s*=\s*each\.key/);
  assert.match(version, /ignore_changes\s*=\s*\[secret_string\]/);
});

test('RDS Proxy registers every user secret with IAM required', () => {
  const proxy = block('resource "aws_db_proxy" "main"');
  assert.match(proxy, /dynamic "auth"/);
  assert.match(proxy, /aws_secretsmanager_secret\.db_users/);
  assert.equal((proxy.match(/iam_auth\s*=\s*"REQUIRED"/g) || []).length, 2);
});

test('the proxy role can read the user secrets', () => {
  const policy = block('data "aws_iam_policy_document" "rds_proxy_policy"');
  assert.match(policy, /aws_secretsmanager_secret\.db_users/);
});

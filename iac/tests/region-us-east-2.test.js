const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const iacRoot = path.resolve(__dirname, '..');
const read = (rel) => fs.readFileSync(path.join(iacRoot, rel), 'utf8');
const block = (source, header) => source.split(header)[1].split('\n}')[0];

test('primary region defaults to us-east-2 across iac, bootstrap, and backend example', () => {
  assert.match(block(read('variables.tf'), 'variable "aws_region"'), /default\s*=\s*"us-east-2"/);
  assert.match(block(read('bootstrap/variables.tf'), 'variable "aws_region"'), /default\s*=\s*"us-east-2"/);
  assert.match(read('backend.hcl.example'), /region\s*=\s*"us-east-2"/);
});

test('CloudFront WAF Global, its log group, and KMS key live in dedicated us-east-1 provider', () => {
  const provider = read('provider.tf');
  const security = read('security.tf');

  assert.match(provider, /alias\s*=\s*"us_east_1"[\s\S]*?region\s*=\s*"us-east-1"/);
  assert.match(block(security, 'resource "aws_kms_key" "waf_global"'), /provider\s*=\s*aws\.us_east_1/);
  assert.match(block(security, 'resource "aws_cloudwatch_log_group" "waf_global"'), /provider\s*=\s*aws\.us_east_1/);
  assert.match(block(security, 'resource "aws_cloudwatch_log_group" "waf_global"'), /kms_key_id\s*=\s*aws_kms_key\.waf_global\.arn/);
  assert.match(block(security, 'resource "aws_wafv2_web_acl" "global"'), /provider\s*=\s*aws\.us_east_1/);
  assert.match(block(security, 'resource "aws_wafv2_web_acl_logging_configuration" "global"'), /provider\s*=\s*aws\.us_east_1/);
});

test('Cognito MRK works with primary us-east-2 and DR us-west-2', () => {
  const security = read('security.tf');
  const cognitoKey = block(security, 'resource "aws_kms_key" "cognito"');
  assert.doesNotMatch(cognitoKey, /var\.aws_region\s*==\s*"us-east-1"/);
  assert.match(cognitoKey, /var\.aws_region\s*!=\s*"us-west-2"/);
});

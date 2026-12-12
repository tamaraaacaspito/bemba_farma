const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const ecs = fs.readFileSync(path.join(root, 'ecs.tf'), 'utf8');
const storage = fs.readFileSync(path.join(root, 'storage.tf'), 'utf8');
const block = (source, header) => source.split(header)[1].split('\n}')[0];

test('internal ALB enables access logs into the dedicated ALB logs bucket without CKV_AWS_91 skip', () => {
  assert.doesNotMatch(ecs, /checkov:skip=CKV_AWS_91/);
  const alb = block(ecs, 'resource "aws_lb" "internal"');
  assert.match(alb, /access_logs\s*\{[\s\S]*?bucket\s*=\s*aws_s3_bucket\.alb_logs\.id[\s\S]*?prefix\s*=\s*"alb-int"[\s\S]*?enabled\s*=\s*true/);
  assert.match(alb, /depends_on\s*=\s*\[aws_s3_bucket_policy\.alb_logs\]/);
});

test('ALB access logs bucket uses AES256 (required by ELB), BPA, versioning, lifecycle, and ELB service account policy', () => {
  assert.match(storage, /data\s+"aws_elb_service_account"\s+"main"\s*\{\}/);
  assert.match(block(storage, 'resource "aws_s3_bucket_public_access_block" "alb_logs"'), /restrict_public_buckets\s*=\s*true/);
  assert.match(block(storage, 'resource "aws_s3_bucket_versioning" "alb_logs"'), /status\s*=\s*"Enabled"/);
  assert.match(block(storage, 'resource "aws_s3_bucket_server_side_encryption_configuration" "alb_logs"'), /sse_algorithm\s*=\s*"AES256"/);
  assert.doesNotMatch(block(storage, 'resource "aws_s3_bucket_server_side_encryption_configuration" "alb_logs"'), /aws:kms/);
  assert.match(block(storage, 'resource "aws_s3_bucket_logging" "alb_logs"'), /target_bucket\s*=\s*aws_s3_bucket\.logs\.id/);
  assert.match(block(storage, 'resource "aws_s3_bucket_lifecycle_configuration" "alb_logs"'), /days\s*=\s*var\.log_retention_days/);

  const policy = block(storage, 'data "aws_iam_policy_document" "alb_logs_policy"');
  assert.match(policy, /sid\s*=\s*"DenyNonTLS"/);
  assert.match(policy, /data\.aws_elb_service_account\.main\.arn/);
  assert.match(policy, /\$\{aws_s3_bucket\.alb_logs\.arn\}\/alb-int\/AWSLogs\/\$\{local\.account_id\}\/\*/);
});

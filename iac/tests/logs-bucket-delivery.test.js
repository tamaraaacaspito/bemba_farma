const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const security = fs.readFileSync(path.join(root, 'security.tf'), 'utf8');
const storage = fs.readFileSync(path.join(root, 'storage.tf'), 'utf8');
const sources = { alb_logs: 'alb-logs-access/', web_ecommerce: 'web-ecommerce/', web_interno: 'web-interno/', docs: 'docs/' };

test('the logs bucket policy lets S3 deliver server access logs from each source bucket', () => {
  const doc = security.split('data "aws_iam_policy_document" "cloudtrail_s3"')[1].split('\n}\n')[0];
  const stmt = doc.split(/sid\s*=\s*"AllowS3ServerAccessLogs"/)[1];
  assert.ok(stmt, 'falta la sentencia AllowS3ServerAccessLogs');
  assert.match(stmt, /logging\.s3\.amazonaws\.com/);
  for (const [bucket, prefix] of Object.entries(sources)) {
    assert.ok(stmt.includes(`\${aws_s3_bucket.logs.arn}/${prefix}*`), prefix);
    assert.ok(stmt.includes(`aws_s3_bucket.${bucket}.arn`), bucket);
  }
});

test('server access logging waits for the logs bucket policy', () => {
  for (const bucket of Object.keys(sources)) {
    const block = storage.split(`resource "aws_s3_bucket_logging" "${bucket}"`)[1].split('\n}')[0];
    assert.match(block, /depends_on\s*=\s*\[aws_s3_bucket_policy\.logs_cloudtrail\]/, bucket);
  }
});

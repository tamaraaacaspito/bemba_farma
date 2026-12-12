const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const sources = {
  'storage.tf': ['logs', 'logs_dr'],
  'bootstrap/main.tf': ['tfstate_logs', 'tfstate_dr_logs'],
};

test('access log buckets use SSE-S3 so S3 and CloudFront can deliver logs', () => {
  for (const [file, buckets] of Object.entries(sources)) {
    const text = fs.readFileSync(path.join(root, file), 'utf8');
    for (const name of buckets) {
      const sse = text.split(`resource "aws_s3_bucket_server_side_encryption_configuration" "${name}"`)[1].split('\n}')[0];
      assert.match(sse, /sse_algorithm\s*=\s*"AES256"/, `${file} ${name}`);
      assert.doesNotMatch(sse, /kms_master_key_id/, `${file} ${name}`);
      const bucket = text.split(`resource "aws_s3_bucket" "${name}"`)[1].split('\n}')[0];
      assert.match(bucket, /checkov:skip=CKV_AWS_145:/, `${file} ${name}`);
    }
  }
});

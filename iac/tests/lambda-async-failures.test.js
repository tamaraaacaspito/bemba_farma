const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8');
const compute = read('compute.tf');
const storage = read('storage.tf');
const observability = read('observability.tf');
const block = (source, header) => source.split(header)[1].split('\n}')[0];

const scheduled = ['l02', 'l05', 'l06', 'l07', 'l08'];
const policies = { l02: 'lambda_jobs', l05: 'lambda_l05', l06: 'lambda_l06', l07: 'lambda_l07', l08: 'lambda_l08' };

test('scheduled Lambdas send async failures to their own queue', () => {
  for (const id of scheduled) {
    const fn = block(compute, `resource "aws_lambda_function" "${id}"`);
    assert.match(fn, /target_arn\s*=\s*aws_sqs_queue\.lambda_async_failures\.arn/, id);
  }
});

test('the failure queue is separate from Scheduler delivery and business DLQs', () => {
  const queue = block(storage, 'resource "aws_sqs_queue" "lambda_async_failures"');
  assert.match(queue, /message_retention_seconds\s*=\s*1209600/);
  assert.match(queue, /kms_master_key_id\s*=\s*aws_kms_key\.main\.arn/);
  assert.match(storage, /resource "aws_sqs_queue_policy" "lambda_async_failures"/);
  assert.match(observability, /QueueName\s*=\s*aws_sqs_queue\.lambda_async_failures\.name/);
});

test('scheduled Lambda roles can write only to the failure queue', () => {
  for (const [id, policy] of Object.entries(policies)) {
    const doc = block(compute, `data "aws_iam_policy_document" "${policy}"`);
    assert.match(doc, /aws_sqs_queue\.lambda_async_failures\.arn/, id);
    assert.doesNotMatch(doc, /notificaciones_dlq|comprobantes_dlq/, id);
  }
});

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = name => fs.readFileSync(path.join(root, name), 'utf8');
const compute = read('compute.tf');
const storage = read('storage.tf');
const observability = read('observability.tf');

test('Scheduler delivery failure uses an encrypted queue separate from Lambda failure queues', () => {
  const queue = storage.split('resource "aws_sqs_queue" "scheduler_delivery_dlq"')[1]?.split('\n}')[0];
  assert.ok(queue, 'Missing dedicated Scheduler delivery DLQ');
  assert.match(queue, /kms_master_key_id\s*=\s*aws_kms_key\.main\.arn/);
  assert.match(queue, /message_retention_seconds\s*=\s*1209600/);
  const scheduler = compute.split('data "aws_iam_policy_document" "scheduler_policy"')[1];
  assert.match(scheduler, /actions\s*=\s*\["sqs:SendMessage"\][\s\S]*?resources\s*=\s*\[aws_sqs_queue\.scheduler_delivery_dlq\.arn\]/);
  assert.match(scheduler, /"kms:Decrypt"/);
  assert.match(scheduler, /"kms:GenerateDataKey"/);
  assert.match(scheduler, /resources\s*=\s*\[aws_kms_key\.main\.arn\]/);
  assert.match(scheduler, /dead_letter_config\s*\{\s*arn\s*=\s*aws_sqs_queue\.scheduler_delivery_dlq\.arn/);
  const lambdaPart = compute.split('resource "aws_scheduler_schedule_group"')[0];
  assert.doesNotMatch(lambdaPart, /target_arn\s*=\s*aws_sqs_queue\.scheduler_delivery_dlq\.arn/);
});

test('Scheduler delivery failures notify operators', () => {
  const dlqAlarm = observability.split('resource "aws_cloudwatch_metric_alarm" "dlq_scheduler_delivery"')[1]?.split('\n}')[0];
  assert.ok(dlqAlarm, 'Missing Scheduler DLQ alarm');
  assert.match(dlqAlarm, /QueueName\s*=\s*aws_sqs_queue\.scheduler_delivery_dlq\.name/);
  assert.match(dlqAlarm, /alarm_actions\s*=\s*\[aws_sns_topic\.alerts\.arn\]/);
});

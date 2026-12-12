const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const observability = fs.readFileSync(path.join(root, 'observability.tf'), 'utf8');

function block(text, header) {
  const start = text.indexOf(header);
  assert.notEqual(start, -1, `Missing ${header}`);
  const open = text.indexOf('{', start);
  let depth = 0;
  for (let i = open; i < text.length; i++) {
    if (text[i] === '{') depth++;
    if (text[i] === '}' && --depth === 0) return text.slice(open, i + 1);
  }
  assert.fail(`Unclosed ${header}`);
}

test('API Gateway alarms on 5xx rate above 1 percent', () => {
  const alarm = block(observability, 'resource "aws_cloudwatch_metric_alarm" "api_5xx_errors"');
  assert.match(alarm, /statistic\s*=\s*"Average"/);
  assert.match(alarm, /threshold\s*=\s*0\.01/);
});

test('Lambda error rate above 1 percent is watched for all eight functions', () => {
  const alarm = block(observability, 'resource "aws_cloudwatch_metric_alarm" "lambda_errors"');
  assert.match(alarm, /for_each\s*=\s*local\.lambda_fn/);
  assert.match(alarm, /threshold\s*=\s*1\b/);
  assert.match(alarm, /Errors/);
  assert.match(alarm, /Invocations/);
});

test('Work queues alarm when the oldest message is older than 5 minutes', () => {
  const alarm = block(observability, 'resource "aws_cloudwatch_metric_alarm" "sqs_message_age"');
  assert.match(alarm, /ApproximateAgeOfOldestMessage/);
  assert.match(alarm, /threshold\s*=\s*300/);
  assert.match(alarm, /aws_sqs_queue\.comprobantes\.name/);
  assert.match(alarm, /aws_sqs_queue\.notificaciones\.name/);
});

test('Scheduled jobs alarm when they stop running', () => {
  const alarm = block(observability, 'resource "aws_cloudwatch_metric_alarm" "scheduled_job_missing"');
  assert.match(alarm, /Invocations/);
  assert.match(alarm, /LessThanThreshold/);
  assert.match(alarm, /treat_missing_data\s*=\s*"breaching"/);
  for (const id of ['l02', 'l05', 'l06', 'l07', 'l08']) {
    assert.match(observability, new RegExp(`\\b${id}\\s*=\\s*\\d+`));
  }
});

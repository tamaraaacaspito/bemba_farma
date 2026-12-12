const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const observability = fs.readFileSync(path.join(__dirname, '..', 'observability.tf'), 'utf8');

test('Throttles on all eight Lambdas notify operators', () => {
  const throttleAlarm = observability.split('resource "aws_cloudwatch_metric_alarm" "lambda_throttles"')[1]?.split('\n}')[0];
  assert.ok(throttleAlarm, 'Missing Lambda throttle alarms');
  assert.match(throttleAlarm, /metric_name\s*=\s*"Throttles"/);
  assert.match(throttleAlarm, /alarm_actions\s*=\s*\[aws_sns_topic\.alerts\.arn\]/);
  assert.match(throttleAlarm, /for_each\s*=\s*local\.lambda_fn/);
  assert.match(throttleAlarm, /FunctionName\s*=\s*each\.value/);
});

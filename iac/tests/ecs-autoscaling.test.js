const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const ecs = fs.readFileSync(path.join(root, 'ecs.tf'), 'utf8');
const variables = fs.readFileSync(path.join(root, 'variables.tf'), 'utf8');
const production = fs.readFileSync(path.join(root, 'production.tfvars.example'), 'utf8');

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

test('APP-01 scales between configurable bounds', () => {
  const target = block(ecs, 'resource "aws_appautoscaling_target" "app_01"');
  assert.match(target, /min_capacity\s*=\s*var\.ecs_min_count/);
  assert.match(target, /max_capacity\s*=\s*var\.ecs_max_count/);
  assert.match(target, /ecs:service:DesiredCount/);
  assert.match(target, /var\.ecs_min_count\s*<=\s*var\.ecs_desired_count/);
  assert.match(target, /var\.ecs_desired_count\s*<=\s*var\.ecs_max_count/);
  assert.match(variables, /variable\s+"ecs_min_count"/);
  assert.match(variables, /variable\s+"ecs_max_count"/);
});

test('APP-01 tracks average CPU at 60 percent', () => {
  const policy = block(ecs, 'resource "aws_appautoscaling_policy" "app_01_cpu"');
  assert.match(policy, /TargetTrackingScaling/);
  assert.match(policy, /ECSServiceAverageCPUUtilization/);
  assert.match(policy, /target_value\s*=\s*60/);
});

test('Terraform does not override the desired count managed by autoscaling', () => {
  const service = block(ecs, 'resource "aws_ecs_service" "app_01"');
  assert.match(service, /ignore_changes\s*=\s*\[desired_count\]/);
});

test('Production profile uses diagram capacity', () => {
  assert.match(production, /ecs_min_count\s*=\s*2/);
  assert.match(production, /ecs_desired_count\s*=\s*18/);
  assert.match(production, /ecs_max_count\s*=\s*48/);
});

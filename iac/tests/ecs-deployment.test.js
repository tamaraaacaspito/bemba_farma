const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const ecs = fs.readFileSync(path.join(root, 'ecs.tf'), 'utf8');
const variables = fs.readFileSync(path.join(root, 'variables.tf'), 'utf8');
const production = fs.readFileSync(path.join(root, 'production.tfvars.example'), 'utf8');

test('Rolling update ceiling is configurable per environment', () => {
  assert.match(ecs, /deployment_maximum_percent\s*=\s*var\.ecs_deployment_maximum_percent/);
  assert.match(ecs, /deployment_minimum_healthy_percent\s*=\s*100/);
  const variable = variables.split('variable "ecs_deployment_maximum_percent"')[1].split('\nvariable ')[0];
  assert.match(variable, /default\s*=\s*150/);
  assert.match(variable, /validation/);
});

test('Production keeps the 125 percent ceiling', () => {
  assert.match(production, /ecs_deployment_maximum_percent\s*=\s*125/);
});

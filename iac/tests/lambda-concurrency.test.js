const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const variables = fs.readFileSync(path.join(root, 'variables.tf'), 'utf8');
const compute = fs.readFileSync(path.join(root, 'compute.tf'), 'utf8');
const production = fs.readFileSync(path.join(root, 'production.tfvars.example'), 'utf8');

const expectedProd = { l01: 35, l02: 5, l03: 15, l04: 30, l05: 10, l06: 10, l07: 15, l08: 10 };

test('Each Lambda reads its own reserved concurrency', () => {
  for (const id of Object.keys(expectedProd)) {
    const resource = compute.split(`resource "aws_lambda_function" "${id}"`)[1].split('\n}')[0];
    assert.match(resource, new RegExp(`reserved_concurrent_executions\\s*=\\s*var\\.lambda_reserved_concurrency\\.${id}`));
  }
});

test('Production profile uses diagram concurrency', () => {
  const block = production.split('lambda_reserved_concurrency = {')[1].split('}')[0];
  for (const [id, value] of Object.entries(expectedProd)) {
    assert.match(block, new RegExp(`\\b${id}\\s*=\\s*${value}\\b`));
  }
});

test('Concurrency of SQL Lambdas is capped at 100 sessions', () => {
  const variable = variables.split('variable "lambda_reserved_concurrency"')[1].split('\nvariable ')[0];
  assert.match(variable, /map\(number\)/);
  assert.match(variable, /<=\s*100/);
  assert.match(variable, /"l04"/);
});

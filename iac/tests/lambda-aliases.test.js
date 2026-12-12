const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const compute = fs.readFileSync(path.join(root, 'compute.tf'), 'utf8');
const api = fs.readFileSync(path.join(root, 'api.tf'), 'utf8');
const ids = ['l01', 'l02', 'l03', 'l04', 'l05', 'l06', 'l07', 'l08'];

const block = (source, header) => source.split(header)[1].split('\n}')[0];

test('every Lambda publishes immutable versions', () => {
  for (const id of ids) {
    assert.match(block(compute, `resource "aws_lambda_function" "${id}"`), /publish\s*=\s*true/, id);
  }
});

test('a live alias points to the published version of each Lambda', () => {
  const alias = block(compute, 'resource "aws_lambda_alias" "live"');
  assert.match(alias, /name\s*=\s*"live"/);
  assert.match(alias, /function_version\s*=\s*each\.value\.version/);
  for (const id of ids) assert.match(compute, new RegExp(`${id}\\s*=\\s*aws_lambda_function\\.${id}\\b`));
});

test('triggers invoke the alias instead of $LATEST', () => {
  assert.match(block(compute, 'resource "aws_lambda_event_source_mapping" "l03_comprobantes"'), /aws_lambda_alias\.live\["l03"\]\.arn/);
  assert.match(block(compute, 'resource "aws_lambda_event_source_mapping" "l04_notificaciones"'), /aws_lambda_alias\.live\["l04"\]\.arn/);
  for (const id of ['l02', 'l05', 'l06', 'l07', 'l08']) {
    assert.match(compute, new RegExp(`target\\s*=\\s*aws_lambda_alias\\.live\\["${id}"\\]\\.arn`), id);
  }
  assert.doesNotMatch(compute, /target\s*=\s*aws_lambda_function\./);
  assert.match(api, /invoke_arn\s*=\s*aws_lambda_alias\.live\["l01"\]\.invoke_arn/);
  assert.match(block(api, 'resource "aws_lambda_permission" "apigw"'), /qualifier\s*=\s*aws_lambda_alias\.live\[each\.key\]\.name/);
});

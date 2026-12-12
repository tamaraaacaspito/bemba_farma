const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const iacRoot = path.resolve(__dirname, '..');
const compute = fs.readFileSync(path.join(iacRoot, 'compute.tf'), 'utf8');
const lambdaIds = ['l01', 'l02', 'l03', 'l04', 'l05', 'l06', 'l07', 'l08'];

test('Each Lambda has its own directory and production handler under iac/lambdas/', () => {
  assert.equal(fs.existsSync(path.join(iacRoot, 'index.py')), false, 'Legacy shared iac/index.py should be removed');

  for (const id of lambdaIds) {
    const handlerPath = path.join(iacRoot, 'lambdas', id, 'index.py');
    assert.ok(fs.existsSync(handlerPath), `Missing handler ${handlerPath}`);
    const content = fs.readFileSync(handlerPath, 'utf8');
    assert.doesNotMatch(content, /PLACEHOLDER_TEST_HANDLER\s*=\s*True/, `${id} should no longer be a placeholder handler`);
    assert.match(content, new RegExp(`FUNCTION_ID\\s*=\\s*"${id.toUpperCase()}"`), `${id} must identify its function ID`);
    assert.match(content, /def handler\(event\b[^)]*,\s*context\b[^)]*\)(?:\s*->[^:]+)?:/, `${id} must export handler(event, context)`);
  }
});

test('Terraform packages an independent ZIP per Lambda from iac/lambdas/<id>', () => {
  assert.match(compute, /data "archive_file" "lambda"\s*\{[\s\S]*?for_each\s*=\s*toset\(keys\(local\.lambda_fn\)\)/);
  assert.match(compute, /source_dir\s*=\s*"\$\{path\.module\}\/lambdas\/\$\{each\.key\}"/);
  assert.match(compute, /output_path\s*=\s*"\$\{path\.module\}\/\.build\/lambdas\/\$\{each\.key\}\.zip"/);

  for (const id of lambdaIds) {
    const resource = compute.split(`resource "aws_lambda_function" "${id}"`)[1]?.split('\n}')[0];
    assert.ok(resource, `Missing aws_lambda_function.${id}`);
    assert.match(resource, new RegExp(`filename\\s*=\\s*data\\.archive_file\\.lambda\\["${id}"\\]\\.output_path`));
    assert.match(resource, new RegExp(`source_code_hash\\s*=\\s*data\\.archive_file\\.lambda\\["${id}"\\]\\.output_base64sha256`));
  }
});

test('SQL Lambdas attach the pure-Python pg8000 Lambda Layer and L04 stays layer-free', () => {
  const reqPath = path.join(iacRoot, 'lambdas', 'layers', 'pg8000', 'requirements.txt');
  assert.ok(fs.existsSync(reqPath), 'Missing pg8000 layer requirements.txt');
  const reqs = fs.readFileSync(reqPath, 'utf8');
  assert.match(reqs, /^pg8000==/m);

  assert.match(compute, /data "archive_file" "pg8000_layer"\s*\{[\s\S]*?source_dir\s*=\s*"\$\{path\.module\}\/lambdas\/layers\/pg8000"/);
  assert.match(compute, /resource "aws_lambda_layer_version" "pg8000"\s*\{[\s\S]*?compatible_runtimes\s*=\s*\["python3\.12"\]/);

  for (const id of ['l01', 'l02', 'l03', 'l05', 'l06', 'l07', 'l08']) {
    const resource = compute.split(`resource "aws_lambda_function" "${id}"`)[1]?.split('\n}')[0];
    assert.match(resource, /layers\s*=\s*\[aws_lambda_layer_version\.pg8000\.arn\]/, `${id} debe adjuntar el layer pg8000`);
  }

  const l04 = compute.split('resource "aws_lambda_function" "l04"')[1]?.split('\n}')[0];
  assert.doesNotMatch(l04, /pg8000/, 'L04 no usa SQL ni debe adjuntar el layer pg8000');
});

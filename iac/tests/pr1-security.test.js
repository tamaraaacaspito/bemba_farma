const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.resolve(__dirname, '..');
const cdn = fs.readFileSync(path.join(root, 'cdn.tf'), 'utf8');
const security = fs.readFileSync(path.join(root, 'security.tf'), 'utf8');
const provider = fs.readFileSync(path.join(root, 'provider.tf'), 'utf8');
const behaviors = cdn.split('  ordered_cache_behavior {').slice(1);
const behavior = name => behaviors.find(block => block.includes(`path_pattern           = "${name}"`));

test('documents share a single signed or denied behavior', () => {
  const dynamic = cdn.split('dynamic "ordered_cache_behavior"')[1];
  assert.ok(dynamic, 'Missing common document behavior');
  for (const prefix of ['/docs/clientes', '/docs/gestion', '/documentos-clientes', '/documentos-internos']) {
    for (const name of [prefix, prefix + '/*']) assert.ok(dynamic.includes('"' + name + '"'), name);
  }
  assert.match(dynamic, /target_origin_id\s*=\s*"s3-docs"/);
  assert.match(dynamic, /allowed_methods\s*=\s*\["GET", "HEAD"\]/);
  assert.match(dynamic, /trusted_key_groups\s*=\s*var\.cloudfront_signing_public_key_pem == null \? \[\] : \[aws_cloudfront_key_group\.documents\[0\]\.id\]/);
  assert.match(dynamic, /aws_cloudfront_function\.deny_documents\.arn/);
  const denyCode = cdn.match(/resource "aws_cloudfront_function" "deny_documents"[\s\S]*?code\s*=\s*<<-JS\s*([\s\S]*?)\n\s*JS/)[1];
  const context = vm.createContext({});
  vm.runInContext(denyCode, context);
  assert.equal(context.handler({}).statusCode, 403);
  assert.doesNotMatch(cdn, /custom_error_response\s*\{/);
  assert.doesNotMatch(cdn, /resource\s+"aws_secretsmanager_secret_version"/);
});

test('public key input validates PEM boundaries and line endings', () => {
  const match = cdn.match(/can\(regex\(("(?:[^"\\]|\\.)*"),\s*trimspace\(var\.cloudfront_signing_public_key_pem\)\)\)/);
  assert.ok(match, 'Missing PEM validation expression');
  const pattern = new RegExp(JSON.parse(match[1]));
  for (const newline of ['\n', '\r\n']) {
    assert.ok(pattern.test(['-----BEGIN PUBLIC KEY-----', 'QUJD', '-----END PUBLIC KEY-----'].join(newline)));
    assert.ok(!pattern.test(['-----BEGIN PRIVATE KEY-----', 'QUJD', '-----END PRIVATE KEY-----'].join(newline)));
    assert.ok(!pattern.test(['-----BEGIN PUBLIC KEY-----', 'QUJD'].join(newline)));
  }
});

test('SPA rewrite serves internal routes from internal origin', () => {
  assert.match(behavior('/interno'), /target_origin_id\s*=\s*"s3-web-interno"/);
  assert.match(behavior('/interno/*'), /target_origin_id\s*=\s*"s3-web-interno"/);
  const code = cdn.match(/resource "aws_cloudfront_function" "spa_rewrite"[\s\S]*?code\s*=\s*<<-JS\s*([\s\S]*?)\n\s*JS/)[1];
  const context = vm.createContext({});
  vm.runInContext(code, context);
  for (const [uri, expected] of [['/interno','/interno/index.html'],['/interno/ventas','/interno/index.html'],['/interno/assets/app.js','/interno/assets/app.js'],['/productos','/index.html'],['/assets/app.js','/assets/app.js']]) {
    const response = context.handler({ request: { uri } });
    assert.equal(response.uri, expected, uri);
  }
});

test('Cognito has a separate multiregion primary and replica', () => {
  assert.match(security, /resource "aws_kms_key" "cognito"\s*\{[\s\S]*?multi_region\s*=\s*true/);
  assert.match(security, /resource "aws_kms_replica_key" "cognito"\s*\{[\s\S]*?provider\s*=\s*aws\.dr[\s\S]*?primary_key_arn\s*=\s*aws_kms_key\.cognito\.arn/);
  assert.match(provider, /alias\s*=\s*"dr"[\s\S]*?region\s*=\s*"us-west-2"/);
  assert.match(security, /resource "aws_kms_key" "main"/);
});

test('Cognito KMS policies scope pool ARNs to both selected regions', () => {
  assert.doesNotMatch(security, /arn:aws:cognito-idp:\*:/);
  assert.match(security, /arn:aws:cognito-idp:us-east-1:/);
  assert.match(security, /arn:aws:cognito-idp:us-west-2:/);
});

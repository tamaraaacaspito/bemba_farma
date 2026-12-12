const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.resolve(__dirname, '..');
const cdn = fs.readFileSync(path.join(root, 'cdn.tf'), 'utf8');
const security = fs.readFileSync(path.join(root, 'security.tf'), 'utf8');
const network = fs.readFileSync(path.join(root, 'network.tf'), 'utf8');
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
  assert.match(security, /arn:aws:cognito-idp:\$\{var\.aws_region\}:/);
  assert.match(security, /arn:aws:cognito-idp:us-west-2:/);
});

test('S3 endpoint allows APP-01 document prefixes without a bucket-wide grant', () => {
  const policy = network.split('data "aws_iam_policy_document" "vpce_s3"')[1].split('data "aws_iam_policy_document" "vpce_sqs"')[0];
  for (const prefix of ['fichas', 'cotizaciones', 'evidencias', 'reportes', 'comprobantes', 'guias']) {
    assert.ok(policy.includes('${aws_s3_bucket.docs.arn}/' + prefix + '/*'), prefix);
  }
  assert.doesNotMatch(policy, /\$\{aws_s3_bucket\.docs\.arn\}\/\*/);
  assert.match(policy, /aws:PrincipalAccount/);
});

test('Cognito web ACLs each deliver encrypted logs with sensitive headers redacted', () => {
  const group = security.split('resource "aws_cloudwatch_log_group" "waf_cognito"')[1]?.split('\n}')[0];
  const logging = security.split('resource "aws_wafv2_web_acl_logging_configuration" "cognito"')[1]?.split('\n}')[0];
  assert.ok(group, 'Missing Cognito WAF log groups');
  assert.ok(logging, 'Missing Cognito WAF logging configurations');
  assert.match(group, /for_each\s*=\s*aws_wafv2_web_acl\.cognito/);
  assert.match(group, /name\s*=\s*"aws-waf-logs-\$\{local\.name\}-cognito-\$\{each\.key\}"/);
  assert.match(group, /kms_key_id\s*=\s*aws_kms_key\.main\.arn/);
  assert.match(logging, /for_each\s*=\s*aws_wafv2_web_acl\.cognito/);
  assert.match(logging, /resource_arn\s*=\s*each\.value\.arn/);
  assert.match(logging, /aws_cloudwatch_log_group\.waf_cognito\[each\.key\]\.arn/);
  for (const header of ['authorization', 'cookie']) assert.ok(logging.includes('"' + header + '"'), header);
});

test('Cognito KMS key administration has no unrestricted action wildcard', () => {
  const policy = security.split('data "aws_iam_policy_document" "cognito_mrk"')[1].split('resource "aws_kms_key" "cognito"')[0];
  const admin = policy.split(/sid\s*=\s*"AccountAdministration"/)[1].split('\n  }')[0];
  assert.doesNotMatch(admin, /"kms:\*"/);
  assert.match(admin, /"kms:PutKeyPolicy"/);
  assert.match(admin, /"kms:ReplicateKey"/);
  assert.match(admin, /"kms:CreateGrant"/);
  assert.match(admin, /resources\s*=\s*\["\*"\]/);
});

test('VPC Link reaches the internal ALB on port 80 through security-group references', () => {
  const ingress = network.split('resource "aws_security_group_rule" "alb_ingress_vpc_link"')[1].split('\n}')[0];
  assert.match(ingress, /from_port\s*=\s*80/);
  assert.match(ingress, /to_port\s*=\s*80/);
  assert.match(ingress, /source_security_group_id\s*=\s*aws_security_group\.vpc_link\.id/);
  assert.doesNotMatch(ingress, /cidr_blocks/);
});

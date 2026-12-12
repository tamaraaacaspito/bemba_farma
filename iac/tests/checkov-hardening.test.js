const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8');

const api = read('api.tf');
const cdn = read('cdn.tf');
const compute = read('compute.tf');
const database = read('database.tf');
const observability = read('observability.tf');
const security = read('security.tf');
const storage = read('storage.tf');

test('RDS enables IAM database authentication, TLS in transit, and Postgres query logging parameter group', () => {
  assert.match(database, /iam_database_authentication_enabled\s*=\s*true/);
  assert.match(database, /resource\s+"aws_db_parameter_group"\s+"main"[\s\S]*?name\s*=\s*"log_statement"/);
  assert.match(database, /resource\s+"aws_db_parameter_group"\s+"main"[\s\S]*?name\s*=\s*"rds\.force_ssl"[\s\S]*?value\s*=\s*"1"/);
  assert.match(database, /parameter_group_name\s*=\s*aws_db_parameter_group\.main\.name/);
});

test('EventBridge Scheduler uses Customer Managed KMS key and KMS allows scheduler service', () => {
  assert.match(compute, /resource\s+"aws_scheduler_schedule"\s+"this"[\s\S]*?kms_key_arn\s*=\s*aws_kms_key\.main\.arn/);
  assert.match(security, /scheduler\.amazonaws\.com/);
});

test('Cognito WAF includes KnownBadInputs (Log4j) rule and CloudTrail publishes to SNS topic', () => {
  const cognitoWaf = security.split('resource "aws_wafv2_web_acl" "cognito"')[1].split('resource "aws_wafv2_web_acl_association"')[0];
  assert.match(cognitoWaf, /AWSManagedRulesKnownBadInputsRuleSet/);
  assert.match(security, /resource\s+"aws_cloudtrail"\s+"main"[\s\S]*?sns_topic_name\s*=\s*aws_sns_topic\.alerts\.name/);
  assert.match(observability, /resource\s+"aws_sns_topic_policy"\s+"alerts"/);
});

test('CloudFront attaches a response headers security policy to behaviors', () => {
  assert.match(cdn, /resource\s+"aws_cloudfront_response_headers_policy"\s+"security_headers"/);
  const refs = cdn.match(/response_headers_policy_id\s*=\s*aws_cloudfront_response_headers_policy\.security_headers\.id/g) || [];
  assert.equal(refs.length, 4);
});

test('DR VPC enables Flow Logs and DR docs bucket enables server access logging', () => {
  assert.match(database, /resource\s+"aws_flow_log"\s+"dr"[\s\S]*?vpc_id\s*=\s*aws_vpc\.dr\[0\]\.id/);
  assert.match(storage, /resource\s+"aws_s3_bucket_logging"\s+"docs_dr"[\s\S]*?target_bucket\s*=\s*aws_s3_bucket\.logs_dr\[0\]\.id/);
});

test('API Gateway REST API enforces create_before_destroy lifecycle', () => {
  const restApi = api.split('resource "aws_api_gateway_rest_api" "main"')[1].split('resource "aws_api_gateway_request_validator"')[0];
  assert.match(restApi, /create_before_destroy\s*=\s*true/);
});

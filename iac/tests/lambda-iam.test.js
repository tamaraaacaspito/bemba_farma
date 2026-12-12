const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
const compute = fs.readFileSync(path.join(root, 'compute.tf'), 'utf8');
const database = fs.readFileSync(path.join(root, 'database.tf'), 'utf8');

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

test('Each function has its own execution role while legacy role names remain', () => {
  const roles = { l01: 'pagos', l02: 'jobs', l03: 'fiscal', l04: 'notificaciones', l05: 'l05', l06: 'l06', l07: 'l07', l08: 'l08' };
  for (const [fn, role] of Object.entries(roles)) {
    const lambda = block(compute, `resource "aws_lambda_function" "${fn}"`);
    assert.ok(lambda.includes(`aws_iam_role.lambda["${role}"].arn`), `${fn} role`);
  }
  assert.equal(new Set(Object.values(roles)).size, 8);
  for (const role of Object.values(roles)) assert.match(compute, new RegExp(`\\b${role}\\s*=\\s*\\{\\s*vpc\\s*=\\s*${role !== 'notificaciones'}`));
});

test('Business permissions are isolated and encrypted delivery remains permitted', () => {
  const docs = Object.fromEntries(['pagos', 'jobs', 'fiscal', 'notificaciones', 'l05', 'l06', 'l07', 'l08'].map(role => [role, block(compute, `data "aws_iam_policy_document" "lambda_${role}"`)]));
  assert.match(docs.pagos, /aws_secretsmanager_secret\.webhook_signing\.arn/);
  assert.doesNotMatch(docs.l07, /webhook_signing/);
  assert.match(docs.l07, /aws_secretsmanager_secret\.payment_gateway\.arn/);
  assert.match(docs.fiscal, /sqs:ReceiveMessage/);
  assert.doesNotMatch(docs.l08, /sqs:ReceiveMessage|aws_sqs_queue\.comprobantes\.arn/);
  assert.match(docs.jobs, /docs\.arn}\/reportes\/\*/);
  for (const role of ['l05', 'l06']) assert.doesNotMatch(docs[role], /reportes/);
  for (const role of ['jobs', 'l05']) assert.doesNotMatch(docs[role], /aws_sqs_queue\.(comprobantes|notificaciones)\.arn/);
  for (const queue of ['comprobantes', 'notificaciones']) assert.ok(docs.l06.includes(`aws_sqs_queue.${queue}.arn`));
  for (const role of Object.keys(docs)) {
    assert.match(docs[role], /"kms:Decrypt"/);
    assert.match(docs[role], /"kms:GenerateDataKey"/);
    assert.match(docs[role], /sqs:SendMessage/);
    assert.match(docs[role], /(_dlq|lambda_async_failures)\.arn/);
  }
});

test('Redis IAM access is limited to L01, L05, and L07', () => {
  const redis = block(database, 'resource "aws_iam_role_policy" "redis_connect_lambda"');
  assert.match(redis, /toset\(\["pagos", "l05", "l07"\]\)/);
  assert.doesNotMatch(redis, /"jobs"/);
});

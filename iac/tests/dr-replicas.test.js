const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8');
const database = read('database.tf');
const cdn = read('cdn.tf');
const ecs = read('ecs.tf');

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

const secrets = [
  [database, 'db_master'],
  [database, 'nubefact'],
  [database, 'payment_gateway'],
  [database, 'webhook_signing'],
  [cdn, 'cloudfront_signing'],
];

test('Secrets replicate to us-west-2 with the DR key when DR is enabled', () => {
  for (const [source, name] of secrets) {
    const secret = block(source, `resource "aws_secretsmanager_secret" "${name}"`);
    assert.match(secret, /dynamic\s+"replica"/, name);
    assert.match(secret, /var\.enable_dr_replicas/, name);
    assert.match(secret, /region\s*=\s*"us-west-2"/, name);
    assert.match(secret, /kms_key_id\s*=\s*aws_kms_key\.dr\[0\]\.arn/, name);
  }
});

test('ECR replicates APP-01 images to us-west-2 when DR is enabled', () => {
  const replication = block(ecs, 'resource "aws_ecr_replication_configuration" "dr"');
  assert.match(replication, /count\s*=\s*var\.enable_dr_replicas/);
  assert.match(replication, /region\s*=\s*"us-west-2"/);
  assert.match(replication, /PREFIX_MATCH/);
  assert.match(replication, /local\.app_name/);
});

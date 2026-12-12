const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const bootstrapDir = path.join(__dirname, '..', 'bootstrap');

function readBootstrap(fileName) {
  return fs.readFileSync(path.join(bootstrapDir, fileName), 'utf8');
}

test('iac/bootstrap is an independent Terraform root without remote backend block', () => {
  const provider = readBootstrap('provider.tf');
  assert.doesNotMatch(provider, /\bbackend\s+"s3"\s*\{/);
  assert.match(provider, /alias\s*=\s*"dr"/);
  assert.match(provider, /region\s*=\s*var\.dr_region/);
});

test('iac/bootstrap protects Terraform state with versioning, KMS, TLS-only, and public access block', () => {
  const main = readBootstrap('main.tf');
  const outputs = readBootstrap('outputs.tf');

  assert.match(main, /resource\s+"aws_kms_key"\s+"tfstate"/);
  assert.match(main, /enable_key_rotation\s*=\s*true/);
  assert.match(main, /resource\s+"aws_s3_bucket_versioning"\s+"tfstate"[\s\S]*?status\s*=\s*"Enabled"/);
  assert.match(main, /resource\s+"aws_s3_bucket_public_access_block"\s+"tfstate"[\s\S]*?restrict_public_buckets\s*=\s*true/);
  assert.match(main, /sse_algorithm\s*=\s*"aws:kms"/);
  assert.match(main, /sid\s*=\s*"DenyNonTLS"/);
  assert.match(main, /sid\s*=\s*"DenyIncorrectEncryptionHeader"/);
  assert.match(outputs, /use_lockfile\s*=\s*true/);
});

test('iac/bootstrap supports conditional DR state replication to us-west-2 for production', () => {
  const variables = readBootstrap('variables.tf');
  const main = readBootstrap('main.tf');

  assert.match(variables, /variable\s+"enable_state_replication"[\s\S]*?default\s*=\s*false/);
  assert.match(variables, /variable\s+"dr_region"[\s\S]*?default\s*=\s*"us-west-2"/);
  assert.match(main, /resource\s+"aws_s3_bucket"\s+"tfstate_dr"[\s\S]*?provider\s*=\s*aws\.dr/);
  assert.match(main, /resource\s+"aws_s3_bucket_replication_configuration"\s+"tfstate"/);
  assert.match(main, /sse_kms_encrypted_objects\s*\{[\s\S]*?status\s*=\s*"Enabled"/);
  assert.match(main, /delete_marker_replication\s*\{[\s\S]*?status\s*=\s*"Disabled"/);
});

test('iac/bootstrap/README.md documents init, state location, controls, DR recovery, and demo exclusions', () => {
  const readme = readBootstrap('README.md');
  assert.match(readme, /Inicializaci[oó]n del bootstrap/i);
  assert.match(readme, /use_lockfile\s*=\s*true/);
  assert.match(readme, /us-west-2/);
  assert.match(readme, /fuera del stack de la demo/i);
});

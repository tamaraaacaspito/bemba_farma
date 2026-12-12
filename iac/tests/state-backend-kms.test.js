const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const repo = path.resolve(__dirname, '..', '..');
const workflowDir = path.join(repo, '.github', 'workflows');
const files = [
  ...fs.readdirSync(workflowDir).map((f) => path.join(workflowDir, f)),
  path.join(repo, 'iac', 'cicd', 'app01-build-and-deploy.proposed.yml'),
];

test('every remote backend init sends the state KMS key required by the bucket policy', () => {
  for (const file of files) {
    const text = fs.readFileSync(file, 'utf8');
    const inits = text.split('-backend-config="encrypt=true"').length - 1;
    const keys = text.split('-backend-config="kms_key_id=${{ vars.TF_STATE_KMS_KEY_ARN }}"').length - 1;
    assert.equal(keys, inits, path.relative(repo, file));
  }
  assert.match(fs.readFileSync(path.join(repo, 'iac', 'backend.hcl.example'), 'utf8'), /^kms_key_id\s*=/m);
});

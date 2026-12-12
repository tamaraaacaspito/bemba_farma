const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const repo = path.resolve(__dirname, '..', '..');
const files = [
  '.github/workflows/deploy-infra-backend.yml',
  'iac/cicd/app01-build-and-deploy.proposed.yml',
];

test('the binary plan travels through the encrypted state bucket, not GitHub artifacts', () => {
  for (const file of files) {
    const text = fs.readFileSync(path.join(repo, file), 'utf8');
    assert.doesNotMatch(text, /^\s+iac\/tfplan\s*$/m, `${file} no debe subir el plan binario como artefacto`);
    assert.match(text, /aws s3 cp iac\/tfplan "s3:\/\/\$\{\{ vars\.TF_STATE_BUCKET \}\}\/plans\/[^"]+" --sse aws:kms --sse-kms-key-id "\$\{\{ vars\.TF_STATE_KMS_KEY_ARN \}\}"/, file);
    assert.match(text, /aws s3 cp "s3:\/\/\$\{\{ vars\.TF_STATE_BUCKET \}\}\/plans\/[^"]+" iac\/tfplan/, file);
  }
});

test('plan artifacts include the hidden .build packages needed by apply', () => {
  const step = fs.readFileSync(path.join(repo, files[0]), 'utf8').split('uses: actions/upload-artifact@v4')[1].split('\n      - ')[0];
  assert.match(step, /iac\/\.build\/\*\*/, files[0]);
  assert.match(step, /include-hidden-files:\s*true/, files[0]);
});

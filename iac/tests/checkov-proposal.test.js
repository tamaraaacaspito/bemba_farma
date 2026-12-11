const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const iacDir = path.join(__dirname, '..');

test('Checkov proposal exists, enforces soft-fail=false, and does not fabricate an unreviewed baseline', () => {
  const cfg = fs.readFileSync(path.join(iacDir, '.checkov.yaml'), 'utf8');
  const workflow = fs.readFileSync(path.join(iacDir, 'cicd', 'checkov-ci.proposed.yml'), 'utf8');
  const doc = fs.readFileSync(path.join(iacDir, 'CHECKOV.md'), 'utf8');

  assert.equal(fs.existsSync(path.join(iacDir, '.checkov.baseline')), false, 'No generar baseline sin ejecutar y revisar Checkov');
  assert.match(cfg, /soft-fail:\s*false/);
  assert.match(workflow, /soft_fail:\s*false/);
  assert.match(doc, /NO se ejecut[oó]/i);

  for (const ruleId of ['CKV_AWS_136', 'CKV_AWS_117', 'CKV_AWS_91', 'CKV_AWS_2']) {
    assert.match(doc, new RegExp(ruleId), `CHECKOV.md debe documentar la excepcion existente ${ruleId}`);
  }
});

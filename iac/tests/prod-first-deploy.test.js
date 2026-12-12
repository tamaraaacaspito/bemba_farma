const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const wf = fs.readFileSync(path.resolve(__dirname, '..', '..', '.github', 'workflows', 'deploy-infra-backend.yml'), 'utf8');

test('production can run its first plan before the ECR repository exists', () => {
  assert.match(wf, /deploy_app01_image:\s*\n\s*description:[^\n]*\n\s*type: boolean/);
  const build = wf.split('  build-image:')[1].split('\n    runs-on')[0];
  assert.match(build, /inputs\.deploy_app01_image \|\| inputs\.rollback_image_digest != ''/);
  const plan = wf.split('\n  plan:')[1].split('\n    runs-on')[0];
  assert.match(plan, /needs\.build-image\.result == 'skipped'/);
  assert.match(wf, /if \[ -n "\$IMAGE_URI" \]; then/);
});

test('production apply depends only on the reviewed plan and runs even when build-image was skipped', () => {
  const apply = wf.split('\n  apply:')[1].split('\n    runs-on')[0];
  assert.match(apply, /needs: \[plan\]/);
  assert.match(apply, /always\(\)\s*&&\s*needs\.plan\.result == 'success'/);
});

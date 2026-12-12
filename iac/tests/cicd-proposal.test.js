const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const cicdDir = path.join(__dirname, '..', 'cicd');

test('APP-01 CI/CD proposal builds ARM64 image with immutable sha256 digest and delegates ECS to Terraform', () => {
  const workflow = fs.readFileSync(path.join(cicdDir, 'app01-build-and-deploy.proposed.yml'), 'utf8');
  const readme = fs.readFileSync(path.join(cicdDir, 'README.md'), 'utf8');

  assert.match(workflow, /platforms:\s*linux\/arm64/);
  assert.match(workflow, /\^sha256:\[a-f0-9\]\{64\}\$/);
  assert.match(workflow, /-var="app_image_uri=\$\{\{\s*needs\.build-image\.outputs\.image_uri\s*\}\}"/);
  assert.match(workflow, /-var='app_container_command=\[\]'/);
  assert.match(workflow, /-out=tfplan/);
  assert.match(workflow, /terraform -chdir=iac apply -input=false tfplan/);

  // El pipeline nunca compite con Terraform por la revision de tareas ECS
  assert.doesNotMatch(workflow, /aws\s+ecs\s+(register-task-definition|update-service)/);
  assert.match(readme, /ignore_changes\s*=\s*\[desired_count\]/);
  assert.match(readme, /deployment_circuit_breaker/);
});

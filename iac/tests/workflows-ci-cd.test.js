const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const repoRoot = path.resolve(__dirname, '..', '..');
const workflowsDir = path.join(repoRoot, '.github', 'workflows');
const readWorkflow = (name) => fs.readFileSync(path.join(workflowsDir, name), 'utf8');
const outputsTf = fs.readFileSync(path.join(repoRoot, 'iac', 'outputs.tf'), 'utf8');

test('all GitHub Actions workflows avoid invalid checkout@v6 and fake echo deploys', () => {
  for (const file of fs.readdirSync(workflowsDir).filter((f) => f.endsWith('.yml'))) {
    const content = readWorkflow(file);
    assert.doesNotMatch(content, /actions\/checkout@v6/, `${file} no debe usar actions/checkout@v6`);
    assert.doesNotMatch(content, /Desplegando versi[oó]n estable de Node\.js/, `${file} no debe ser placeholder`);
  }
});

test('ci-iac.yml validates iac/, iac/bootstrap/, local tests, and Checkov with soft_fail=false', () => {
  const wf = readWorkflow('ci-iac.yml');
  assert.match(wf, /terraform -chdir=iac fmt -check -recursive/);
  assert.match(wf, /terraform -chdir=iac init -backend=false/);
  assert.match(wf, /terraform -chdir=iac validate/);
  assert.match(wf, /terraform -chdir=iac\/bootstrap init -backend=false/);
  assert.match(wf, /terraform -chdir=iac\/bootstrap validate/);
  assert.match(wf, /node --test iac\/tests\/\*\.test\.js/);
  assert.match(wf, /config_file:\s*iac\/\.checkov\.yaml/);
  assert.match(wf, /soft_fail:\s*false/);
});

test('ci-backend.yml and ci-frontend.yml execute real tests and both SPA builds', () => {
  const backend = readWorkflow('ci-backend.yml');
  const frontend = readWorkflow('ci-frontend.yml');

  assert.match(backend, /working-directory:\s*backend/);
  assert.match(backend, /npm ci/);
  assert.match(backend, /npm test/);

  assert.match(frontend, /working-directory:\s*frontend/);
  assert.match(frontend, /working-directory:\s*web-ecommerce/);
  assert.match(frontend, /\/interno\/assets\//);
  assert.match(frontend, /href="\/assets\//);
});

test('backend deploy workflows use ARM64 immutable digest, separate plan/apply, and keep Terraform as sole ECS owner', () => {
  for (const file of ['deploy-staging-backend.yml', 'deploy-production-backend.yml']) {
    const wf = readWorkflow(file);
    assert.match(wf, /workflow_dispatch:/, file);
    assert.match(wf, /TF_VAR_aws_region:\s*\$\{\{\s*vars\.AWS_REGION\s*\}\}/, file);
    assert.match(wf, /concurrency:/, file);
    assert.match(wf, /platforms:\s*linux\/arm64/, file);
    assert.match(wf, /\^sha256:\[a-f0-9\]\{64\}\$/, file);
    assert.match(wf, /-var='app_container_command=\[\]'/, file);
    assert.match(wf, /-out=tfplan/, file);
    assert.match(wf, /terraform -chdir=iac apply -input=false tfplan/, file);
    assert.match(wf, /use_lockfile=true/, file);
    assert.doesNotMatch(wf, /aws\s+ecs\s+(register-task-definition|update-service)/, file);
  }

  const prod = readWorkflow('deploy-production-backend.yml');
  assert.match(prod, /refs\/heads\/main/);
  assert.match(prod, /-var-file="production\.tfvars"/);
  assert.match(prod, /TF_VAR_enable_deletion_protection:\s*"true"/);
});

test('frontend deploy workflows publish web-ecommerce to / and frontend to /interno/ with CloudFront invalidation', () => {
  assert.match(outputsTf, /output\s+"cloudfront_distribution_id"/);

  for (const file of ['deploy-stating-frontend.yml', 'deploy-production-frontend.yml']) {
    const wf = readWorkflow(file);
    assert.match(wf, /workflow_dispatch:/, file);
    assert.match(wf, /aws s3 sync web-ecommerce\/dist\//, file);
    assert.match(wf, /aws s3 sync frontend\/dist\//, file);
    assert.match(wf, /\/interno\/"/, file);
    assert.match(wf, /aws cloudfront create-invalidation/, file);
    assert.match(wf, /cloudfront_distribution_id/, file);
  }
});

test('destroy.yml supports dev and prod safely and iac/production.tfvars exists', () => {
  const destroy = readWorkflow('destroy.yml');
  const prodDeploy = readWorkflow('deploy-production-backend.yml');
  const prodVarsPath = path.join(repoRoot, 'iac', 'production.tfvars');

  assert.ok(fs.existsSync(prodVarsPath), 'Missing iac/production.tfvars');
  assert.match(prodDeploy, /TF_VAR_ses_sender_email:\s*\$\{\{\s*vars\.SES_SENDER_EMAIL\s*\}\}/);
  assert.match(destroy, /DESTROY PROD/);
  assert.match(destroy, /bembafarma\/prod\/terraform\.tfstate/);
  assert.match(destroy, /-var="enable_deletion_protection=false"/);
  assert.match(destroy, /terraform -chdir=iac apply -input=false -auto-approve/);
  assert.match(destroy, /terraform -chdir=iac destroy -input=false -auto-approve/);
});

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const repoRoot = path.resolve(__dirname, '..', '..');
const workflowsDir = path.join(repoRoot, '.github', 'workflows');
const readWorkflow = (name) => fs.readFileSync(path.join(workflowsDir, name), 'utf8');
const outputsTf = fs.readFileSync(path.join(repoRoot, 'iac', 'outputs.tf'), 'utf8');

test('GitHub Actions workflows are consolidated into 5 clean pipelines without legacy typos', () => {
  const files = fs.readdirSync(workflowsDir).filter((f) => f.endsWith('.yml')).sort();
  assert.deepEqual(files, [
    'ci.yml',
    'deploy-frontends.yml',
    'deploy-infra-backend.yml',
    'destroy.yml',
    'verify-oidc.yml',
  ]);
});

test('all GitHub Actions workflows avoid invalid checkout@v6 and fake echo deploys', () => {
  for (const file of fs.readdirSync(workflowsDir).filter((f) => f.endsWith('.yml'))) {
    const content = readWorkflow(file);
    assert.doesNotMatch(content, /actions\/checkout@v6/, `${file} no debe usar actions/checkout@v6`);
    assert.doesNotMatch(content, /Desplegando versi[oó]n estable de Node\.js/, `${file} no debe ser placeholder`);
  }
});

test('ci.yml validates iac/, iac/bootstrap/, local tests, Checkov (soft_fail=false), backend tests, and both SPA builds', () => {
  const wf = readWorkflow('ci.yml');
  assert.match(wf, /terraform -chdir=iac fmt -check -recursive/);
  assert.match(wf, /terraform -chdir=iac init -backend=false/);
  assert.match(wf, /terraform -chdir=iac validate/);
  assert.match(wf, /terraform -chdir=iac\/bootstrap init -backend=false/);
  assert.match(wf, /terraform -chdir=iac\/bootstrap validate/);
  assert.match(wf, /node --test iac\/tests\/\*\.test\.js/);
  assert.match(wf, /python3 -B -m unittest discover -s iac\/tests -p "test_\*\.py" -v/);
  assert.match(wf, /config_file:\s*iac\/\.checkov\.yaml/);
  assert.match(wf, /soft_fail:\s*false/);

  assert.match(wf, /working-directory:\s*backend/);
  assert.match(wf, /npm ci/);
  assert.match(wf, /npm test/);

  assert.match(wf, /working-directory:\s*frontend/);
  assert.match(wf, /working-directory:\s*web-ecommerce/);
  assert.match(wf, /\/interno\/assets\//);
  assert.match(wf, /href="\/assets\//);
});

test('deploy-infra-backend.yml handles dev and prod with ARM64 immutable digest, separate plan/apply, and Terraform as sole ECS owner', () => {
  const wf = readWorkflow('deploy-infra-backend.yml');
  assert.match(wf, /workflow_dispatch:/);
  assert.match(wf, /environment:\s*\n[\s\S]*?- dev\s*\n\s*- prod/);
  assert.match(wf, /refs\/heads\/development/);
  assert.match(wf, /refs\/heads\/main/);
  assert.match(wf, /environment:\s*\$\{\{\s*inputs\.environment == 'prod' && 'prod-plan' \|\| 'dev'\s*\}\}/);
  assert.match(wf, /environment:\s*\$\{\{\s*inputs\.environment\s*\}\}/);
  assert.match(wf, /TF_VAR_aws_region:\s*\$\{\{\s*vars\.AWS_REGION\s*\}\}/);
  assert.match(wf, /TF_VAR_ses_sender_email:\s*\$\{\{\s*vars\.SES_SENDER_EMAIL\s*\}\}/);
  assert.match(wf, /TF_VAR_enable_deletion_protection:\s*\$\{\{\s*inputs\.environment == 'prod' && 'true' \|\| 'false'\s*\}\}/);
  assert.match(wf, /concurrency:/);
  assert.match(wf, /platforms:\s*linux\/arm64/);
  assert.match(wf, /\^sha256:\[a-f0-9\]\{64\}\$/);
  assert.match(wf, /-var-file="production\.tfvars"/);
  assert.match(wf, /-var='app_container_command=\[\]'/);
  assert.match(wf, /-out=tfplan/);
  assert.match(wf, /terraform -chdir=iac apply -input=false tfplan/);
  assert.match(wf, /lab09\/dev\/terraform\.tfstate/);
  assert.match(wf, /bembafarma\/prod\/terraform\.tfstate/);
  assert.match(wf, /use_lockfile=true/);
  assert.doesNotMatch(wf, /aws\s+ecs\s+(register-task-definition|update-service)/);
});

test('deploy-frontends.yml publishes web-ecommerce to / and frontend to /interno/ with CloudFront invalidation for dev and prod', () => {
  assert.match(outputsTf, /output\s+"cloudfront_distribution_id"/);

  const wf = readWorkflow('deploy-frontends.yml');
  assert.match(wf, /workflow_dispatch:/);
  assert.match(wf, /refs\/heads\/development/);
  assert.match(wf, /refs\/heads\/main/);
  assert.match(wf, /lab09\/dev\/terraform\.tfstate/);
  assert.match(wf, /bembafarma\/prod\/terraform\.tfstate/);
  assert.match(wf, /aws s3 sync web-ecommerce\/dist\//);
  assert.match(wf, /aws s3 sync frontend\/dist\//);
  assert.match(wf, /\/interno\/"/);
  assert.match(wf, /aws cloudfront create-invalidation/);
  assert.match(wf, /cloudfront_distribution_id/);
});

test('destroy.yml and verify-oidc.yml support multiple environments safely and iac/production.tfvars exists', () => {
  const destroy = readWorkflow('destroy.yml');
  const verify = readWorkflow('verify-oidc.yml');
  const prodVarsPath = path.join(repoRoot, 'iac', 'production.tfvars');

  assert.ok(fs.existsSync(prodVarsPath), 'Missing iac/production.tfvars');
  assert.match(destroy, /DESTROY PROD/);
  assert.match(destroy, /bembafarma\/prod\/terraform\.tfstate/);
  assert.match(destroy, /-var="enable_deletion_protection=false"/);
  assert.match(destroy, /terraform -chdir=iac apply -input=false -auto-approve/);
  assert.match(destroy, /terraform -chdir=iac destroy -input=false -auto-approve/);

  assert.match(verify, /workflow_dispatch:/);
  assert.match(verify, /prod-plan/);
  assert.match(verify, /aws sts get-caller-identity/);
});

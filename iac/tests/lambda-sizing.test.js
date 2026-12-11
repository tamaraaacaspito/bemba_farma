const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const iac = path.resolve(__dirname, '..');
const variables = fs.readFileSync(path.join(iac, 'variables.tf'), 'utf8');
const compute = fs.readFileSync(path.join(iac, 'compute.tf'), 'utf8');
const profile = fs.readFileSync(path.join(iac, 'production.tfvars.example'), 'utf8');

const expectedDev = [[256, 29], [512, 300], [256, 50], [256, 55], [256, 55], [256, 55], [256, 55], [256, 240]];
const expectedProd = [[512, 15], [2048, 600], [1024, 50], [512, 55], [512, 45], [512, 45], [1024, 45], [1024, 120]];

function values(source, id) {
  const line = source.match(new RegExp(`\\b${id}\\s*=\\s*\\{\\s*memory_size\\s*=\\s*(\\d+)\\s*,?\\s*timeout\\s*=\\s*(\\d+)\\s*\\}`));
  assert.ok(line, `Faltan los valores de ${id}`);
  return [Number(line[1]), Number(line[2])];
}

test('Perfiles conservan valores dev y aplican valores de produccion aprobados', () => {
  for (let i = 1; i <= 8; i++) {
    const id = `l0${i}`;
    assert.deepEqual(values(variables, id), expectedDev[i - 1]);
    assert.deepEqual(values(profile, id), expectedProd[i - 1]);
    const resource = compute.split(`resource "aws_lambda_function" "${id}"`)[1]?.split('\n}')[0];
    assert.ok(resource, `Falta Lambda ${id}`);
    assert.match(resource, new RegExp(`memory_size\\s*=\\s*var\\.lambda_sizing\\.${id}\\.memory_size`));
    assert.match(resource, new RegExp(`timeout\\s*=\\s*var\\.lambda_sizing\\.${id}\\.timeout`));
  }
});

test('Las restricciones vinculan los timeouts a API y a la visibilidad real SQS', () => {
  assert.match(variables, /var\.lambda_sizing\.l01\.timeout\s*<=\s*29/);
  assert.match(compute, /aws_sqs_queue\.comprobantes\.visibility_timeout_seconds\s*>=\s*6\s*\*\s*var\.lambda_sizing\.l03\.timeout/);
  assert.match(compute, /aws_sqs_queue\.notificaciones\.visibility_timeout_seconds\s*>=\s*6\s*\*\s*var\.lambda_sizing\.l04\.timeout\s*\+\s*local\.l04_batching_window_seconds/);
  assert.match(compute, /maximum_batching_window_in_seconds\s*=\s*local\.l04_batching_window_seconds/);
});

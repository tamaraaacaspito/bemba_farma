const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const api = fs.readFileSync(path.join(root, 'api.tf'), 'utf8');
const auth = fs.readFileSync(path.join(root, 'auth.tf'), 'utf8');
const scope = 'aws.cognito.signin.user.admin';

test('Protected APP-01 routes require the access token scope', () => {
  const routes = api.split('app01_proxy_routes = {')[1].split('app01_options_routes')[0];
  const clientes = routes.split('clientes = {')[1].split('}')[0];
  const gestion = routes.split('gestion = {')[1].split('}')[0];
  const publico = routes.split('publico = {')[1].split('}')[0];

  assert.match(clientes, new RegExp(`scopes\\s*=\\s*\\["${scope}"\\]`));
  assert.match(gestion, new RegExp(`scopes\\s*=\\s*\\["${scope}"\\]`));
  assert.match(publico, /scopes\s*=\s*null/);

  const method = api.split('resource "aws_api_gateway_method" "app01_proxy"')[1].split('resource ')[0];
  assert.match(method, /authorization_scopes\s*=\s*each\.value\.scopes/);
});

test('Both app clients can obtain the access token scope', () => {
  const scopes = auth.match(/allowed_oauth_scopes\s*=\s*\[[^\]]*\]/g);
  assert.equal(scopes.length, 2);
  for (const value of scopes) assert.ok(value.includes(`"${scope}"`));
});

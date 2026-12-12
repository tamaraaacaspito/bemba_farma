const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const security = fs.readFileSync(path.resolve(__dirname, '..', 'security.tf'), 'utf8');

function acl(name) {
  return security.split(`resource "aws_wafv2_web_acl" "${name}"`)[1].split('\nresource ')[0];
}

function rule(body, name) {
  const part = body.split(`name     = "${name}"`)[1];
  assert.ok(part, `falta la regla ${name}`);
  return part.split('visibility_config')[0];
}

test('regional WAF rate-limits all public traffic except the payment webhook', () => {
  const r = rule(acl('regional'), 'RatePublic');
  assert.match(r, /limit\s*=\s*var\.waf_public_rate_limit/);
  assert.match(r, /not_statement[\s\S]*regex_string\s*=\s*"\(\^\|\/\)webhooks\(\/\|\$\)"/);
});

test('global WAF rate-limits every CloudFront request per IP', () => {
  const r = rule(acl('global'), 'RatePublic');
  assert.match(r, /limit\s*=\s*var\.waf_public_rate_limit/);
  assert.doesNotMatch(r, /scope_down_statement/);
});

test('public rate limit is a validated variable above the internal limit', () => {
  const v = security.split('variable "waf_public_rate_limit"')[1].split('\n}')[0];
  assert.match(v, /default\s*=\s*5000\b/);
  assert.match(v, /validation/);
});

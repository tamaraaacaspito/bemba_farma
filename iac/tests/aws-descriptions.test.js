const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const restricted = /^resource "aws_(security_group|security_group_rule|vpc_security_group_ingress_rule|vpc_security_group_egress_rule|wafv2_web_acl)"/;

const wafDescription = /^[\w+=:#@/\-,.][\w+=:#@/\-,.\s]+[\w+=:#@/\-,.]$/;

test('security group and WAF descriptions use characters AWS accepts', () => {
  for (const file of fs.readdirSync(root).filter((name) => name.endsWith('.tf'))) {
    let resource = null;
    fs.readFileSync(path.join(root, file), 'utf8').split('\n').forEach((line, index) => {
      if (line.startsWith('resource ')) resource = restricted.test(line) ? line : null;
      if (line === '}') resource = null;
      const match = resource && line.match(/^\s*description\s*=\s*"(.*)"/);
      if (!match) return;
      assert.match(match[1], /^[\x20-\x7E]*$/, `${file}:${index + 1}`);
      if (resource.includes('wafv2_web_acl')) assert.match(match[1], wafDescription, `${file}:${index + 1}`);
    });
  }
});

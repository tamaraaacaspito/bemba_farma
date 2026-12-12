const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const cdn = fs.readFileSync(path.resolve(__dirname, '..', 'cdn.tf'), 'utf8');

function loadHandler() {
  const block = cdn.split('resource "aws_cloudfront_function" "docs_rewrite"')[1];
  assert.ok(block, 'falta aws_cloudfront_function.docs_rewrite');
  const code = block.split('<<-JS')[1].split(/^\s*JS$/m)[0];
  return new Function(`${code}; return handler;`)();
}

test('docs_rewrite removes the public route prefix so CloudFront reaches the S3 key', () => {
  const handler = loadHandler();
  const cases = {
    '/docs/clientes/comprobantes/B001-1.pdf': '/comprobantes/B001-1.pdf',
    '/docs/gestion/guias/T001-9.pdf': '/guias/T001-9.pdf',
    '/documentos-clientes/comprobantes/a.pdf': '/comprobantes/a.pdf',
    '/documentos-internos/evidencias/x.jpg': '/evidencias/x.jpg',
  };
  for (const [uri, expected] of Object.entries(cases)) {
    assert.equal(handler({ request: { uri } }).uri, expected, uri);
  }
});

test('document behaviors use docs_rewrite when signing is configured and deny otherwise', () => {
  const behavior = cdn.split('"/documentos-internos/*"')[1].split('forwarded_values')[0];
  assert.match(behavior, /aws_cloudfront_function\.docs_rewrite\.arn/);
  assert.match(behavior, /aws_cloudfront_function\.deny_documents\.arn/);
});

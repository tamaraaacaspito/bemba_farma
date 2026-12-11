const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const repoRoot = path.resolve(__dirname, '..', '..');
const frontendVite = fs.readFileSync(path.join(repoRoot, 'frontend', 'vite.config.js'), 'utf8');
const frontendHtml = fs.readFileSync(path.join(repoRoot, 'frontend', 'index.html'), 'utf8');
const frontendApp = fs.readFileSync(path.join(repoRoot, 'frontend', 'src', 'App.jsx'), 'utf8');
const frontendApi = fs.readFileSync(path.join(repoRoot, 'frontend', 'src', 'services', 'api.js'), 'utf8');
const frontendInv = fs.readFileSync(path.join(repoRoot, 'frontend', 'src', 'pages', 'Inventario.jsx'), 'utf8');
const frontendNginx = fs.readFileSync(path.join(repoRoot, 'frontend', 'nginx.conf'), 'utf8');
const webVite = fs.readFileSync(path.join(repoRoot, 'web-institucional', 'vite.config.js'), 'utf8');
const cdn = fs.readFileSync(path.join(repoRoot, 'iac', 'cdn.tf'), 'utf8');

test('frontend (sistema de gestion) builds and routes under /interno/', () => {
  assert.match(frontendHtml, /Sistema de Gesti/i);
  assert.match(frontendVite, /base\s*:\s*['"]\/interno\/['"]/);
  assert.match(frontendHtml, /%BASE_URL%favicon\.svg/);
  assert.match(frontendApp, /<BrowserRouter\s+basename=\{routerBasename\}>/);
  assert.doesNotMatch(frontendApi, /window\.location\.href\s*=\s*['"]\/login['"]/);
  assert.match(frontendApi, /import\.meta\.env\.BASE_URL/);
  assert.doesNotMatch(frontendInv, /window\.location\.href\s*=\s*['"]\/kardex['"]/);
  assert.match(frontendNginx, /location \/interno\//);
});

test('web-institucional (tienda publica) builds at root / and matches CloudFront SPA rewrite', () => {
  assert.match(webVite, /base\s*:\s*['"]\/['"]/);
  assert.match(cdn, /request\.uri\s*=\s*'\/interno\/index\.html'/);
  assert.match(cdn, /request\.uri\s*=\s*'\/index\.html'/);
});

import { defineConfig } from 'vite'

// Tienda publica servida en la raiz "/" desde CloudFront -> S3 web_ecommerce.
export default defineConfig({
  base: '/',
})

import { resolve } from 'node:path';
import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';

/**
 * Eliminates 1.28 MB of duplicate Draco decoder files emitted into dist/assets/
 * by three/examples/jsm/loaders/DRACOLoader.js top-level `new URL(...)` expressions.
 * DockFlowStage explicitly loads the single shared glTF WASM decoder from `public/draco/`.
 */
function stripUnusedDracoUrls(): Plugin {
  return {
    name: 'strip-unused-draco-urls',
    transform(code, id) {
      if (!id.includes('DRACOLoader')) return null;
      const cleaned = code.replace(
        /new URL\(\s*['"]\.\.\/libs\/draco\/[^'"]+['"]\s*,\s*import\.meta\.url\s*\)\.toString\(\)/g,
        '""'
      );
      return cleaned !== code ? { code: cleaned, map: null } : null;
    },
  };
}

export default defineConfig({
  base: process.env.VITE_BASE_PATH || './',
  plugins: [react(), stripUnusedDracoUrls()],
  server: {
    host: '127.0.0.1',
    port: 5179,
    strictPort: false,
  },
  build: {
    target: 'es2022',
    assetsInlineLimit: 0,
    modulePreload: { polyfill: false },
    rollupOptions: {
      input: {
        main: resolve(import.meta.dirname, 'index.html'),
        preview: resolve(import.meta.dirname, 'preview.html'),
      },
      output: {
        manualChunks(id) {
          if (id.includes('node_modules/three/')) return 'three';
          if (id.includes('node_modules/react/') || id.includes('node_modules/react-dom/')) {
            return 'react-vendor';
          }
          return undefined;
        },
      },
    },
  },
});

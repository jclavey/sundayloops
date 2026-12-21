import { defineConfig, type Plugin } from 'vite'
import { svelte } from '@sveltejs/vite-plugin-svelte'
import { cpSync, createReadStream, existsSync, rmSync, statSync } from 'node:fs'
import { join, normalize, sep } from 'node:path'
import { fileURLToPath } from 'node:url'

// The renderer checks' scenes (checks/scenes: settings, and Metal's reference
// frames, about 180 MB) are served at /scenes in development, and copied into
// the build only for a check build (SUNDAYLOOPS_CHECK_BUILD=1), so the app
// itself doesn't carry them.
const scenes = fileURLToPath(new URL('./checks/scenes', import.meta.url))

function checkScenes(): Plugin {
  return {
    name: 'sundayloops-check-scenes',
    configureServer(server) {
      server.middlewares.use('/scenes', (req, res, next) => {
        const file = normalize(join(scenes, decodeURIComponent((req.url ?? '').split('?')[0])))
        if (!file.startsWith(scenes + sep) || !existsSync(file) || !statSync(file).isFile()) return next()
        createReadStream(file).pipe(res)
      })
    },
    writeBundle(options) {
      if (process.env.SUNDAYLOOPS_CHECK_BUILD) cpSync(scenes, join(options.dir!, 'scenes'), {
        recursive: true, dereference: true,
        // Only the spike's scenes: the parity corpus (folders with a project.json, and its list)
        // is read from disk with the scenes= argument, never bundled.
        filter: (src) => !existsSync(join(src, 'project.json')) && !src.endsWith(sep + 'scenes.json'),
      })
    },
  }
}

// The sprite library (public/sprite-library) is served in development but left
// out of the build: the app bundles it once as a resource (tauri.conf.json) and
// reads it from disk, as the page in dist is embedded in each architecture's
// executable, twice in the universal Mac app.
function spriteLibraryAsResource(): Plugin {
  return {
    name: 'sundayloops-sprite-library',
    apply: 'build',
    writeBundle(options) { rmSync(join(options.dir!, 'sprite-library'), { recursive: true, force: true }) },
  }
}

// Tauri expects a fixed port and wants Vite's output left on screen.
export default defineConfig({
  plugins: [svelte(), checkScenes(), spriteLibraryAsResource()],
  clearScreen: false,
  server: { port: 5173, strictPort: true },
})

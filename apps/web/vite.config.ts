import { defineConfig } from "vite"
import { tanstackStart } from "@tanstack/react-start/plugin/vite"
import viteReact from "@vitejs/plugin-react"
import tailwindcss from "@tailwindcss/vite"
import { cloudflare } from "@cloudflare/vite-plugin"
import { sentryTanstackStart } from "@sentry/tanstackstart-react/vite"

// Workers Builds names the branch it is building, and every branch but `main` deploys as a preview. A web preview calls
// its branch's API preview on workers.dev (src/lib/api/api-base.ts), which a Worker of the same account can only fetch
// with this flag (error 1042 without it). Production is left as it is: the flag would reroute its calls to the API,
// which sits on the site's own zone.
const branch = process.env.WORKERS_CI_BRANCH
const isPreviewBuild = Boolean(branch) && branch !== "main"

export default defineConfig({
  // The hoisted TanStack packages would otherwise load the root React (the mobile app's version) next to this app's.
  resolve: { tsconfigPaths: true, dedupe: ["react", "react-dom"] },
  // The sitemap's `lastmod` (the day the site was built), the id that keys edge-cached pages to this build, and the
  // branch of a preview build: how a preview finds its API preview from a URL that does not name the branch.
  define: {
    __BUILD_DATE__: JSON.stringify(new Date().toISOString().slice(0, 10)),
    __BUILD_ID__: JSON.stringify(Date.now().toString(36)),
    __PREVIEW_BRANCH__: JSON.stringify(isPreviewBuild ? branch : ""),
  },
  // The Cloudflare plugin runs the SSR environment in workerd (dev and preview) and emits the Worker + static assets on build.
  plugins: [
    cloudflare({
      viteEnvironment: { name: "ssr" },
      // Merged into wrangler.jsonc: array values are appended to the ones there.
      config: isPreviewBuild ? { compatibility_flags: ["global_fetch_strictly_public"] } : undefined,
    }),
    tailwindcss(),
    tanstackStart(),
    viteReact(),
    // Uploads source maps when the build has a SENTRY_AUTH_TOKEN. Wrangler uploads the Worker's maps too, so only the
    // browser's are deleted after upload, keeping them off the public site.
    sentryTanstackStart({
      org: "better-rail",
      project: "web",
      autoInstrumentMiddleware: false,
      telemetry: false,
      sourcemaps: { filesToDeleteAfterUpload: ["./dist/client/**/*.map"] },
    }),
  ],
})

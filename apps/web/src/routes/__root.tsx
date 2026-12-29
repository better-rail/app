import { HeadContent, Outlet, Scripts, createRootRouteWithContext, useMatches } from "@tanstack/react-router"
import type { QueryClient } from "@tanstack/react-query"
import type { ReactNode } from "react"
import appCss from "../styles.css?url"
import heeboHebrew from "../fonts/Heebo-hebrew.woff2?url"
import heeboLatin from "../fonts/Heebo-latin.woff2?url"
import { defaultLocale, dir, htmlLang, isLocale, type Locale } from "@/i18n"
import { POSTHOG_SNIPPET } from "@/lib/analytics"
import { APP_STORE_ID, SITE_NAME } from "@/lib/seo"
import { RouteAnnouncer } from "@/components/route-announcer"

interface RouterContext {
  queryClient: QueryClient
}

/** Applies the dark class before first paint from the stored override, else the OS setting; re-applies on changes. */
const THEME_SCRIPT = `(function(){try{var k='better-rail:theme',m=window.matchMedia('(prefers-color-scheme: dark)');var a=function(){var s=null;try{s=JSON.parse(localStorage.getItem(k))}catch(e){}var d=s==='dark'||(s!=='light'&&m.matches);document.documentElement.classList.toggle('dark',d);var t=document.getElementById('theme-color-override');if(s!=='dark'&&s!=='light'){if(t)t.remove();return}if(!t){t=document.createElement('meta');t.id='theme-color-override';t.name='theme-color';document.head.prepend(t)}t.content=d?'#000000':'#f2f2f7'};a();m.addEventListener('change',a);window.addEventListener('better-rail:storage',a);window.addEventListener('storage',a)}catch(e){}})();`

export const Route = createRootRouteWithContext<RouterContext>()({
  head: () => ({
    meta: [
      { charSet: "utf-8" },
      { name: "viewport", content: "width=device-width, initial-scale=1, viewport-fit=cover" },
      { title: SITE_NAME },
      { name: "theme-color", content: "#f2f2f7", media: "(prefers-color-scheme: light)" },
      { name: "theme-color", content: "#000000", media: "(prefers-color-scheme: dark)" },
      { name: "apple-itunes-app", content: `app-id=${APP_STORE_ID}` },
      { name: "application-name", content: SITE_NAME },
      { name: "apple-mobile-web-app-title", content: SITE_NAME },
      { name: "format-detection", content: "telephone=no" },
    ],
    links: [
      { rel: "stylesheet", href: appCss },
      { rel: "preload", as: "font", type: "font/woff2", href: heeboHebrew, crossOrigin: "anonymous" },
      { rel: "preload", as: "font", type: "font/woff2", href: heeboLatin, crossOrigin: "anonymous" },
      { rel: "apple-touch-icon", sizes: "180x180", href: "/assets/favicon/apple-touch-icon.png" },
      { rel: "icon", type: "image/svg+xml", sizes: "any", href: "/assets/favicon/favicon.svg" },
      { rel: "icon", type: "image/png", sizes: "96x96", href: "/assets/favicon/favicon-96x96.png" },
      { rel: "icon", type: "image/png", sizes: "32x32", href: "/assets/favicon/favicon-32x32.png" },
      { rel: "icon", type: "image/png", sizes: "16x16", href: "/assets/favicon/favicon-16x16.png" },
      { rel: "manifest", href: "/site.webmanifest" },
    ],
    scripts: [{ children: THEME_SCRIPT }, ...(import.meta.env.PROD ? [{ children: POSTHOG_SNIPPET }] : [])],
  }),
  shellComponent: RootDocument,
  component: Outlet,
})

/** The current locale is owned by the `{-$locale}` layout; the shell reads it off the matched routes. */
function useDocumentLocale(): Locale {
  const matches = useMatches()
  for (const match of matches) {
    const context = match.context as { locale?: unknown } | undefined
    if (context && isLocale(context.locale)) return context.locale
  }
  return defaultLocale
}

function RootDocument({ children }: { children: ReactNode }) {
  const locale = useDocumentLocale()
  return (
    <html lang={htmlLang(locale)} dir={dir(locale)} suppressHydrationWarning>
      <head>
        <HeadContent />
      </head>
      <body>
        {children}
        <RouteAnnouncer />
        <Scripts />
      </body>
    </html>
  )
}

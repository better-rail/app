import { ogLocale, localePath, type Locale } from "@/i18n"

export const SITE_URL = "https://better-rail.co.il"
export const SITE_NAME = "Better Rail"
export const TWITTER_HANDLE = "@better_rail"
export const DEFAULT_OG_IMAGE = `${SITE_URL}/assets/images/og-image-he.png`
export const APP_STORE_URL = "https://apps.apple.com/il/app/better-rail/id1562982976"
export const PLAY_STORE_URL = "https://play.google.com/store/apps/details?id=com.betterrail"
export const GITHUB_URL = "https://github.com/better-rail/app"
export const DISCORD_URL = "https://discord.gg/uJ65ABeQsh"
export const TWITTER_URL = "https://www.x.com/better_rail"
export const FEEDBACK_EMAIL = "feedback@better-rail.co.il"
export const APP_STORE_ID = "1562982976"

/** Stripe's tip page. Stripe carries the utm tags over to the thank-you page. */
export const supportUrl = (locale: Locale, source: "footer" | "lawsuit") =>
  `https://buy.stripe.com/9B67sLc1oaw41mN2tQfw400?locale=${locale}&utm_source=website&utm_content=${source}`

/** Canonical URL on `better-rail.co.il` — for anything crawlers read (canonicals, hreflang, structured data, sitemaps). */
export const absoluteUrl = (path: string) => (path.startsWith("http") ? path : `${SITE_URL}${path}`)

/**
 * Absolute URL on the origin the page is actually served from, so links people share and copy point back at the
 * site they are on (a preview deploy, a local dev server). Falls back to the canonical origin while rendering on
 * the server, where there is nothing to read it from.
 */
export const originUrl = (path: string) =>
  typeof window === "undefined" ? absoluteUrl(path) : new URL(path, window.location.origin).toString()

type MetaTag = Record<string, string>
type LinkTag = Record<string, string>

export interface PageSeo {
  title: string
  description: string
  /** Site path without locale prefix, e.g. `/routes/3700/3500` */
  path: string
  locale: Locale
  /** When false the page has no English/Hebrew twin and no hreflang alternates are emitted */
  localized?: boolean
  image?: string
  twitterImage?: string
  imageAlt?: string
  type?: "website" | "article"
  noindex?: boolean
  publishedTime?: string
  author?: string
}

/** Builds the `meta` + `links` arrays for a route's `head()`, including canonical and hreflang. */
export function pageHead(seo: PageSeo): { meta: MetaTag[]; links: LinkTag[] } {
  const canonical = absoluteUrl(localePath(seo.locale, seo.path))
  const image = absoluteUrl(seo.image ?? DEFAULT_OG_IMAGE)
  const twitterImage = absoluteUrl(seo.twitterImage ?? seo.image ?? DEFAULT_OG_IMAGE)

  const meta: MetaTag[] = [
    { title: seo.title },
    { name: "description", content: seo.description },
    { property: "og:title", content: seo.title },
    { property: "og:description", content: seo.description },
    { property: "og:url", content: canonical },
    { property: "og:type", content: seo.type ?? "website" },
    { property: "og:site_name", content: SITE_NAME },
    { property: "og:locale", content: ogLocale(seo.locale) },
    { property: "og:image", content: image },
    // Every image the site offers is 1200×630, so scrapers can lay the large card out before fetching it.
    { property: "og:image:width", content: "1200" },
    { property: "og:image:height", content: "630" },
    { name: "twitter:card", content: "summary_large_image" },
    { name: "twitter:site", content: TWITTER_HANDLE },
    { name: "twitter:title", content: seo.title },
    { name: "twitter:description", content: seo.description },
    { name: "twitter:image", content: twitterImage },
  ]

  if (seo.imageAlt) {
    meta.push({ property: "og:image:alt", content: seo.imageAlt }, { name: "twitter:image:alt", content: seo.imageAlt })
  }
  if (seo.noindex) meta.push({ name: "robots", content: "noindex, nofollow" })
  if (seo.publishedTime) meta.push({ property: "article:published_time", content: seo.publishedTime })
  if (seo.author) meta.push({ name: "author", content: seo.author }, { property: "article:author", content: seo.author })
  if (seo.localized !== false) {
    const otherLocale: Locale = seo.locale === "he" ? "en" : "he"
    meta.push({ property: "og:locale:alternate", content: ogLocale(otherLocale) })
  }

  const links: LinkTag[] = [{ rel: "canonical", href: canonical }]
  if (seo.localized !== false) {
    links.push(
      { rel: "alternate", hrefLang: "he", href: absoluteUrl(localePath("he", seo.path)) },
      { rel: "alternate", hrefLang: "en", href: absoluteUrl(localePath("en", seo.path)) },
      { rel: "alternate", hrefLang: "x-default", href: absoluteUrl(localePath("he", seo.path)) },
    )
  }

  return { meta, links }
}

/** Serialises structured data for a `<script type="application/ld+json">` tag. `<` is escaped so it can never close the script. */
export function jsonLd(data: object | object[]): { type: string; children: string } {
  return { type: "application/ld+json", children: JSON.stringify(data).replace(/</g, "\\u003c") }
}

export function organizationJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "Organization",
    name: SITE_NAME,
    alternateName: "בטר רייל",
    url: SITE_URL,
    logo: `${SITE_URL}/assets/favicon/icon-original.png`,
    email: FEEDBACK_EMAIL,
    sameAs: [GITHUB_URL, TWITTER_URL, APP_STORE_URL, PLAY_STORE_URL],
  }
}

export function websiteJsonLd(locale: Locale) {
  return {
    "@context": "https://schema.org",
    "@type": "WebSite",
    name: SITE_NAME,
    url: absoluteUrl(localePath(locale, "/")),
    inLanguage: locale === "he" ? "he-IL" : "en",
    publisher: { "@type": "Organization", name: SITE_NAME, url: SITE_URL },
  }
}

export function mobileAppJsonLd(locale: Locale) {
  return {
    "@context": "https://schema.org",
    "@type": "MobileApplication",
    name: SITE_NAME,
    operatingSystem: "iOS, Android",
    applicationCategory: "TravelApplication",
    inLanguage: locale === "he" ? "he-IL" : "en",
    offers: { "@type": "Offer", price: "0", priceCurrency: "ILS" },
    installUrl: [APP_STORE_URL, PLAY_STORE_URL],
    author: { "@type": "Organization", name: SITE_NAME, url: SITE_URL },
  }
}

export function breadcrumbJsonLd(items: Array<{ name: string; path: string }>, locale: Locale) {
  return {
    "@context": "https://schema.org",
    "@type": "BreadcrumbList",
    itemListElement: items.map((item, index) => ({
      "@type": "ListItem",
      position: index + 1,
      name: item.name,
      item: absoluteUrl(localePath(locale, item.path)),
    })),
  }
}

/**
 * Browser: always revalidate. Edge (`src/server.ts`): serve the cached response for `sMaxAge` seconds and refresh it in the
 * background for `swr` more.
 */
export function cacheHeaders(sMaxAge: number, swr: number): Record<string, string> {
  return {
    "Cache-Control": "public, max-age=0, must-revalidate",
    "CDN-Cache-Control": `public, s-maxage=${sMaxAge}, stale-while-revalidate=${swr}`,
  }
}

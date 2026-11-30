import { createFileRoute } from "@tanstack/react-router";
import { publicSiteOrigin } from "@/lib/ops/origin.server";
import { sitemapStaticPaths } from "@/lib/config/private-mode";

// Internal-only platform (roadmap-v2 Phase 1): the sitemap lists the landing
// and legal pages only. It makes no database call, so it behaves the same
// before and after 20261015090000_private_lockdown_anon.sql removes anon reads.
// Instrument, market and company pages are signed-in only and never listed.

export const Route = createFileRoute("/sitemap.xml")({
  server: {
    handlers: {
      GET: async () => {
        // Always the canonical public host, whichever host served the request.
        const origin = publicSiteOrigin();
        const now = new Date().toISOString();
        const urls = sitemapStaticPaths(true)
          .map((p) => `  <url><loc>${origin}${p}</loc><lastmod>${now}</lastmod></url>`)
          .join("\n");
        const body = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${urls}
</urlset>
`;
        return new Response(body, {
          headers: {
            "content-type": "application/xml; charset=utf-8",
            "cache-control": "public, max-age=3600",
          },
        });
      },
    },
  },
});

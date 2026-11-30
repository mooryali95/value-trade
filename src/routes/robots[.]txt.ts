import { createFileRoute } from "@tanstack/react-router";
import { publicSiteOrigin } from "@/lib/ops/origin.server";
import { robotsTxtBody } from "@/lib/config/private-mode";

export const Route = createFileRoute("/robots.txt")({
  server: {
    handlers: {
      GET: async () =>
        new Response(robotsTxtBody(publicSiteOrigin()), {
          headers: {
            "content-type": "text/plain; charset=utf-8",
            "cache-control": "public, max-age=3600",
            "x-robots-tag": "noindex, nofollow",
          },
        }),
    },
  },
});

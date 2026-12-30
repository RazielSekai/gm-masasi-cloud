import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const SOURCE_URL =
  "https://raw.githubusercontent.com/RazielSekai/gm-masasi-cloud/main/s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html";
const SOURCE_PATH =
  "s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html";

const commonHeaders = {
  "x-content-type-options": "nosniff",
  "referrer-policy": "strict-origin-when-cross-origin",
  "cache-control": "public, max-age=60, s-maxage=300, stale-while-revalidate=600",
};

type CachedPage = {
  html: string;
  etag: string | null;
  fetchedAt: number;
  sourceLastModified: string | null;
};

let cachedPage: CachedPage | null = null;

async function loadPage(forceRefresh = false): Promise<CachedPage> {
  if (!forceRefresh && cachedPage && Date.now() - cachedPage.fetchedAt < 60_000) {
    return cachedPage;
  }

  const upstream = await fetch(SOURCE_URL, {
    method: "GET",
    headers: { accept: "text/html", "user-agent": "GM-Masasi-Publisher/1.0" },
    redirect: "follow",
    signal: AbortSignal.timeout(25_000),
  });

  if (!upstream.ok) {
    throw new Error("GitHub source returned HTTP " + upstream.status);
  }

  const originalHtml = await upstream.text();
  const normalized = originalHtml.trimStart().toLowerCase();
  if (!normalized.startsWith("<!doctype html") || originalHtml.length < 1_000_000) {
    throw new Error("GitHub source did not contain the expected standalone HTML document");
  }

  // Supabase email verification must return to this nested app URL, not the project root.
  const redirectPattern = "emailRedirectTo:window.location.origin+'/'";
  const redirectReplacement = "emailRedirectTo:window.location.href.split('#')[0]";
  const redirectCount = originalHtml.split(redirectPattern).length - 1;
  const html = redirectCount === 1
    ? originalHtml.replace(redirectPattern, redirectReplacement)
    : originalHtml;

  if (!html.includes("s02_dodge_action_v1")) {
    throw new Error("Source validation failed: the Siper Al action RPC is missing");
  }

  const page: CachedPage = {
    html,
    etag: upstream.headers.get("etag"),
    fetchedAt: Date.now(),
    sourceLastModified: upstream.headers.get("last-modified"),
  };
  cachedPage = page;
  return page;
}

function pageHeaders(page: CachedPage): Headers {
  const headers = new Headers({
    ...commonHeaders,
    "content-type": "text/html; charset=utf-8",
    "content-disposition": 'inline; filename="gm-masasi.html"',
    "content-length": String(new TextEncoder().encode(page.html).byteLength),
    "x-gm-masasi-source": "github-main",
    "x-gm-masasi-source-path": SOURCE_PATH,
  });
  if (page.etag) headers.set("x-gm-masasi-upstream-etag", page.etag);
  if (page.sourceLastModified) headers.set("last-modified", page.sourceLastModified);
  return headers;
}

Deno.serve(async (request: Request) => {
  const method = request.method.toUpperCase();
  const url = new URL(request.url);

  if (method !== "GET" && method !== "HEAD") {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { ...commonHeaders, allow: "GET, HEAD", "content-type": "text/plain; charset=utf-8" },
    });
  }

  try {
    const page = await loadPage(url.searchParams.get("health") === "1");
    const hasDodgeAction = page.html.includes("s02_dodge_action_v1");
    const redirectPatched = page.html.includes(
      "emailRedirectTo:window.location.href.split('#')[0]",
    );

    if (url.searchParams.get("health") === "1") {
      const payload = {
        ok: true,
        status: "active",
        source: "main",
        source_path: SOURCE_PATH,
        html_bytes: new TextEncoder().encode(page.html).byteLength,
        has_siper_al_rpc: hasDodgeAction,
        email_confirmation_returns_to_app: redirectPatched,
        last_modified: page.sourceLastModified,
      };
      return new Response(method === "HEAD" ? null : JSON.stringify(payload, null, 2), {
        status: 200,
        headers: {
          ...commonHeaders,
          "cache-control": "no-store",
          "content-type": "application/json; charset=utf-8",
        },
      });
    }

    return new Response(method === "HEAD" ? null : page.html, {
      status: 200,
      headers: pageHeaders(page),
    });
  } catch (_error) {
    return new Response(
      url.searchParams.get("health") === "1"
        ? JSON.stringify({ ok: false, status: "source_unavailable", source_path: SOURCE_PATH })
        : "GM Masası şu anda güncellenemiyor. Lütfen kısa süre sonra yeniden deneyin.",
      {
        status: 502,
        headers: {
          ...commonHeaders,
          "cache-control": "no-store",
          "content-type": url.searchParams.get("health") === "1"
            ? "application/json; charset=utf-8"
            : "text/plain; charset=utf-8",
        },
      },
    );
  }
});

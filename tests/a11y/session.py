"""Optional Supabase session restore so authenticated routes can be audited."""

import json
import os


async def restore_session(context, page, base_url):
    storage_key = os.environ.get("LOVABLE_BROWSER_SUPABASE_STORAGE_KEY")
    session_json = os.environ.get("LOVABLE_BROWSER_SUPABASE_SESSION_JSON")
    cookies_json = os.environ.get("LOVABLE_BROWSER_SUPABASE_COOKIES_JSON")

    if cookies_json:
        cookies = json.loads(cookies_json)
        for c in cookies:
            c["url"] = base_url
        await context.add_cookies(cookies)

    await page.goto(base_url, wait_until="domcontentloaded")
    if storage_key and session_json:
        await page.evaluate(
            f"window.localStorage.setItem({json.dumps(storage_key)}, {json.dumps(session_json)})"
        )
        return True
    return False


def session_available() -> bool:
    """True when the environment carries a session to restore."""
    return bool(
        os.environ.get("LOVABLE_BROWSER_SUPABASE_COOKIES_JSON")
        or (
            os.environ.get("LOVABLE_BROWSER_SUPABASE_STORAGE_KEY")
            and os.environ.get("LOVABLE_BROWSER_SUPABASE_SESSION_JSON")
        )
    )

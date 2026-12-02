import re

_LOCALHOST_RE = re.compile(r"://((?:localhost|127\.0\.0\.1):(\d+))")


def resolve_fetch(url: str, target_host: str | None) -> tuple[str, dict[str, str]]:
    if not target_host:
        return url, {}

    match = _LOCALHOST_RE.search(url)
    if not match:
        return url, {}

    original_authority, port = match.group(1), match.group(2)
    connect_url = url.replace(f"://{original_authority}", f"://{target_host}:{port}", 1)
    # The presigned signature covers the Host header (X-Amz-SignedHeaders=host),
    # so the request must still present the originally signed authority even
    # though it connects elsewhere — rewriting the URL alone invalidates it.
    return connect_url, {"Host": original_authority}

from app.url_rewrite import resolve_fetch


def test_rewrites_the_connect_host_and_preserves_the_signed_host_header():
    url = "http://localhost:9000/bucket/key?X-Amz-Signature=abc"
    connect_url, headers = resolve_fetch(url, "s3")
    assert connect_url == "http://s3:9000/bucket/key?X-Amz-Signature=abc"
    assert headers == {"Host": "localhost:9000"}


def test_leaves_the_url_unchanged_when_no_target_is_set():
    url = "http://localhost:9000/bucket/key"
    connect_url, headers = resolve_fetch(url, None)
    assert connect_url == url
    assert headers == {}


def test_leaves_a_real_non_localhost_url_unchanged():
    url = "https://bucket.s3.amazonaws.com/key?X-Amz-Signature=abc"
    connect_url, headers = resolve_fetch(url, "s3")
    assert connect_url == url
    assert headers == {}

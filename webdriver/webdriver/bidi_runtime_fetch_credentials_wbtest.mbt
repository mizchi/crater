///|
/// Tests for the `credentials` option of the BiDi runtime fetch shim. Covers
/// bug.runtime.fetch-omit-credentials-ignored: a request with
/// `credentials: "omit"` must neither carry what the driver registered for the
/// origin nor store the cookies of the response.
///
/// The async part is one test on purpose. Async tests of a file overlap and
/// share `globalThis`, so they would replace each other's `__rawFetch`.

///|
test "fetch shim attaches no registered credentials when they are omitted" {
  reset_runtime_js_state()
  let proto = make_proto_with_session()
  seed_storage_cookie(
    proto, 2, "{\"name\":\"sid\",\"value\":{\"type\":\"string\",\"value\":\"abc123\"},\"domain\":\"localhost\",\"path\":\"/\",\"sameSite\":\"lax\"}",
  )
  seed_origin_authorization(proto, 3, "http://localhost", "Bearer registered")
  let setup =
    #|globalThis.__pageUrl = 'http://localhost/';
    #|globalThis.__sent = '';
    #|globalThis.__rawFetch = (url, options) => {
    #|  const h = new Headers((options && options.headers) || {});
    #|  globalThis.__sent += [new URL(url).pathname.slice(1), h.get('Cookie'), h.get('Authorization')].join(' ') + '; ';
    #|  return Promise.resolve({ status: 200, headers: new Headers(), text: () => Promise.resolve('') });
    #|};
    #|globalThis.fetch('/default');
    #|globalThis.fetch('/same-origin', { credentials: 'same-origin' });
    #|globalThis.fetch('/include', { credentials: 'include' });
    #|globalThis.fetch('/omit', { credentials: 'omit' });
    #|window.fetch('/window-omit', { credentials: 'omit' });
    #|globalThis.fetch('/object-omit', { credentials: new String('omit') });
    #|globalThis.fetch('/own-omit', { credentials: 'omit', headers: { Authorization: 'Bearer own' } });
    #|null
  run_sync_in_context(proto, 4, setup)
  let sent = read_global_string(proto, 5, "__sent")
  for
    expected in [
      "default sid=abc123 Bearer registered;", "same-origin sid=abc123 Bearer registered;",
      "include sid=abc123 Bearer registered;", " omit  ;", "window-omit  ;", "object-omit  ;",
      // What the page sets itself still goes out.
       "own-omit  Bearer own;",
    ] {
    assert_true(sent.contains(expected), msg="\{expected} in \{sent}")
  }
}

///|
async test "fetch shim ignores challenges and cookies when credentials are omitted" {
  reset_runtime_js_state()
  let proto = make_proto_with_session()
  ignore(
    proto.process_message(
      "{\"id\":2,\"method\":\"crater.setOriginCredentials\",\"params\":{\"origin\":\"http://localhost\",\"username\":\"user\",\"password\":\"pass\",\"context\":\"session-1\"}}",
    ),
  )
  ignore(proto.take_messages())
  let setup =
    #|globalThis.__pageUrl = 'http://localhost/';
    #|globalThis.__sent = '';
    #|globalThis.__rawFetch = (url, options) => {
    #|  const name = new URL(url).pathname.slice(1);
    #|  const auth = new Headers((options && options.headers) || {}).get('Authorization') || 'none';
    #|  globalThis.__sent += name + ' ' + auth.split(' ')[0] + '; ';
    #|  const headers = new Headers({ 'Set-Cookie': name + '=1; Path=/' });
    #|  if (auth === 'none') headers.set('WWW-Authenticate', 'Digest realm="r", nonce="n", qop="auth"');
    #|  return Promise.resolve({ status: auth === 'none' ? 401 : 200, headers, text: () => Promise.resolve('') });
    #|};
    #|for (const credentials of ['omit', 'include']) {
    #|  globalThis.fetch('/' + credentials, { credentials })
    #|    .then((r) => { globalThis.__sent += credentials + ' got ' + r.status + '; '; });
    #|}
    #|null
  run_sync_in_context(proto, 3, setup)
  @async.sleep(20)
  let sent = read_global_string(proto, 4, "__sent")
  assert_true(sent.contains("omit none;"), msg=sent)
  assert_true(sent.contains("omit got 401;"), msg=sent)
  assert_false(sent.contains("omit Digest;"), msg=sent)
  assert_true(sent.contains("include Digest;"), msg=sent)
  assert_true(sent.contains("include got 200;"), msg=sent)
  // The evaluation above stored the cookies of the responses.
  let cookies = get_cookies_json(proto, 5)
  assert_true(cookies.contains("\"name\":\"include\""), msg=cookies)
  assert_false(cookies.contains("\"name\":\"omit\""), msg=cookies)
}

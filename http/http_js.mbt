///|
/// JavaScript fetch() wrapper for JS target

///|
/// Optionally disable TLS certificate verification for Node.js.
/// This is gated behind CRATER_ALLOW_INSECURE_TLS=1 so normal test runs
/// do not trigger Node's insecure TLS warning.
extern "js" fn js_disable_tls_verify() -> Unit =
  #| () => {
  #|   if (
  #|     typeof process !== 'undefined' &&
  #|     process.env &&
  #|     process.env.CRATER_ALLOW_INSECURE_TLS === '1'
  #|   ) {
  #|     process.env.NODE_TLS_REJECT_UNAUTHORIZED = '0';
  #|   }
  #| }

///|
fn init {
  js_disable_tls_verify()
}

///|
/// A finished response. The body crosses over as a plain JS string: wrapping it
/// in JSON would mean escaping and unescaping every byte of every resource.
#external
priv type JsFetchResult

///|
extern "js" fn JsFetchResult::status(self : JsFetchResult) -> Int32 =
  #| (result) => result.status

///|
extern "js" fn JsFetchResult::headers_json(self : JsFetchResult) -> String =
  #| (result) => result.headersJson

///|
extern "js" fn JsFetchResult::body(self : JsFetchResult) -> String =
  #| (result) => result.body

///|
/// Internal: run the request.
/// Binary content types (image/*) are returned with base64-encoded body
extern "js" fn js_fetch_internal(
  url : String,
  http_method : String,
  headers_json : String,
  body_json : String,
  timeout_ms : Int32,
) -> @js_async.Promise[JsFetchResult] =
  #| async (url, method, headersJson, bodyJson, timeoutMs) => {
  #|   const headers = JSON.parse(headersJson);
  #|   const body = JSON.parse(bodyJson);
  #|   const controller = new AbortController();
  #|   const timeoutId = setTimeout(() => controller.abort(), timeoutMs);
  #|   try {
  #|     const init = { method, headers, signal: controller.signal };
  #|     if (method !== 'GET' && method !== 'HEAD' && body.length > 0) {
  #|       init.body = body;
  #|     }
  #|     const res = await fetch(url, init);
  #|     clearTimeout(timeoutId);
  #|     const resHeaders = {};
  #|     res.headers.forEach((v, k) => { resHeaders[k] = v; });
  #|     const ct = (resHeaders['content-type'] || '').toLowerCase();
  #|     let responseBody;
  #|     if (ct.startsWith('image/') && !ct.includes('svg')) {
  #|       const buf = await res.arrayBuffer();
  #|       const bytes = new Uint8Array(buf);
  #|       let binary = '';
  #|       for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  #|       responseBody = 'base64:' + btoa(binary);
  #|     } else {
  #|       responseBody = await res.text();
  #|     }
  #|     return { status: res.status, headersJson: JSON.stringify(resHeaders), body: responseBody };
  #|   } catch (e) {
  #|     clearTimeout(timeoutId);
  #|     if (e.name === 'AbortError') {
  #|       throw new Error('TIMEOUT');
  #|     }
  #|     throw e;
  #|   }
  #| }

///|
fn escape_json_string(s : String) -> String {
  let buf = StringBuilder()
  for c in s {
    match c {
      '"' => buf.write_string("\\\"")
      '\\' => buf.write_string("\\\\")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      _ => buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn body_to_json(body : String) -> String {
  "\"" + escape_json_string(body) + "\""
}

///|
/// Parse the response headers object, lowercasing the names
fn parse_headers_json(json_str : String) -> Map[String, String] {
  let headers : Map[String, String] = Map([])
  let json = @json.parse(json_str) catch { _ => return headers }
  if json is Object(map) {
    for k, v in map {
      if v is String(value) {
        headers[k.to_lower()] = value
      }
    }
  }
  headers
}

///|
/// Fetch URL using JavaScript fetch() API
pub async fn fetch(
  url : String,
  options~ : FetchOptions = FetchOptions::default(),
) -> HttpResponse raise HttpError {
  let prepared = prepare_fetch_options(url, options)
  let headers_json = headers_to_json(prepared.headers)
  let body_json = body_to_json(prepared.body)
  let controller = @js_async.AbortController::AbortController()
  let promise = js_fetch_internal(
    url,
    prepared.http_method,
    headers_json,
    body_json,
    prepared.timeout_ms,
  )
  let result = @js_async.Promise::wait(promise, abort_controller=controller) catch {
    err => {
      let msg = err.to_string()
      if msg.contains("TIMEOUT") {
        raise TimeoutError
      }
      raise NetworkError(msg)
    }
  }
  let response : HttpResponse = {
    status: result.status(),
    headers: parse_headers_json(result.headers_json()),
    body: result.body(),
  }
  enforce_cors_response(url, prepared, response)
}

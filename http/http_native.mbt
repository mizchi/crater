///|
/// Native HTTP client using moonbitlang/core/async/http's @async_http.Client

///|
/// Fetch URL using native HTTP client
pub async fn fetch(
  url : String,
  options~ : FetchOptions = FetchOptions::default(),
) -> HttpResponse raise HttpError {
  let prepared = prepare_fetch_options(url, options)
  // @async_http keys headers by `CaseInsensitiveString`, so lift the plain
  // `Map[String, String]` the crater API exposes into that key type.
  let request_headers : Map[@async_http.CaseInsensitiveString, String] = Map([])
  for k, v in prepared.headers {
    request_headers[@async_http.CaseInsensitiveString(k)] = v
  }
  let client = @async_http.Client(headers=request_headers)
  defer client.close()
  // Perform request based on method
  let (response, body_msg) = try {
    match prepared.http_method {
      "GET" => client.get(url)
      "POST" => client.post_text(url, prepared.body)
      "PUT" => client.put_text(url, prepared.body)
      _ => client.get(url)
    }
  } catch {
    err => raise NetworkError(err.to_string())
  }
  let body = body_msg.text() catch { _ => "" }
  // Convert headers back to the plain lowercase-keyed map crater exposes
  let headers : Map[String, String] = Map([])
  for k, v in response.headers {
    headers[k.0.to_lower()] = v
  }
  let result = { status: response.code, headers, body, }
  enforce_cors_response(url, prepared, result)
}

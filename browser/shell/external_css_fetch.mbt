///|
/// Wrapper to adapt @http.fetch (which has optional params) to the
/// async fetcher signature expected by cached_fetch_async.
async fn http_fetch_adapter(
  url : String,
  options : @http.FetchOptions,
) -> @http.HttpResponse raise @http.HttpError {
  @http.fetch(url, options~)
}

///|
/// Build the FetchOptions for an external <link rel="stylesheet"> load.
///
/// Invariant: `mode == NoCors`. External stylesheets are loaded as
/// no-cors subresources per the Fetch spec — the page can't read the
/// rules cross-origin without an `<link crossorigin>` attribute, but
/// the request itself must NOT trigger a CORS preflight. Flipping this
/// to `Cors` would break the common pattern of pulling a stylesheet
/// from a CDN that doesn't echo `Access-Control-Allow-Origin`.
/// Locked by `external_css_fetch_mode_wbtest.mbt`.
fn build_external_css_options(
  base_url : String,
  sandbox : @http.RequestSandbox,
) -> @http.FetchOptions {
  {
    ..@http.FetchOptions::default(),
    mode: @http.RequestMode::NoCors,
    origin: base_url,
    sandbox,
  }
}

///|
/// How many subresources of one page are requested at the same time.
const MAX_CONCURRENT_SUBRESOURCES : Int32 = 8

///|
/// Fetch external stylesheets and return CSS array.
///
/// The requests overlap, but the result follows document order: the cascade
/// depends on it.
async fn fetch_external_css(
  html : String,
  base_url : String,
  sandbox : @http.RequestSandbox,
  cache : @http_cache.MemoryCacheBackend,
) -> Array[String] {
  // Use lightweight extraction instead of full DOM parsing
  let stylesheet_links = @html.extract_stylesheet_links(html)
  let link_count = stylesheet_links.length()
  if link_count == 0 {
    return []
  }
  println("Found " + link_count.to_string() + " external stylesheets")
  // Fetch all external CSS. A stylesheet linked twice is requested once.
  let css_urls = stylesheet_links.map(link => resolve_url(base_url, link))
  let options = build_external_css_options(base_url, sandbox)
  let responses = fetch_subresources(css_urls, options, cache)
  let css_contents : Array[String] = []
  for css_url in css_urls {
    println("Fetching CSS: " + css_url)
    // Ignore errors: the page still renders without the failed stylesheet
    match responses.get(css_url) {
      Some(Ok(body)) => {
        css_contents.push(body)
        println("  -> OK (" + body.length().to_string() + " bytes)")
      }
      Some(Err(err)) => println("  -> Error: " + err.to_string())
      None => ()
    }
  }
  println("Loaded " + css_contents.length().to_string() + " stylesheets")
  // Analyze CSS support
  @browser_helpers.report_css_support(css_contents)
  css_contents
}

///|
/// Request every distinct URL once, several at a time. A failed request is
/// reported for its URL and does not affect the others.
async fn fetch_subresources(
  urls : Array[String],
  options : @http.FetchOptions,
  cache : @http_cache.MemoryCacheBackend,
  fetcher~ : async (String, @http.FetchOptions) -> @http.HttpResponse raise @http.HttpError = http_fetch_adapter,
) -> Map[String, Result[String, Error]] {
  let results : Map[String, Result[String, Error]] = Map([])
  let distinct : Map[String, Unit] = Map([])
  for url in urls {
    distinct[url] = ()
  }
  let tasks : Array[async () -> Unit] = []
  for url, _ in distinct {
    tasks.push(() => {
      results[url] = Ok(
        @http_cache.cached_fetch_async(url~, options~, cache~, fetcher~).body,
      ) catch {
        err => Err(err)
      }
    })
  }
  let _ = @async.all(tasks, max_concurrency=MAX_CONCURRENT_SUBRESOURCES)
  results
}

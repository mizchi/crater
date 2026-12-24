///|
fn subresource_test_response(body : String) -> @http.HttpResponse {
  { status: 200, headers: Map([]), body, }
}

///|
async test "fetch_subresources overlaps requests and keeps results per URL" {
  let started : Array[String] = []
  let mut active = 0
  let mut peak = 0
  let urls = [
    "https://a.test/1.css", "https://a.test/2.css", "https://a.test/1.css",
  ]
  let results = fetch_subresources(
    urls,
    @http.FetchOptions::default(),
    @http_cache.MemoryCacheBackend::new(),
    fetcher=(url, _) => {
      started.push(url)
      active += 1
      if active > peak {
        peak = active
      }
      // The first request finishes last.
      @async.sleep(if url.has_suffix("1.css") { 40 } else { 5 })
      active -= 1
      subresource_test_response("body of " + url)
    },
  )
  inspect(started.length(), content="2")
  inspect(peak, content="2")
  let bodies = urls.map(url => {
    match results.get(url) {
      Some(Ok(body)) => body
      _ => "missing"
    }
  })
  assert_eq(bodies, [
    "body of https://a.test/1.css", "body of https://a.test/2.css", "body of https://a.test/1.css",
  ])
}

///|
async test "fetch_subresources limits how many requests are open" {
  let mut active = 0
  let mut peak = 0
  let urls = Array::makei(30, i => "https://a.test/\{i}.css")
  let results = fetch_subresources(
    urls,
    @http.FetchOptions::default(),
    @http_cache.MemoryCacheBackend::new(),
    fetcher=(_, _) => {
      active += 1
      if active > peak {
        peak = active
      }
      @async.sleep(1)
      active -= 1
      subresource_test_response("x")
    },
  )
  inspect(results.length(), content="30")
  assert_eq(peak, MAX_CONCURRENT_SUBRESOURCES)
}

///|
async test "fetch_subresources reports a failure without losing the others" {
  let urls = [
    "https://a.test/ok.css", "https://a.test/bad.css", "https://a.test/ok2.css",
  ]
  let results = fetch_subresources(
    urls,
    @http.FetchOptions::default(),
    @http_cache.MemoryCacheBackend::new(),
    fetcher=(url, _) => {
      if url.has_suffix("bad.css") {
        raise @http.HttpError::NetworkError("refused")
      }
      subresource_test_response("ok")
    },
  )
  let outcome = urls.map(url => {
    match results.get(url) {
      Some(Ok(body)) => body
      Some(Err(_)) => "error"
      None => "missing"
    }
  })
  assert_eq(outcome, ["ok", "error", "ok"])
}

///|
async test "set_load_images controls whether images are downloaded" {
  let url = "https://images.test/logo.svg"
  let page = "<img src=\"" +
    url +
    "\"><img src=\"data:image/png;base64,iVBORw0KGgo=\">"
  let show = async fn(load_images : Bool) {
    let browser = Browser::new(160, 80, terminal_cols=20)
    // Served from the HTTP cache, so the test never reaches the network.
    let _ = @http_cache.cached_fetch(
      url~,
      options=@http.FetchOptions::default(),
      cache=browser.profile.http_cache(),
      fetcher=fn(_, _) {
        {
          status: 200,
          headers: { "cache-control": "max-age=60" },
          body: "<svg/>",
        }
      },
    )
    browser.set_load_images(load_images)
    browser.set_html_content(page)
    browser.prefetch_images()
    (
      browser.image_cache.contains(url),
      browser.image_cache.contains("data:image/png;base64,iVBORw0KGgo="),
    )
  }
  assert_eq(show(true), (true, true))
  assert_eq(show(false), (false, true))
}

///|
test "an image that a page shows many times is fetched once" {
  let browser = Browser::new(160, 80, terminal_cols=20)
  let icon = "<img src=\"/icon.svg\">"
  browser.set_html_content(
    "<img src=\"/logo.svg\">" +
    icon.repeat(MAX_PENDING_IMAGE_BODIES + 1) +
    "<img src=\"data:image/png;base64,iVBORw0KGgo=\">",
  )
  browser.current_url = "https://images.test/page"
  debug_inspect(
    browser.images_to_fetch(),
    content=(
      #|[
      #|  ("/logo.svg", "https://images.test/logo.svg"),
      #|  ("/icon.svg", "https://images.test/icon.svg"),
      #|]
    ),
  )
  browser.cache_image_data("/logo.svg", "svg:<svg/>")
  inspect(browser.images_to_fetch().length(), content="1")
}

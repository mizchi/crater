///|
/// Install the function that gives a context window the APIs of the host:
/// timers, fetch, and the constructors that pages read from `window`.
/// It is defined once per process, from whichever entry point runs first,
/// so that the native timers are captured before the page runtime wraps them.
extern "js" fn install_context_window_api() -> Unit =
  #| () => {
  #|   if (typeof globalThis.__bidiInstallContextWindowApi === "function") return;
  #|   const nativeTimers = globalThis.__bidiNativeWindowTimers || {
  #|     setTimeout: typeof globalThis.setTimeout === "function" ? globalThis.setTimeout : undefined,
  #|     clearTimeout: typeof globalThis.clearTimeout === "function" ? globalThis.clearTimeout : undefined,
  #|     setInterval: typeof globalThis.setInterval === "function" ? globalThis.setInterval : undefined,
  #|     clearInterval: typeof globalThis.clearInterval === "function" ? globalThis.clearInterval : undefined,
  #|     queueMicrotask: typeof globalThis.queueMicrotask === "function" ? globalThis.queueMicrotask : undefined,
  #|     requestAnimationFrame: typeof globalThis.requestAnimationFrame === "function" ? globalThis.requestAnimationFrame : undefined,
  #|     cancelAnimationFrame: typeof globalThis.cancelAnimationFrame === "function" ? globalThis.cancelAnimationFrame : undefined,
  #|   };
  #|   globalThis.__bidiNativeWindowTimers = nativeTimers;
  #|   const nativeFetch = globalThis.__bidiNativeWindowFetch || (
  #|     typeof globalThis.fetch === "function" ? globalThis.fetch : undefined
  #|   );
  #|   globalThis.__bidiNativeWindowFetch = nativeFetch;
  #|   const bindNative = (name, fallback) => {
  #|     const fn = nativeTimers[name];
  #|     return typeof fn === "function" ? fn.bind(globalThis) : fallback;
  #|   };
  #|   // An exception that leaves a page callback would end the server
  #|   // process, so report it to the page instead.
  #|   const reportPageError = (win, error) => {
  #|     if (!globalThis.__bidiPageErrors) globalThis.__bidiPageErrors = [];
  #|     let description = "unknown error";
  #|     // Pages can throw values that have no string form.
  #|     try { description = String(error); } catch (_stringError) {}
  #|     globalThis.__bidiPageErrors.push(description);
  #|     try {
  #|       const event = globalThis.__bidiCreateEvent
  #|         ? globalThis.__bidiCreateEvent("error", { bubbles: false, cancelable: true })
  #|         : { type: "error", bubbles: false, cancelable: true, defaultPrevented: false };
  #|       event.message = error && error.message ? String(error.message) : description;
  #|       event.error = error;
  #|       win.dispatchEvent(event);
  #|     } catch (_dispatchError) {}
  #|   };
  #|   const guardPageCallbacks = (win, schedule) => (handler, ...rest) =>
  #|     schedule((...args) => {
  #|       try {
  #|         if (typeof handler === "function") return handler.apply(win, args);
  #|         if (typeof handler === "string") return (0, eval)(handler);
  #|       } catch (error) {
  #|         reportPageError(win, error);
  #|       }
  #|       return undefined;
  #|     }, ...rest);
  #|   globalThis.__bidiInstallContextWindowApi = (win) => {
  #|     if (!win || typeof win !== "object") return win;
  #|     win.window = win;
  #|     win.self = win;
  #|     if (!win.parent) win.parent = win;
  #|     if (!win.top) win.top = win;
  #|     win.setTimeout = guardPageCallbacks(win, bindNative("setTimeout", (handler) => {
  #|       handler();
  #|       return 0;
  #|     }));
  #|     win.clearTimeout = bindNative("clearTimeout", (_id) => undefined);
  #|     win.setInterval = guardPageCallbacks(win, bindNative("setInterval", win.setTimeout));
  #|     win.clearInterval = bindNative("clearInterval", win.clearTimeout);
  #|     const queueGuardedMicrotask = guardPageCallbacks(
  #|       win,
  #|       bindNative("queueMicrotask", (callback) => Promise.resolve().then(callback)),
  #|     );
  #|     win.queueMicrotask = (callback) => {
  #|       if (typeof callback !== "function") {
  #|         throw new TypeError("queueMicrotask: the callback is not a function");
  #|       }
  #|       queueGuardedMicrotask(callback);
  #|     };
  #|     win.requestAnimationFrame = guardPageCallbacks(
  #|       win,
  #|       bindNative("requestAnimationFrame", (callback) =>
  #|         win.setTimeout(() => callback(Date.now()), 16)
  #|       ),
  #|     );
  #|     win.cancelAnimationFrame = bindNative("cancelAnimationFrame", win.clearTimeout);
  #|     win.fetch = function(url, options) {
  #|       const fetchFn = globalThis.__craterUseObservableFetch
  #|         ? (globalThis.__craterObservableFetch || globalThis.__fetchInternal)
  #|         : globalThis.__fetchInternal;
  #|       const fallback = globalThis.fetch !== win.fetch ? globalThis.fetch : nativeFetch;
  #|       const target = fetchFn || fallback;
  #|       if (typeof target !== "function") return Promise.reject(new TypeError("fetch is not available"));
  #|       return target.call(globalThis, url, options);
  #|     };
  #|     for (const name of [
  #|       "Response", "Request", "Headers", "Blob", "FormData", "URL", "URLSearchParams",
  #|       "getComputedStyle", "matchMedia", "Event", "UIEvent", "MouseEvent", "PointerEvent",
  #|       "FocusEvent", "KeyboardEvent", "InputEvent", "CompositionEvent", "CustomEvent",
  #|       "MessageEvent", "StorageEvent", "DragEvent", "ClipboardEvent", "DataTransfer",
  #|       "DOMParser", "DOMException", "Node", "Attr", "Element", "HTMLElement", "Document",
  #|       "performance",
  #|     ]) {
  #|       if (win[name] === undefined && globalThis[name] !== undefined) win[name] = globalThis[name];
  #|     }
  #|     return win;
  #|   };
  #| }

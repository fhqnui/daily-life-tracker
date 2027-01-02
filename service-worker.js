var CACHE_NAME = "daily-life-tracker-shell-v2";
var APP_FILES = [
  "./daily-life-tracker.html",
  "./manifest.webmanifest",
  "./apple-touch-icon.png",
  "./app-icon-512.png",
  "./supabase-setup.sql"
];

self.addEventListener("install", function (event) {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then(function (cache) { return cache.addAll(APP_FILES); })
      .then(function () { return self.skipWaiting(); })
  );
});

self.addEventListener("activate", function (event) {
  event.waitUntil(
    caches.keys()
      .then(function (names) {
        return Promise.all(names.filter(function (name) {
          return name.indexOf("daily-life-tracker-shell-") === 0 && name !== CACHE_NAME;
        }).map(function (name) {
          return caches.delete(name);
        }));
      })
      .then(function () { return self.clients.claim(); })
  );
});

self.addEventListener("fetch", function (event) {
  var request = event.request;
  if (request.method !== "GET" || new URL(request.url).origin !== self.location.origin) return;

  event.respondWith((async function () {
    var cache = await caches.open(CACHE_NAME);
    var cached = await cache.match(request);
    if (cached) return cached;

    try {
      var response = await fetch(request);
      if (response.ok && response.type === "basic") {
        await cache.put(request, response.clone());
      }
      return response;
    } catch (error) {
      if (request.mode === "navigate") {
        var appUrl = new URL("./daily-life-tracker.html", self.registration.scope).href;
        var appPage = await cache.match(appUrl);
        if (appPage) return appPage;
      }
      return new Response("离线状态下无法访问此资源。", {
        status: 503,
        headers: { "Content-Type": "text/plain; charset=utf-8" }
      });
    }
  }()));
});

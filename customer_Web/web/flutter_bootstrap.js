{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: {
    // The backend ships CanvasKit with the web build. Keep the renderer
    // same-origin so it works with the production Content-Security-Policy
    // and does not depend on Google's CDN being reachable.
    canvasKitBaseUrl: "canvaskit/",
  },
  serviceWorkerSettings: {
    serviceWorkerVersion: {{flutter_service_worker_version}},
  },
});

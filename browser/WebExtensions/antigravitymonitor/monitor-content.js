(() => {
  "use strict";

  if (window !== window.top || window.__agIsolatedMonitorV2Installed) {
    return;
  }
  window.__agIsolatedMonitorV2Installed = true;

  const NATIVE_APP = "antigravityMonitor";

  function sendNative(payload) {
    try {
      if (
        typeof browser !== "undefined" &&
        browser.runtime &&
        typeof browser.runtime.sendNativeMessage === "function"
      ) {
        Promise.resolve(
          browser.runtime.sendNativeMessage(NATIVE_APP, payload)
        ).catch(() => {});
      }
    } catch (_) {
      // Ignore transient errors during page unload or extension reload.
    }
  }

  function announceReady() {
    sendNative({
      event: "monitorReady",
      url: location.href,
    });
  }

  window.addEventListener("__antigravity_turn_event__", (event) => {
    const detail = event && event.detail;
    if (!detail || typeof detail !== "object") {
      return;
    }
    sendNative(detail);
  });

  window.addEventListener("pageshow", () => {
    announceReady();
  });

  announceReady();
})();

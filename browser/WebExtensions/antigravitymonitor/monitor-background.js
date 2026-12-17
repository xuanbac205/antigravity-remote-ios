(() => {
  "use strict";

  const TARGET_PREFIX = "https://antigravity.google.com/";

  async function injectIntoTab(tabId) {
    if (typeof tabId !== "number" || tabId < 0) {
      return;
    }

    if (
      browser.scripting &&
      typeof browser.scripting.executeScript === "function"
    ) {
      try {
        await browser.scripting.executeScript({
          target: { tabId },
          files: ["monitor-page.js"],
          world: "MAIN",
          injectImmediately: true,
        });
      } catch (_) {}

      try {
        await browser.scripting.executeScript({
          target: { tabId },
          files: ["monitor-content.js"],
          world: "ISOLATED",
          injectImmediately: true,
        });
        return;
      } catch (_) {}
    }

    if (browser.tabs && typeof browser.tabs.executeScript === "function") {
      try {
        await browser.tabs.executeScript(tabId, {
          file: "monitor-content.js",
          runAt: "document_start",
        });
      } catch (_) {}
    }
  }

  async function injectExistingTabs() {
    if (!browser.tabs || typeof browser.tabs.query !== "function") {
      return;
    }
    try {
      const tabs = await browser.tabs.query({});
      for (let i = 0; i < tabs.length; i += 1) {
        const tab = tabs[i];
        if (
          tab &&
          typeof tab.id === "number" &&
          typeof tab.url === "string" &&
          tab.url.startsWith(TARGET_PREFIX)
        ) {
          await injectIntoTab(tab.id);
        }
      }
    } catch (_) {}
  }

  if (browser.runtime && browser.runtime.onInstalled) {
    browser.runtime.onInstalled.addListener(() => {
      injectExistingTabs();
    });
  }

  if (browser.runtime && browser.runtime.onStartup) {
    browser.runtime.onStartup.addListener(() => {
      injectExistingTabs();
    });
  }

  if (browser.tabs && browser.tabs.onUpdated) {
    browser.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
      const url = (changeInfo && changeInfo.url) || (tab && tab.url) || "";
      if (
        typeof url === "string" &&
        url.startsWith(TARGET_PREFIX) &&
        (!changeInfo.status ||
          changeInfo.status === "loading" ||
          changeInfo.status === "complete")
      ) {
        injectIntoTab(tabId);
      }
    });
  }

  injectExistingTabs();
})();

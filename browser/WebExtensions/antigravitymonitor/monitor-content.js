(() => {
  "use strict";

  if (window !== window.top || window.__antigravityMonitorInstalled) {
    return;
  }
  window.__antigravityMonitorInstalled = true;

  const NATIVE_APP = "antigravityMonitor";
  const STOP_BUTTON_REGEX =
    /^(stop(\s+(generating|agent|run|execution|task|turn|response))?|cancel\s+(run|turn|execution|generation)|dừng(\s+.*)?)$/i;
  const SEND_BUTTON_REGEX =
    /^(send(\s+message)?|submit|gửi(\s+.*)?)$/i;
  const APPROVAL_BUTTON_REGEX =
    /^(approve|allow(\s+(once|always))?|proceed|run\s+command|confirm|chấp\s+nhận|cho\s+phép|tiếp\s+tục)$/i;

  let stopVisibleSince = 0;
  let stopAbsentSince = 0;
  let busyByStopButton = false;

  let lastPromptSubmitAt = 0;
  let lastMutationAt = 0;
  let busyByStreaming = false;
  let postSubmitBuckets = new Set();
  let slidingMutationBuckets = [];

  let approvalCandidateSince = 0;
  let lastApprovalSignature = "";

  let lastEmitAt = 0;
  let scanScheduled = false;

  function isElementVisible(el) {
    if (!el || !el.isConnected) {
      return false;
    }
    const style = window.getComputedStyle(el);
    if (
      style.display === "none" ||
      style.visibility === "hidden" ||
      style.opacity === "0"
    ) {
      return false;
    }
    const rect = el.getBoundingClientRect();
    return rect.width > 4 && rect.height > 4;
  }

  function buttonLabel(el) {
    const candidates = [
      el.getAttribute("aria-label"),
      el.getAttribute("title"),
      el.getAttribute("data-tooltip"),
      el.innerText || el.textContent,
    ];
    for (const raw of candidates) {
      if (!raw) {
        continue;
      }
      const normalized = raw.replace(/\s+/g, " ").trim();
      if (normalized.length > 0 && normalized.length <= 64) {
        return normalized;
      }
    }
    return "";
  }

  function scanControls() {
    let hasStopButton = false;
    const approvalLabels = [];
    const buttons = document.querySelectorAll("button, [role=\"button\"]");

    for (let i = 0; i < buttons.length; i += 1) {
      const btn = buttons[i];
      if (!isElementVisible(btn) || btn.disabled || btn.getAttribute("aria-disabled") === "true") {
        continue;
      }
      const label = buttonLabel(btn);
      if (!label) {
        continue;
      }
      if (!hasStopButton && STOP_BUTTON_REGEX.test(label)) {
        hasStopButton = true;
      }
      if (APPROVAL_BUTTON_REGEX.test(label)) {
        approvalLabels.push(label.toLowerCase());
      }
    }

    return {
      hasStopButton,
      hasApprovalButton: approvalLabels.length > 0,
      approvalSignature: approvalLabels.sort().join("|"),
    };
  }

  function emitTurnFinished(kind) {
    const now = Date.now();
    if (now - lastEmitAt < 5000) {
      return;
    }
    lastEmitAt = now;

    // Reset turn state so subsequent turns start fresh.
    busyByStopButton = false;
    busyByStreaming = false;
    stopVisibleSince = 0;
    stopAbsentSince = 0;
    lastPromptSubmitAt = 0;
    postSubmitBuckets.clear();
    slidingMutationBuckets = [];
    approvalCandidateSince = 0;

    const payload = {
      event: "turnFinished",
      kind: kind === "needs_input" ? "needs_input" : "completed",
      title: (document.title || "Antigravity Remote").trim(),
      url: location.href,
    };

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
      // Ignore transient messaging errors when page is unloading.
    }
  }

  function evaluateState() {
    const now = Date.now();
    const { hasStopButton, hasApprovalButton, approvalSignature } = scanControls();

    // 1. Track Stop button lifecycle
    if (hasStopButton) {
      stopAbsentSince = 0;
      if (stopVisibleSince === 0) {
        stopVisibleSince = now;
      } else if (now - stopVisibleSince >= 1200) {
        busyByStopButton = true;
      }
    } else {
      stopVisibleSince = 0;
      if (busyByStopButton) {
        if (stopAbsentSince === 0) {
          stopAbsentSince = now;
        } else if (now - stopAbsentSince >= 2800) {
          emitTurnFinished(hasApprovalButton ? "needs_input" : "completed");
          lastApprovalSignature = approvalSignature;
          return;
        }
      }
    }

    // 2. Track newly appeared approval buttons while busy or right after prompt
    const isTrackingTurn =
      busyByStopButton ||
      busyByStreaming ||
      (lastPromptSubmitAt > 0 && now - lastPromptSubmitAt <= 120000);

    if (hasApprovalButton) {
      const isNewApproval =
        approvalSignature.length > 0 && approvalSignature !== lastApprovalSignature;
      if (isNewApproval && isTrackingTurn && !hasStopButton) {
        if (approvalCandidateSince === 0) {
          approvalCandidateSince = now;
        } else if (now - approvalCandidateSince >= 2600 && now - lastMutationAt >= 1200) {
          lastApprovalSignature = approvalSignature;
          emitTurnFinished("needs_input");
          return;
        }
      }
    } else {
      approvalCandidateSince = 0;
      lastApprovalSignature = "";
    }

    // 3. Streaming DOM mutation settle fallback
    if (busyByStreaming && !hasStopButton) {
      if (lastMutationAt > 0 && now - lastMutationAt >= 4200) {
        emitTurnFinished(hasApprovalButton ? "needs_input" : "completed");
      }
    }
  }

  function scheduleScan() {
    if (scanScheduled) {
      return;
    }
    scanScheduled = true;
    window.setTimeout(() => {
      scanScheduled = false;
      evaluateState();
    }, 250);
  }

  function markPromptSubmitted() {
    const now = Date.now();
    lastPromptSubmitAt = now;
    postSubmitBuckets.clear();
  }

  document.addEventListener(
    "keydown",
    (event) => {
      if (
        event.key !== "Enter" ||
        event.shiftKey ||
        event.ctrlKey ||
        event.metaKey ||
        event.altKey ||
        event.isComposing
      ) {
        return;
      }
      const target = event.target;
      if (!(target instanceof Element)) {
        return;
      }
      if (
        target.matches("textarea, [contenteditable='true'], [role='textbox']")
      ) {
        markPromptSubmitted();
      }
    },
    true
  );

  document.addEventListener(
    "click",
    (event) => {
      const target = event.target;
      if (!(target instanceof Element)) {
        return;
      }
      const btn = target.closest("button, [role='button']");
      if (!btn) {
        return;
      }
      const label = buttonLabel(btn);
      if (SEND_BUTTON_REGEX.test(label) || btn.getAttribute("type") === "submit") {
        markPromptSubmitted();
      }
    },
    true
  );

  function setupObserver() {
    const root = document.querySelector("main") || document.body || document.documentElement;
    if (!root) {
      return;
    }

    const observer = new MutationObserver((mutations) => {
      let relevant = false;
      for (let i = 0; i < mutations.length; i += 1) {
        const m = mutations[i];
        if (m.type === "childList" || m.type === "characterData") {
          relevant = true;
          break;
        }
      }
      if (!relevant) {
        return;
      }

      const now = Date.now();
      lastMutationAt = now;

      const bucket = Math.floor(now / 500);
      if (
        slidingMutationBuckets.length === 0 ||
        slidingMutationBuckets[slidingMutationBuckets.length - 1] !== bucket
      ) {
        slidingMutationBuckets.push(bucket);
      }
      const cutoffBucket = bucket - 16; // 8-second sliding window
      while (slidingMutationBuckets.length > 0 && slidingMutationBuckets[0] < cutoffBucket) {
        slidingMutationBuckets.shift();
      }

      if (lastPromptSubmitAt > 0 && now - lastPromptSubmitAt <= 20000) {
        postSubmitBuckets.add(bucket);
      }

      if (
        (postSubmitBuckets.size >= 5 && lastPromptSubmitAt > 0) ||
        slidingMutationBuckets.length >= 8
      ) {
        busyByStreaming = true;
      }

      scheduleScan();
    });

    observer.observe(root, {
      childList: true,
      subtree: true,
      characterData: true,
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", setupObserver, { once: true });
  } else {
    setupObserver();
  }

  window.setInterval(evaluateState, 900);
})();

(() => {
  "use strict";

  if (window !== window.top || window.__agPageMonitorV2Installed) {
    return;
  }
  window.__agPageMonitorV2Installed = true;

  const STOP_BUTTON_REGEX =
    /^(stop(\s+.*)?|cancel(\s+(run|turn|execution|generation|agent|task))?|abort|interrupt|dừng(\s+.*)?|hủy\s+chạy)$/i;
  const SEND_BUTTON_REGEX =
    /^(send(\s+message)?|submit|gửi(\s+.*)?)$/i;
  const APPROVAL_BUTTON_REGEX =
    /^(approve|allow(\s+(once|always))?|proceed|run(\s+command)?|confirm|accept|chấp\s+nhận|cho\s+phép|tiếp\s+tục)$/i;

  const shadowRoots = new Set();
  const observedRoots = new WeakSet();
  const inFlightStreams = new Map();

  let turnArmed = false;
  let turnArmedAt = 0;
  let turnWorkObserved = false;
  let turnPathname = location.pathname;

  let activeEditor = null;
  let lastTypedTextLength = 0;
  let lastTypedAt = 0;

  let lastDomMutationAt = 0;
  let domMutationsSinceArm = 0;
  let lastNetworkActivityAt = 0;
  let lastWsActivityAt = 0;
  let wsFramesSinceArm = 0;

  let stopVisibleSince = 0;
  let lastStopSeenAt = 0;

  let approvalCandidateSince = 0;
  let lastApprovalSignature = "";

  let lastEmitAt = 0;
  let scanTimer = 0;

  function emitTurnFinished(kind) {
    const now = Date.now();
    if (now - lastEmitAt < 4000) {
      return;
    }
    lastEmitAt = now;

    // Reset turn state so subsequent turns start fresh.
    turnArmed = false;
    turnArmedAt = 0;
    turnWorkObserved = false;
    domMutationsSinceArm = 0;
    wsFramesSinceArm = 0;
    stopVisibleSince = 0;
    lastStopSeenAt = 0;
    approvalCandidateSince = 0;

    const payload = {
      event: "turnFinished",
      kind: kind === "needs_input" ? "needs_input" : "completed",
      title: (document.title || "Antigravity Remote").trim(),
      url: location.href,
    };

    try {
      window.dispatchEvent(
        new CustomEvent("__antigravity_turn_event__", {
          detail: payload,
        })
      );
    } catch (_) {}
  }

  function armTurn(fromAutoStop) {
    const now = Date.now();
    if (!turnArmed) {
      turnArmed = true;
      turnArmedAt = now;
      turnPathname = location.pathname;
      domMutationsSinceArm = 0;
      wsFramesSinceArm = 0;
    } else if (!fromAutoStop && now - turnArmedAt > 2000) {
      // User explicitly sent a follow-up message while idle/finishing.
      turnArmedAt = now;
      turnPathname = location.pathname;
      domMutationsSinceArm = 0;
      wsFramesSinceArm = 0;
    }
    if (fromAutoStop) {
      turnWorkObserved = true;
    }
    scheduleEvaluate();
  }

  function attachMutationObserver(root) {
    if (!root || observedRoots.has(root)) {
      return;
    }
    observedRoots.add(root);

    try {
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
        lastDomMutationAt = now;
        if (turnArmed) {
          domMutationsSinceArm += 1;
          if (domMutationsSinceArm >= 2 && now - turnArmedAt >= 200) {
            turnWorkObserved = true;
          }
        }
        scheduleEvaluate();
      });

      observer.observe(root, {
        childList: true,
        subtree: true,
        characterData: true,
      });
    } catch (_) {}
  }

  function registerShadowRoot(shadow) {
    if (!shadow) {
      return;
    }
    if (!shadowRoots.has(shadow)) {
      shadowRoots.add(shadow);
    }
    attachMutationObserver(shadow);
    discoverShadowRoots(shadow);
  }

  function discoverShadowRoots(rootNode) {
    if (!rootNode || !rootNode.querySelectorAll) {
      return;
    }
    try {
      const all = rootNode.querySelectorAll("*");
      for (let i = 0; i < all.length; i += 1) {
        const sr = all[i].shadowRoot;
        if (sr && !shadowRoots.has(sr)) {
          registerShadowRoot(sr);
        }
      }
    } catch (_) {}
  }

  // Hook attachShadow in MAIN world so newly created custom Web Components are observed.
  try {
    const origAttachShadow = Element.prototype.attachShadow;
    if (typeof origAttachShadow === "function") {
      Element.prototype.attachShadow = function attachShadowHook(init) {
        const shadow = origAttachShadow.apply(this, arguments);
        registerShadowRoot(shadow);
        return shadow;
      };
    }
  } catch (_) {}

  function readEditorText(el) {
    if (!el || !el.isConnected) {
      return "";
    }
    if (el instanceof HTMLTextAreaElement || el instanceof HTMLInputElement) {
      return (el.value || "").trim();
    }
    return (el.innerText || el.textContent || "").trim();
  }

  function isTextEditor(node) {
    if (!(node instanceof Element)) {
      return false;
    }
    if (node.tagName === "TEXTAREA") {
      return true;
    }
    if (node.tagName === "INPUT") {
      const type = (node.getAttribute("type") || "text").toLowerCase();
      return type === "text" || type === "search" || type === "url";
    }
    if (
      node.getAttribute("contenteditable") === "true" ||
      node.getAttribute("role") === "textbox" ||
      node.isContentEditable
    ) {
      return true;
    }
    return false;
  }

  function getComposedPath(event) {
    try {
      if (typeof event.composedPath === "function") {
        return event.composedPath();
      }
    } catch (_) {}
    return event.target ? [event.target] : [];
  }

  function findEditorInPath(path) {
    for (let i = 0; i < path.length; i += 1) {
      const node = path[i];
      if (node instanceof ShadowRoot) {
        registerShadowRoot(node);
      } else if (isTextEditor(node)) {
        return node;
      }
    }
    return null;
  }

  function findButtonInPath(path) {
    for (let i = 0; i < path.length; i += 1) {
      const node = path[i];
      if (node instanceof ShadowRoot) {
        registerShadowRoot(node);
      } else if (
        node instanceof Element &&
        (node.tagName === "BUTTON" || node.getAttribute("role") === "button")
      ) {
        return node;
      }
    }
    return null;
  }

  function isElementVisible(el) {
    if (!el || !el.isConnected) {
      return false;
    }
    try {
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
    } catch (_) {
      return false;
    }
  }

  function buttonLabel(el) {
    const candidates = [
      el.getAttribute("aria-label"),
      el.getAttribute("title"),
      el.getAttribute("data-tooltip"),
      el.getAttribute("mattooltip"),
      el.innerText || el.textContent,
    ];
    for (let i = 0; i < candidates.length; i += 1) {
      const raw = candidates[i];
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

  // Prompt typing & submit detection across Shadow DOM
  function handleTypingEvent(event) {
    const path = getComposedPath(event);
    const editor = findEditorInPath(path);
    if (!editor) {
      return;
    }
    const len = readEditorText(editor).length;
    if (len > 0) {
      activeEditor = editor;
      lastTypedTextLength = len;
      lastTypedAt = Date.now();
      turnPathname = location.pathname;
    } else if (editor === activeEditor) {
      // Wait for submit check if text just cleared
    }
  }

  document.addEventListener("input", handleTypingEvent, true);
  document.addEventListener("keyup", handleTypingEvent, true);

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
      const path = getComposedPath(event);
      const editor = findEditorInPath(path);
      if (editor) {
        lastTypedTextLength = 0;
        lastTypedAt = 0;
        armTurn(false);
      }
    },
    true
  );

  function handleButtonPress(event) {
    const path = getComposedPath(event);
    const btn = findButtonInPath(path);
    if (!btn) {
      return;
    }
    const label = buttonLabel(btn);
    if (
      SEND_BUTTON_REGEX.test(label) ||
      btn.getAttribute("type") === "submit"
    ) {
      lastTypedTextLength = 0;
      lastTypedAt = 0;
      armTurn(false);
      return;
    }

    const now = Date.now();
    if (lastTypedTextLength > 0 && now - lastTypedAt < 180000) {
      const editorSnapshot = activeEditor;
      window.setTimeout(() => {
        if (
          editorSnapshot &&
          editorSnapshot.isConnected &&
          readEditorText(editorSnapshot).length === 0
        ) {
          lastTypedTextLength = 0;
          lastTypedAt = 0;
          armTurn(false);
        }
      }, 450);
    }
  }

  document.addEventListener("click", handleButtonPress, true);
  document.addEventListener("pointerup", handleButtonPress, true);

  // Network Fetch / ReadableStream / XHR / WebSocket instrumentation
  function markStreamToken(token, isStart) {
    const now = Date.now();
    let entry = inFlightStreams.get(token);
    if (!entry) {
      entry = { startedAt: now, lastEventAt: now, chunks: 0 };
      inFlightStreams.set(token, entry);
    } else {
      entry.lastEventAt = now;
      if (!isStart) {
        entry.chunks += 1;
      }
    }
    lastNetworkActivityAt = now;
    if (turnArmed && entry.startedAt >= turnArmedAt - 1500) {
      turnWorkObserved = true;
    }
    scheduleEvaluate();
  }

  function endStreamToken(token) {
    const now = Date.now();
    const entry = inFlightStreams.get(token);
    inFlightStreams.delete(token);
    lastNetworkActivityAt = now;
    if (turnArmed && entry && entry.startedAt >= turnArmedAt - 1500) {
      turnWorkObserved = true;
    }
    scheduleEvaluate();
  }

  try {
    const origFetch = window.fetch;
    if (typeof origFetch === "function") {
      window.fetch = function fetchHook() {
        const token = {};
        markStreamToken(token, true);
        let resultPromise;
        try {
          resultPromise = origFetch.apply(this, arguments);
        } catch (err) {
          endStreamToken(token);
          throw err;
        }
        return Promise.resolve(resultPromise).then(
          (response) => {
            lastNetworkActivityAt = Date.now();
            try {
              if (response && response.body && typeof response.body.getReader === "function") {
                const body = response.body;
                const origGetReader = body.getReader.bind(body);
                body.getReader = function getReaderHook() {
                  const reader = origGetReader.apply(this, arguments);
                  if (reader && typeof reader.read === "function") {
                    const origRead = reader.read.bind(reader);
                    reader.read = function readHook() {
                      return origRead.apply(this, arguments).then(
                        (chunk) => {
                          if (chunk && chunk.done) {
                            endStreamToken(token);
                          } else {
                            markStreamToken(token, false);
                          }
                          return chunk;
                        },
                        (err) => {
                          endStreamToken(token);
                          throw err;
                        }
                      );
                    };
                  }
                  if (reader && typeof reader.cancel === "function") {
                    const origCancel = reader.cancel.bind(reader);
                    reader.cancel = function cancelHook() {
                      endStreamToken(token);
                      return origCancel.apply(this, arguments);
                    };
                  }
                  return reader;
                };
                // Safety cleanup if response body is never drained via getReader
                window.setTimeout(() => {
                  const entry = inFlightStreams.get(token);
                  if (entry && entry.chunks === 0 && Date.now() - entry.startedAt >= 3000) {
                    inFlightStreams.delete(token);
                  }
                }, 3200);
              } else {
                endStreamToken(token);
              }
            } catch (_) {
              endStreamToken(token);
            }
            return response;
          },
          (err) => {
            endStreamToken(token);
            throw err;
          }
        );
      };
    }
  } catch (_) {}

  try {
    const origXHROpen = XMLHttpRequest.prototype.open;
    const origXHRSend = XMLHttpRequest.prototype.send;
    if (typeof origXHROpen === "function" && typeof origXHRSend === "function") {
      XMLHttpRequest.prototype.open = function openHook() {
        this.__agXhrToken = {};
        return origXHROpen.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function sendHook() {
        const token = this.__agXhrToken || {};
        markStreamToken(token, true);
        const onProgress = () => markStreamToken(token, false);
        const onStateChange = () => {
          if (this.readyState === 3) {
            markStreamToken(token, false);
          }
        };
        const onDone = () => {
          this.removeEventListener("progress", onProgress);
          this.removeEventListener("readystatechange", onStateChange);
          this.removeEventListener("loadend", onDone);
          endStreamToken(token);
        };
        this.addEventListener("progress", onProgress);
        this.addEventListener("readystatechange", onStateChange);
        this.addEventListener("loadend", onDone);
        return origXHRSend.apply(this, arguments);
      };
    }
  } catch (_) {}

  try {
    const OrigWebSocket = window.WebSocket;
    if (typeof OrigWebSocket === "function") {
      const WrappedWebSocket = function WebSocketHook(url, protocols) {
        const ws =
          protocols !== undefined
            ? new OrigWebSocket(url, protocols)
            : new OrigWebSocket(url);
        try {
          ws.addEventListener("message", (evt) => {
            let size = 0;
            if (typeof evt.data === "string") {
              size = evt.data.length;
            } else if (evt.data && typeof evt.data.byteLength === "number") {
              size = evt.data.byteLength;
            }
            if (size > 24) {
              lastWsActivityAt = Date.now();
              if (turnArmed) {
                wsFramesSinceArm += 1;
                if (wsFramesSinceArm >= 2) {
                  turnWorkObserved = true;
                }
              }
              scheduleEvaluate();
            }
          });
        } catch (_) {}
        return ws;
      };
      WrappedWebSocket.prototype = OrigWebSocket.prototype;
      WrappedWebSocket.CONNECTING = OrigWebSocket.CONNECTING;
      WrappedWebSocket.OPEN = OrigWebSocket.OPEN;
      WrappedWebSocket.CLOSING = OrigWebSocket.CLOSING;
      WrappedWebSocket.CLOSED = OrigWebSocket.CLOSED;
      window.WebSocket = WrappedWebSocket;
    }
  } catch (_) {}

  function collectRootsForScan() {
    const roots = [document];
    shadowRoots.forEach((sr) => {
      if (sr.host && sr.host.isConnected) {
        roots.push(sr);
      } else {
        shadowRoots.delete(sr);
      }
    });
    return roots;
  }

  function scanControlsAcrossDOM() {
    discoverShadowRoots(document);
    const roots = collectRootsForScan();

    let hasStopButton = false;
    const approvalLabels = [];

    for (let r = 0; r < roots.length; r += 1) {
      let buttons;
      try {
        buttons = roots[r].querySelectorAll("button, [role=\"button\"]");
      } catch (_) {
        continue;
      }
      for (let i = 0; i < buttons.length; i += 1) {
        const btn = buttons[i];
        if (
          !isElementVisible(btn) ||
          btn.disabled ||
          btn.getAttribute("aria-disabled") === "true"
        ) {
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
    }

    return {
      hasStopButton,
      hasApprovalButton: approvalLabels.length > 0,
      approvalSignature: approvalLabels.sort().join("|"),
    };
  }

  function hasActiveTurnStream(now) {
    let active = false;
    inFlightStreams.forEach((entry, token) => {
      const age = now - entry.startedAt;
      if (age >= 900000) {
        inFlightStreams.delete(token);
        return;
      }
      if (turnArmed && entry.startedAt >= turnArmedAt - 1500) {
        // Long-held idle SSE/poll streams shouldn't hold completion indefinitely
        // if no chunk arrived in the last 12 seconds.
        if (now - entry.lastEventAt < 12000) {
          active = true;
        }
      }
    });
    return active;
  }

  function evaluateState() {
    const now = Date.now();

    // Check if an editor just cleared on submit (catches icon-only Send buttons)
    if (
      !turnArmed &&
      activeEditor &&
      lastTypedTextLength > 0 &&
      now - lastTypedAt < 180000 &&
      location.pathname === turnPathname
    ) {
      if (!activeEditor.isConnected || readEditorText(activeEditor).length === 0) {
        lastTypedTextLength = 0;
        lastTypedAt = 0;
        armTurn(false);
      }
    }

    if (turnArmed && location.pathname !== turnPathname) {
      turnPathname = location.pathname;
    }

    const { hasStopButton, hasApprovalButton, approvalSignature } =
      scanControlsAcrossDOM();

    // 1. Track Stop / Cancel button across light & shadow DOM
    if (hasStopButton) {
      lastStopSeenAt = now;
      if (stopVisibleSince === 0) {
        stopVisibleSince = now;
      }
      if (now - stopVisibleSince >= 900) {
        armTurn(true);
      }
    } else {
      stopVisibleSince = 0;
    }

    // 2. Track newly appeared approval buttons while armed
    if (hasApprovalButton) {
      const isNewApproval =
        approvalSignature.length > 0 && approvalSignature !== lastApprovalSignature;
      if (isNewApproval && turnArmed && !hasStopButton) {
        if (approvalCandidateSince === 0) {
          approvalCandidateSince = now;
        } else if (now - approvalCandidateSince >= 2200) {
          lastApprovalSignature = approvalSignature;
          emitTurnFinished("needs_input");
          return;
        }
      }
    } else {
      approvalCandidateSince = 0;
      lastApprovalSignature = "";
    }

    // 3. Evaluate turn completion
    if (turnArmed && turnWorkObserved) {
      const activeStream = hasActiveTurnStream(now);
      const lastActivityAt = Math.max(
        lastDomMutationAt,
        lastNetworkActivityAt,
        lastWsActivityAt,
        lastStopSeenAt
      );
      const stillRunning =
        hasStopButton || activeStream || now - lastActivityAt < 2500;

      if (!stillRunning && now - turnArmedAt >= 1500) {
        lastApprovalSignature = approvalSignature;
        emitTurnFinished(hasApprovalButton ? "needs_input" : "completed");
      }
    }
  }

  function scheduleEvaluate() {
    if (scanTimer) {
      return;
    }
    scanTimer = window.setTimeout(() => {
      scanTimer = 0;
      evaluateState();
    }, 200);
  }

  function bootstrapDOM() {
    if (document.documentElement) {
      attachMutationObserver(document.documentElement);
      discoverShadowRoots(document);
    }
  }

  if (document.documentElement) {
    bootstrapDOM();
  } else {
    document.addEventListener("readystatechange", bootstrapDOM);
  }
  document.addEventListener("DOMContentLoaded", bootstrapDOM);

  window.setInterval(evaluateState, 400);
})();

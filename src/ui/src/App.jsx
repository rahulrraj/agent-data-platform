import React, { useCallback, useEffect, useRef, useState } from "react";
import Sidebar from "./components/Sidebar.jsx";
import Composer from "./components/Composer.jsx";
import LoginScreen from "./components/LoginScreen.jsx";
import { Message, Welcome } from "./components/Message.jsx";
import { MenuIcon, MoonIcon, Sparkle, SunIcon } from "./components/icons.jsx";
import { getHealth, getReadiness, getSessions, streamChat } from "./api.js";
import {
  clearTokens,
  getAuthConfig,
  getCurrentPrincipal,
  getValidAccessToken,
  handleCallback,
  isAuthError,
  startLogin,
} from "./auth.js";
import { loadSessions, reconcileSessions, saveSessions } from "./sessions.js";
import { loadRuntimeConfig } from "./config.js";

// M-28: collision-proof, unguessable ids. crypto.randomUUID() needs a
// secure context (localhost / https); fall back only where it is absent.
const uid = () =>
  globalThis.crypto?.randomUUID?.() ??
  Math.random().toString(36).slice(2) + Date.now().toString(36);

// m-41(e): one title rule for both branches — first 42 chars plus an
// ellipsis only when the message was actually cut.
const titleFor = (msg) =>
  msg.length > 42 ? msg.slice(0, 42) + "…" : msg;

function prettyModel(label) {
  // "strands:ollama:qwen2.5:1.5b" -> "qwen2.5:1.5b · strands/ollama"
  if (!label) return "";
  const parts = label.split(":");
  if (parts.length >= 3) {
    const [fw, prov, ...rest] = parts;
    return `${rest.join(":")} · ${fw}/${prov}`;
  }
  return label;
}

export default function App() {
  // m-41(a)(b): sessions are loaded once, and the initial conversation
  // is the most recently *active* one (max updatedAt, matching the
  // sidebar's sort), not simply the first in stored order.
  // Per-user history: the initial load is scoped to the principal
  // stored from a previous sign-in in this tab (null in dev mode =
  // everything); the post-login reconcile below drops anything the
  // server does not list for the current user.
  const [initialSessions] = useState(() => loadSessions(getCurrentPrincipal()));
  const [sessions, setSessions] = useState(initialSessions);
  const [activeId, setActiveId] = useState(() => {
    let best = null;
    for (const s of initialSessions) {
      if (!best || (s.updatedAt || 0) > (best.updatedAt || 0)) best = s;
    }
    return best?.id ?? null;
  });
  const [streaming, setStreaming] = useState(false);
  const [apiOk, setApiOk] = useState(null);
  const [readyOk, setReadyOk] = useState(null);
  const [readyFailing, setReadyFailing] = useState([]);
  const [storageWarning, setStorageWarning] = useState(false);
  const [modelLabel, setModelLabel] = useState("");
  const [sidebarOpen, setSidebarOpen] = useState(false);
  // m-40: the theme initializer is guarded like sessions are — in a
  // browser with storage blocked, getItem throwing during render
  // used to blank the whole app.
  const [theme, setTheme] = useState(() => {
    try {
      return localStorage.getItem("agent.theme") || "light";
    } catch {
      return "light";
    }
  });
  const [composerFocusKey, setComposerFocusKey] = useState(0);
  // ADR 0008: "checking" while a possible OIDC callback / stored
  // session resolves; "login" shows only the login screen (no API
  // calls); "unconfigured" when the runtime config has no
  // issuer/client id; "authenticated" renders the app. Nothing below
  // fetches until authenticated — the health effect and the save
  // effect are gated on this state.
  const [authStatus, setAuthStatus] = useState("checking");
  const [authError, setAuthError] = useState(null);
  const [loginBusy, setLoginBusy] = useState(false);
  const authInitRef = useRef(false);
  const abortRef = useRef(null);
  // Per-user history: the signed-in principal (id_token `sub`, read
  // from auth storage once authentication resolves; null in dev
  // mode). Scopes local loads/saves and the server reconciliation,
  // so one user never sees another user's local sessions.
  const principalRef = useRef(null);
  const reconcileRef = useRef(false);
  const sessionsRef = useRef(initialSessions);

  useEffect(() => {
    sessionsRef.current = sessions;
  }, [sessions]);
  // m-36: which session the in-flight stream belongs to, so the
  // finally block below can tell a stale stream from the current one.
  const streamingSidRef = useRef(null);
  const streamingRef = useRef(false);
  const activeIdRef = useRef(activeId);
  const bottomRef = useRef(null);
  const chatRef = useRef(null);
  // M-29: auto-scroll only while the user is already near the bottom.
  const nearBottomRef = useRef(true);
  const [showJump, setShowJump] = useState(false);
  // m-39: last localStorage save time, for throttling saves mid-stream.
  const lastSaveRef = useRef(0);

  useEffect(() => {
    streamingRef.current = streaming;
  }, [streaming]);

  useEffect(() => {
    activeIdRef.current = activeId;
  }, [activeId]);

  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    try {
      localStorage.setItem("agent.theme", theme);
    } catch {
      setStorageWarning(true);
    }
  }, [theme]);

  // M-26 + m-39: quota-safe save, throttled while a stream is running
  // (saving the whole session list on every token is the O(n^2) half
  // of the long-output cost). A throttled save is flushed by the
  // effect re-running when streaming ends (streaming is a dep).
  useEffect(() => {
    // ADR 0008: nothing is persisted before authentication either —
    // the login screen must leave no trace beyond the auth module's
    // own sessionStorage. (Sessions cannot change pre-login anyway;
    // this guards the mount-time save of the loaded list.)
    if (authStatus !== "authenticated") return;
    if (streaming) {
      const now = Date.now();
      if (now - lastSaveRef.current < 500) return;
      lastSaveRef.current = now;
    } else {
      lastSaveRef.current = Date.now();
    }
    setStorageWarning(!saveSessions(sessions, principalRef.current).ok);
  }, [sessions, streaming, authStatus]);

  // m-41(d): another tab editing history no longer silently loses to
  // last-writer-wins — reload from storage on `storage` events, unless
  // this tab is mid-stream (its in-flight patches would be clobbered).
  useEffect(() => {
    const onStorage = (e) => {
      if (e.key !== "agent.sessions" || streamingRef.current) return;
      const fresh = loadSessions(principalRef.current);
      setSessions(fresh);
      if (
        activeIdRef.current &&
        !fresh.some((s) => s.id === activeIdRef.current)
      ) {
        setActiveId(null);
      }
    };
    window.addEventListener("storage", onStorage);
    return () => window.removeEventListener("storage", onStorage);
  }, []);

  // ADR 0008: resolve authentication once, on mount. Order: the
  // dev-only bypass, then fail-visible unconfigured state, then a
  // possible OIDC callback (code exchange + claim checks), then a
  // stored session (with silent renewal when a refresh token
  // exists). A callback or renewal failure lands on the login gate
  // with the error shown — never on the app, and never silently
  // anonymous. The ref guard makes a StrictMode double-effect in
  // dev resolve once: the callback consumes its pending state, so a
  // second run would find no callback and fall through to the
  // stored token anyway, but resolving once keeps it unambiguous.
  useEffect(() => {
    if (authInitRef.current) return;
    authInitRef.current = true;
    (async () => {
      // Runtime config first: the OIDC/API values arrive from
      // /config.json (rendered at deploy time), not the bundle. A
      // failed load resolves to empty, which lands on "unconfigured"
      // below — never on the app, and never silently anonymous.
      const runtime = await loadRuntimeConfig();
      const config = getAuthConfig(runtime);
      if (config.authDisabled) {
        // Dev mode: no identity — the server lists everything and
        // local sessions stay unscoped, as before.
        principalRef.current = null;
        setAuthStatus("authenticated");
        return;
      }
      if (!config.configured) {
        setAuthStatus("unconfigured");
        return;
      }
      try {
        const cb = await handleCallback(config);
        if (cb.handled) {
          principalRef.current = getCurrentPrincipal();
          setAuthStatus("authenticated");
          return;
        }
      } catch (e) {
        setAuthError(e.message);
        setAuthStatus("login");
        return;
      }
      try {
        const token = await getValidAccessToken(config);
        if (token) principalRef.current = getCurrentPrincipal();
        setAuthStatus(token ? "authenticated" : "login");
      } catch {
        clearTokens();
        setAuthStatus("login");
      }
    })();
  }, []);

  // Per-user history: once per login, reconcile the local copy
  // against the server's listing for this user (GET /api/sessions).
  // Local sessions the server does not list — another user's
  // sessions left in this browser, or ones deleted server-side —
  // are dropped from view (and, via the save effect, from storage).
  // A failed fetch leaves the local copy untouched: a transient
  // outage must not wipe history. A 401 routes back to login.
  useEffect(() => {
    if (authStatus !== "authenticated") {
      reconcileRef.current = false;
      return undefined;
    }
    if (reconcileRef.current) return undefined;
    reconcileRef.current = true;
    let cancelled = false;
    (async () => {
      try {
        const data = await getSessions();
        if (cancelled) return;
        const reconciled = reconcileSessions(
          sessionsRef.current,
          data?.sessions,
          principalRef.current
        );
        setSessions(reconciled);
        if (
          activeIdRef.current &&
          !reconciled.some((s) => s.id === activeIdRef.current)
        ) {
          setActiveId(null);
        }
      } catch (e) {
        if (cancelled) return;
        if (isAuthError(e)) {
          clearTokens();
          setAuthStatus("login");
        }
        // Any other failure: keep the local copy as-is.
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [authStatus]);

  const handleLogin = useCallback(async () => {
    setLoginBusy(true);
    setAuthError(null);
    try {
      // On success the browser leaves the page for the provider;
      // busy stays set. On failure (e.g. discovery down) the error
      // shows on the login screen and the button re-enables.
      await startLogin(getAuthConfig());
    } catch (e) {
      setAuthError(e.message);
      setLoginBusy(false);
    }
  }, []);

  // M-27: liveness + readiness, polled and re-checked on focus and
  // after a send failure (see send's catch). `null` = check in flight.
  const checkHealth = useCallback(async () => {
    try {
      const h = await getHealth();
      setApiOk(true);
      setModelLabel(h.model || "");
    } catch (e) {
      // ADR 0008: a 401 drops the token (api.js) and re-authenticates
      // — route back to the login gate instead of showing "offline".
      if (isAuthError(e)) {
        clearTokens();
        setModelLabel("");
        setApiOk(null);
        setAuthStatus("login");
        return;
      }
      setApiOk(false);
      // m-43: hide the pill rather than showing a stale model after
      // the API goes away or restarts with a different model; the
      // next successful poll restores it.
      setModelLabel("");
    }
    try {
      const r = await getReadiness();
      setReadyOk(r.ok);
      setReadyFailing(r.ok ? [] : r.body?.failing || []);
    } catch (e) {
      if (isAuthError(e)) {
        clearTokens();
        setReadyOk(null);
        setAuthStatus("login");
        return;
      }
      setReadyOk(null);
    }
  }, []);

  useEffect(() => {
    // ADR 0008: no API calls before authentication — not even the
    // health/ready probes. The gate also stops the poll when a 401
    // routes back to login (the effect cleans up on status change).
    if (authStatus !== "authenticated") return undefined;
    checkHealth();
    const timer = setInterval(checkHealth, 30000);
    window.addEventListener("focus", checkHealth);
    return () => {
      clearInterval(timer);
      window.removeEventListener("focus", checkHealth);
    };
  }, [checkHealth, authStatus]);

  const active = sessions.find((s) => s.id === activeId) || null;

  const handleScroll = useCallback(() => {
    const el = chatRef.current;
    if (!el) return;
    const near =
      el.scrollHeight - el.scrollTop - el.clientHeight <= 80;
    nearBottomRef.current = near;
    setShowJump(!near);
  }, []);

  const jumpToLatest = useCallback(() => {
    nearBottomRef.current = true;
    setShowJump(false);
    bottomRef.current?.scrollIntoView({ behavior: "smooth", block: "end" });
  }, []);

  useEffect(() => {
    if (nearBottomRef.current) {
      bottomRef.current?.scrollIntoView({ behavior: "smooth", block: "end" });
    }
  }, [active?.messages?.length, active?.messages?.at(-1)?.content]);

  const patchSession = useCallback((sid, fn) => {
    setSessions((prev) =>
      prev.map((s) =>
        s.id === sid ? { ...s, ...fn(s), updatedAt: Date.now() } : s
      )
    );
  }, []);

  const stop = useCallback(() => abortRef.current?.abort(), []);

  // m-37: Esc stops a stream no matter where focus is — the stop
  // button's "Stop (Esc)" title promises this, but the old handler
  // lived only on the textarea, so Esc did nothing after clicking
  // Stop or anywhere else. Active only while streaming.
  useEffect(() => {
    if (!streaming) return undefined;
    const onKeyDown = (e) => {
      if (e.key === "Escape") stop();
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [streaming, stop]);

  // m-36: switching conversations aborts the in-flight stream instead
  // of leaving the global `streaming` flag blocking sends in the new
  // conversation while the stop button there aborts the old stream.
  const selectSession = useCallback(
    (id) => {
      if (id !== activeIdRef.current) stop();
      setActiveId(id);
      setSidebarOpen(false);
    },
    [stop]
  );

  const newChat = useCallback(() => {
    stop();
    setActiveId(null);
    setSidebarOpen(false);
    // m-44: focus the composer for the new conversation.
    setComposerFocusKey((k) => k + 1);
  }, [stop]);

  const deleteSession = useCallback(
    (sid) => {
      // m-36: deleting the streaming session aborts its stream; the
      // in-flight patches then target a deleted id and are no-ops,
      // instead of resurrecting a partial answer.
      if (sid === streamingSidRef.current) stop();
      setSessions((prev) => prev.filter((s) => s.id !== sid));
      if (activeId === sid) setActiveId(null);
    },
    [activeId, stop]
  );

  const send = useCallback(
    async (text, targetSid = null) => {
      const msg = text.trim();
      // m-41(c): the send guard itself checks API state, so Welcome
      // suggestion chips (which bypass the composer's `disabled`) can
      // no longer fire a doomed fetch while offline/not-ready.
      if (!msg || streaming || apiOk === false || readyOk === false) return;

      let sid = targetSid || activeId;
      if (!sid || !sessions.some((s) => s.id === sid)) {
        sid = uid();
        const fresh = {
          id: sid,
          title: titleFor(msg),
          messages: [],
          updatedAt: Date.now(),
        };
        setSessions((prev) => [fresh, ...prev]);
        setActiveId(sid);
      } else {
        patchSession(sid, (s) => ({
          title: s.messages.length === 0 ? titleFor(msg) : s.title,
        }));
      }

      const userMsg = { role: "user", content: msg };
      const asstMsg = {
        role: "assistant",
        content: "",
        tools: [],
        streaming: true,
      };
      setSessions((prev) =>
        prev.map((s) =>
          s.id === sid
            ? { ...s, messages: [...s.messages, userMsg, asstMsg], updatedAt: Date.now() }
            : s
        )
      );

      const ctrl = new AbortController();
      abortRef.current = ctrl;
      streamingSidRef.current = sid;
      setStreaming(true);
      // M-24/M-25: content/tools live outside the try so the catch can
      // preserve the partial answer instead of replacing it with the
      // error text. A mid-stream `error` event and an EOF without
      // [DONE] ("Incomplete reply…") both land here with partial state.
      let content = "";
      const tools = [];
      try {
        for await (const ev of streamChat(msg, sid, ctrl.signal)) {
          if (ev.type === "text") content += ev.payload || "";
          else if (ev.type === "tool" && !tools.includes(ev.payload))
            tools.push(ev.payload);
          else if (ev.type === "error")
            throw new Error(ev.error || `Request failed (${ev.status || "?"})`);
          patchSession(sid, (s) => ({
            messages: s.messages.map((m, i) =>
              i === s.messages.length - 1
                ? { ...m, content, tools: [...tools] }
                : m
            ),
          }));
        }
        patchSession(sid, (s) => ({
          messages: s.messages.map((m, i) =>
            i === s.messages.length - 1
              ? { ...m, streaming: false, completed: true }
              : m
          ),
        }));
      } catch (e) {
        if (isAuthError(e)) {
          // ADR 0008: a 401 mid-stream ends the turn — drop the
          // placeholder assistant message (never a partial reply),
          // keep the user's message, and route to the login gate.
          // No health re-check: api.js already dropped the tokens,
          // and checkHealth must not fire unauthenticated.
          clearTokens();
          patchSession(sid, (s) => ({
            messages: s.messages.filter(
              (m, i) => !(i === s.messages.length - 1 && m.role === "assistant")
            ),
          }));
          setAuthStatus("login");
        } else if (e.name === "AbortError") {
          // User stopped: keep whatever arrived, no error banner.
          // m-42: mark it aborted so the tool pill never claims "Used".
          patchSession(sid, (s) => ({
            messages: s.messages.map((m, i) =>
              i === s.messages.length - 1
                ? { ...m, streaming: false, content, tools: [...tools], aborted: true }
                : m
            ),
          }));
        } else {
          patchSession(sid, (s) => ({
            messages: s.messages.map((m, i) =>
              i === s.messages.length - 1
                ? {
                    ...m,
                    streaming: false,
                    content,
                    tools: [...tools],
                    partial: content.length > 0,
                    errorMessage: e.message,
                  }
                : m
            ),
          }));
          // M-27: a send failure may mean the API went away — re-check.
          checkHealth();
        }
      } finally {
        // m-36: only the stream that is still current may clear the
        // shared flags — an older stream finishing late must not
        // clear a newer stream's controller or `streaming` flag.
        if (abortRef.current === ctrl) {
          abortRef.current = null;
          streamingSidRef.current = null;
          setStreaming(false);
        }
      }
    },
    [activeId, sessions, streaming, patchSession, checkHealth, apiOk, readyOk]
  );

  // Retry after a partial/error message: re-ask the preceding user turn
  // as a fresh turn, leaving the partial answer in place above it.
  const retry = useCallback(
    (sid, msgIndex) => {
      const session = sessions.find((s) => s.id === sid);
      const prev = session?.messages?.[msgIndex - 1];
      if (prev?.role === "user") {
        setActiveId(sid);
        send(prev.content, sid);
      }
    },
    [sessions, send]
  );

  // ADR 0008: before authentication the app is ONLY the login
  // screen. All hooks above have run; the effects that fetch or
  // persist are gated on authStatus, so this early return makes no
  // API calls.
  if (authStatus !== "authenticated") {
    return (
      <LoginScreen
        status={authStatus}
        error={authError}
        busy={loginBusy}
        onSignIn={handleLogin}
      />
    );
  }

  return (
    <div className="app">
      <Sidebar
        open={sidebarOpen}
        sessions={[...sessions].sort((a, b) => b.updatedAt - a.updatedAt)}
        activeId={activeId}
        onNew={newChat}
        onSelect={selectSession}
        onDelete={deleteSession}
        onClose={() => setSidebarOpen(false)}
        apiOk={apiOk}
      />
      <main className="main">
        <header className="topbar">
          <button
            className="icon-btn menu-btn"
            onClick={() => setSidebarOpen((v) => !v)}
            title="Conversations"
            aria-label="Toggle conversations sidebar"
          >
            <MenuIcon />
          </button>
          <div className="brand">
            <Sparkle size={20} />
            <span className="brand-name">Agent</span>
            {modelLabel && (
              <span className="model-pill" title={modelLabel}>
                {prettyModel(modelLabel)}
              </span>
            )}
          </div>
          <button
            className="icon-btn"
            onClick={() => setTheme((t) => (t === "light" ? "dark" : "light"))}
            title="Toggle theme"
            aria-label="Toggle light/dark theme"
          >
            {theme === "light" ? <MoonIcon /> : <SunIcon />}
          </button>
        </header>

        <div
          className="chat"
          ref={chatRef}
          onScroll={handleScroll}
          aria-live="polite"
        >
          <div className="chat-inner">
            {!active || active.messages.length === 0 ? (
              <Welcome
                onSuggest={send}
                disabled={apiOk === false || readyOk === false}
              />
            ) : (
              active.messages.map((m, i) => (
                <Message
                  key={i}
                  message={m}
                  onRetry={
                    m.errorMessage ? () => retry(active.id, i) : undefined
                  }
                />
              ))
            )}
            <div ref={bottomRef} />
          </div>
        </div>

        {showJump && active?.messages?.length > 0 && (
          <button className="jump-latest" onClick={jumpToLatest}>
            ↓ Jump to latest
          </button>
        )}

        {apiOk === false && (
          <div className="api-banner" role="alert">
            Can’t reach the API. Start it with{" "}
            <code>python -m agent_api.main</code> (port 8000).
          </div>
        )}

        {apiOk === true && readyOk === false && (
          <div className="api-banner" role="alert">
            API is up but not ready
            {readyFailing.length > 0 && `: ${readyFailing.join(", ")}`}. Sending
            is disabled until it recovers.
          </div>
        )}

        {storageWarning && (
          <div className="api-banner" role="alert">
            Storage full — new messages may not be saved. Delete old
            conversations to free space.
          </div>
        )}

        <Composer
          onSend={send}
          onStop={stop}
          streaming={streaming}
          disabled={apiOk === false || readyOk === false}
          focusKey={composerFocusKey}
        />
      </main>
    </div>
  );
}

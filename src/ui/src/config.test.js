import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  emptyRuntimeConfig,
  getRuntimeConfig,
  loadRuntimeConfig,
  normalizeRuntimeConfig,
  resetRuntimeConfig,
} from "./config.js";

function configFetch(body, ok = true, status = 200) {
  return vi.fn(async (url) => {
    expect(String(url)).toBe("/config.json");
    return {
      ok,
      status,
      json: async () => body,
    };
  });
}

beforeEach(() => {
  resetRuntimeConfig();
  vi.restoreAllMocks();
});

afterEach(() => {
  resetRuntimeConfig();
  vi.restoreAllMocks();
});

describe("normalizeRuntimeConfig", () => {
  it("passes values through and strips trailing slashes", () => {
    expect(
      normalizeRuntimeConfig({
        issuer: "https://example.okta.com/",
        clientId: "cid",
        audience: "aud",
        apiUrl: "https://api.example.com/",
        authDisabled: true,
      })
    ).toEqual({
      issuer: "https://example.okta.com",
      clientId: "cid",
      audience: "aud",
      apiUrl: "https://api.example.com",
      authDisabled: true,
    });
  });

  it("falls back to empty for missing, null, or mistyped fields", () => {
    expect(normalizeRuntimeConfig(null)).toEqual(emptyRuntimeConfig());
    expect(normalizeRuntimeConfig("nope")).toEqual(emptyRuntimeConfig());
    expect(
      normalizeRuntimeConfig({ issuer: 42, clientId: null, authDisabled: "true" })
    ).toEqual(emptyRuntimeConfig());
  });
});

describe("loadRuntimeConfig", () => {
  it("loads and caches /config.json (one fetch for two loads)", async () => {
    const fetchFn = configFetch({
      issuer: "https://example.okta.com",
      clientId: "cid",
    });
    const first = await loadRuntimeConfig(fetchFn);
    expect(first.issuer).toBe("https://example.okta.com");
    expect(first.clientId).toBe("cid");
    await expect(loadRuntimeConfig(fetchFn)).resolves.toBe(first);
    expect(fetchFn).toHaveBeenCalledTimes(1);
    // Synchronous readers see the loaded values after the load.
    expect(getRuntimeConfig()).toBe(first);
  });

  it("returns the empty config before anything is loaded", () => {
    expect(getRuntimeConfig()).toEqual(emptyRuntimeConfig());
  });

  it("resolves to empty on a non-OK response", async () => {
    await expect(
      loadRuntimeConfig(configFetch(null, false, 404))
    ).resolves.toEqual(emptyRuntimeConfig());
  });

  it("resolves to empty when the body is not JSON", async () => {
    const fetchFn = vi.fn(async () => ({
      ok: true,
      status: 200,
      json: async () => {
        throw new Error("not json");
      },
    }));
    await expect(loadRuntimeConfig(fetchFn)).resolves.toEqual(
      emptyRuntimeConfig()
    );
  });

  it("resolves to empty when the fetch itself throws", async () => {
    const fetchFn = vi.fn(async () => {
      throw new Error("network down");
    });
    await expect(loadRuntimeConfig(fetchFn)).resolves.toEqual(
      emptyRuntimeConfig()
    );
  });

  it("resetRuntimeConfig drops the cache so the next load fetches again", async () => {
    const fetchFn = configFetch({ issuer: "https://a.example" });
    await loadRuntimeConfig(fetchFn);
    resetRuntimeConfig();
    expect(getRuntimeConfig()).toEqual(emptyRuntimeConfig());
    await expect(loadRuntimeConfig(fetchFn)).resolves.toMatchObject({
      issuer: "https://a.example",
    });
    expect(fetchFn).toHaveBeenCalledTimes(2);
  });
});

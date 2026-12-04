/**
 * The shell bridge: `window.hiveopApp`, the one global the site reads (via its app-shell reader).
 * The shape is fixed with the site repo:
 *   { version: string, platform: 'ios'|'android', capabilities: string[], has(cap): boolean }
 * Injected before the site's scripts run, and only when the page origin is the site origin.
 * The site feature-detects by capability, never by version. Later slices append capabilities.
 */
import { ALPHA3_TO_ALPHA2 } from './countryCodes.ts';
import { PUSH_BRIDGE_JS } from './pushBridge.ts';

export type Platform = 'ios' | 'android';

export const BRIDGE_CAPABILITIES: readonly string[] = ['open-sheet', 'auth-bounce', 'storefront', 'push', 'open-settings', 'apple-sign-in', 'store-purchase'];

export interface Bridge {
  version: string;
  platform: Platform;
  capabilities: string[];
  has(capability: string): boolean;
}

/** Exact origin match (scheme + host + port). */
export function isSiteOrigin(pageOrigin: string, siteOrigin: string): boolean {
  return pageOrigin !== '' && pageOrigin === siteOrigin;
}

export function buildBridge(opts: { version: string; platform: Platform; capabilities?: readonly string[] }): Bridge {
  const capabilities = Object.freeze([...(opts.capabilities ?? BRIDGE_CAPABILITIES)]) as string[];
  return {
    version: opts.version,
    platform: opts.platform,
    capabilities,
    has: (cap: string) => capabilities.includes(cap),
  };
}

/**
 * The script the native shell injects at document start. Self-contained and origin-guarded in
 * the page itself, so even a shell that injects into every page exposes nothing off the site.
 */
export function buildBridgeScript(opts: { siteOrigin: string; version: string; platform: Platform }): string {
  const site = JSON.stringify(opts.siteOrigin);
  const version = JSON.stringify(opts.version).replace(/</g, '\\u003c');
  const platform = JSON.stringify(opts.platform);
  const caps = JSON.stringify(BRIDGE_CAPABILITIES);
  const alpha3 = JSON.stringify(ALPHA3_TO_ALPHA2);
  return `(function(){
  "use strict";
  if (window.location.origin !== ${site} || window.hiveopApp) return;
  var caps = Object.freeze(${caps}.filter(function (c) { return !(c === "push" && window.__hiveopNoPush === true) && !(c === "apple-sign-in" && ${platform} !== "ios") && !(c === "store-purchase" && window.__hiveopStorePurchase !== true); }));${PUSH_BRIDGE_JS}
  var A3 = ${alpha3};
  var pending = {}, seq = 0, listening = false;
  // The native channel, looked up when used (Android installs its object at document start,
  // possibly after this script). iOS replies through the returned Promise; Android through onmessage.
  function call(method, arg) {
    var payload = arg === undefined ? null : arg;
    if (${platform} === "ios") {
      var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.hiveop;
      if (!h || typeof h.postMessage !== "function") return Promise.reject(new Error("no native channel"));
      return h.postMessage({ m: method, a: payload });
    }
    var ch = window.hiveopNative;
    if (!ch || typeof ch.postMessage !== "function") return Promise.reject(new Error("no native channel"));
    if (!listening) {
      listening = true;
      ch.onmessage = function (e) {
        try {
          var r = JSON.parse(e.data), p = pending[r.id];
          if (!p) return;
          delete pending[r.id];
          if (r.ok) p.res(r.value); else p.rej(new Error(String(r.error || "native error")));
        } catch (_) {}
      };
    }
    return new Promise(function (res, rej) {
      var id = ++seq;
      pending[id] = { res: res, rej: rej };
      ch.postMessage(JSON.stringify({ id: id, m: method, a: payload }));
    });
  }
  function toAlpha2(c) {
    if (typeof c !== "string") return null;
    c = c.trim().toUpperCase();
    if (/^[A-Z]{2}$/.test(c)) return c;
    return Object.prototype.hasOwnProperty.call(A3, c) ? A3[c] : null;
  }
  var members = {
    version: ${version},
    platform: ${platform},
    capabilities: caps,
    has: function (c) { return caps.indexOf(c) !== -1; },
    storefront: function () {
      return call("storefront").then(function (r) { return { country: toAlpha2(r && r.country) }; });
    },
    openExternal: function (url) {
      if (typeof url !== "string" || !/^https:\\/\\//i.test(url)) return Promise.reject(new Error("openExternal takes https URLs only"));
      return call("openExternal", { url: url }).then(function () {});
    }
  };
  ${authBounceMembers(opts.platform)}
  // ph-06: iOS only. The native sheet replies { identityToken, nonce (RAW), name } or null when closed;
  // the page posts them to the backend, which checks sha256(nonce) against the token.
  if (caps.indexOf("apple-sign-in") !== -1) {
    members.appleSignIn = function () {
      return call("appleSignIn").then(function (r) {
        if (!r || typeof r.identityToken !== "string" || !r.identityToken || typeof r.nonce !== "string" || !r.nonce) return null;
        return { identityToken: r.identityToken, nonce: r.nonce, name: typeof r.name === "string" && r.name ? r.name : null };
      });
    };
  }
  // iap-04: the native shell sets window.__hiveopStorePurchase = true before this script only when
  // the RevenueCat SDK is configured (a public key is in the build). Outcomes only: the site never
  // reads entitlement from the shell; access changes when the backend has the store event.
  if (caps.indexOf("store-purchase") !== -1) {
    var OUTCOMES = ["purchased", "cancelled", "pending", "failed"];
    var outcomeOf = function (r) { return r && typeof r === "object" && OUTCOMES.indexOf(r.outcome) !== -1 ? r.outcome : "failed"; };
    var idOk = function (v, max) { return typeof v === "string" && v.trim() !== "" && v.length <= max; };
    members.storeOfferings = function () {
      return call("storeOfferings").then(function (r) {
        if (!Array.isArray(r)) return [];
        return r.filter(function (p) {
          return p && idOk(p.id, 256) && typeof p.price === "string" && p.price !== "" && (p.kind === "subscription" || p.kind === "pack");
        }).map(function (p) { return { id: p.id, price: p.price, kind: p.kind }; });
      });
    };
    members.storePurchase = function (productId) {
      if (!idOk(productId, 256)) return Promise.reject(new Error("storePurchase takes a product id"));
      return call("storePurchase", { productId: productId }).then(outcomeOf);
    };
    members.storeRestore = function () { return call("storeRestore").then(outcomeOf); };
    members.storeManageSubscriptions = function () { return call("storeManageSubscriptions").then(function () {}); };
    members.storeSetUser = function (userId) {
      if (!idOk(userId, 256)) return Promise.reject(new Error("storeSetUser takes a user id"));
      return call("storeSetUser", { userId: userId }).then(function () {});
    };
    members.storeClearUser = function () { return call("storeClearUser").then(function () {}); };
  }
  var more = pushMembers(window, caps, ${platform});
  for (var k in more) members[k] = more[k];
  var bridge = Object.freeze(members);
  Object.defineProperty(window, "hiveopApp", { value: bridge, writable: false, configurable: false, enumerable: true });
})();`;
}

/**
 * ph-04: `bounce(provider)` asks the native shell to open the secure sheet and resolves
 * 'opened' (a handoff came back; it is then delivered to onHandoff with the verifier the shell
 * kept) or 'cancelled'. iOS talks to a WKScriptMessageHandler with reply; Android to a
 * WebMessageListener object scoped to the site origin. The verifier never touches page storage.
 */
function authBounceMembers(platform: Platform): string {
  const send =
    platform === 'ios'
      ? `function send(provider) {
      var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.hiveopAuth;
      if (!h) return Promise.reject(new Error("auth bounce unavailable"));
      return Promise.resolve(h.postMessage({ provider: provider }));
    }`
      : `var waiting = {}, nextId = 1, wired = false;
    function wire(n) {
      if (wired) return;
      wired = true;
      n.onmessage = function (e) {
        var m; try { m = JSON.parse(e.data); } catch (_) { return; }
        var w = m && waiting[m.id];
        if (w) { delete waiting[m.id]; w(m); }
      };
    }
    function send(provider) {
      var n = window.hiveopAuthNative;
      if (!n || typeof n.postMessage !== "function") return Promise.reject(new Error("auth bounce unavailable"));
      wire(n);
      return new Promise(function (resolve) {
        var id = nextId++;
        waiting[id] = resolve;
        n.postMessage(JSON.stringify({ id: id, provider: provider }));
      });
    }`;
  return `if (caps.indexOf("auth-bounce") !== -1) {
    var listeners = [];
    ${send}
    members.bounce = function (provider) {
      if (provider !== "google" && provider !== "github" && provider !== "apple") return Promise.reject(new Error("unknown provider"));
      return send(provider).then(function (r) {
        if (r && r.result === "cancelled") return "cancelled";
        if (r && r.result === "handoff" && typeof r.handoff === "string" && typeof r.verifier === "string") {
          var p = { handoff: r.handoff, verifier: r.verifier };
          listeners.slice().forEach(function (f) { try { f(p); } catch (_) {} });
          return "opened";
        }
        throw new Error("bad auth reply");
      });
    };
    members.onHandoff = function (cb) {
      if (typeof cb !== "function") return function () {};
      listeners.push(cb);
      return function () { var i = listeners.indexOf(cb); if (i !== -1) listeners.splice(i, 1); };
    };
  }`;
}

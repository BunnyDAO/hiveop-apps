package io.hiveop.app;

/**
 * iap-04: the pure rules of the store-purchase bridge (kept free of RevenueCat so they are
 * unit-tested). The shell reports outcomes only; entitlement is decided by the backend.
 */
final class StorePolicy {
    static final String PURCHASED = "purchased";
    static final String CANCELLED = "cancelled";
    static final String PENDING = "pending";
    static final String FAILED = "failed";

    static final int MAX_ID = 256;

    private StorePolicy() {}

    /** A real Google public SDK key (goog_...), not the build's placeholder. Unconfigured builds hide the capability. */
    static boolean keyConfigured(String key) {
        return key != null && key.startsWith("goog_") && key.length() > 8 && !key.contains("PLACEHOLDER");
    }

    /** Google subscriptions are "productId:basePlanId"; the site and the backend use the bare product id. */
    static String productKey(String id) {
        if (id == null) return null;
        int i = id.indexOf(':');
        return i < 0 ? id : id.substring(0, i);
    }

    /** `wanted` (bare or full) names the store product `storeId`. */
    static boolean matches(String storeId, String wanted) {
        if (storeId == null || wanted == null) return false;
        return storeId.equals(wanted) || productKey(storeId).equals(wanted);
    }

    /** Index of the first store id that `wanted` names, or -1. */
    static int indexOfProduct(java.util.List<String> storeIds, String wanted) {
        for (int i = 0; i < storeIds.size(); i++) if (matches(storeIds.get(i), wanted)) return i;
        return -1;
    }

    /** An unresolvable product is a failed purchase (same as iOS), never a rejection; null when found. */
    static String outcomeForIndex(int index) {
        return index < 0 ? FAILED : null;
    }

    /** Non-blank and bounded, or null. */
    static String validUserId(String id) {
        if (id == null || id.trim().isEmpty() || id.length() > MAX_ID) return null;
        return id;
    }

    /** The HiveOp user id RevenueCat is logged in as. Purchases refuse until one is set. */
    static final class Session {
        private volatile String userId;

        boolean setUser(String id) {
            String ok = validUserId(id);
            if (ok == null) return false;
            userId = ok;
            return true;
        }

        void clear() {
            userId = null;
        }

        boolean hasUser() {
            return userId != null;
        }

        String userId() {
            return userId;
        }
    }
}

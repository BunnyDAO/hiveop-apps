package io.hiveop.app;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/** iap-04: the pure rules behind the store-purchase bridge (no RevenueCat, no network). */
public class StorePolicyTest {
    @Test
    public void onlyARealAndroidPublicKeyCountsAsConfigured() {
        assertTrue(StorePolicy.keyConfigured("goog_AbCdEfGhIjKlMnOp"));
        assertFalse(StorePolicy.keyConfigured(null));
        assertFalse(StorePolicy.keyConfigured(""));
        assertFalse(StorePolicy.keyConfigured("goog_PLACEHOLDER"));
        assertFalse(StorePolicy.keyConfigured("appl_AbCdEfGhIjKlMnOp"));
        assertFalse(StorePolicy.keyConfigured("sk_secretsecretsecret"));
        assertFalse(StorePolicy.keyConfigured("  goog_"));
    }

    @Test
    public void productKeyDropsTheGoogleBasePlanSuffix() {
        assertEquals("hiveop_pro_monthly", StorePolicy.productKey("hiveop_pro_monthly:monthly"));
        assertEquals("credits_small", StorePolicy.productKey("credits_small"));
        assertNull(StorePolicy.productKey(null));
    }

    @Test
    public void matchesAcceptsTheBareOrTheFullId() {
        assertTrue(StorePolicy.matches("hiveop_pro_monthly:monthly", "hiveop_pro_monthly"));
        assertTrue(StorePolicy.matches("hiveop_pro_monthly:monthly", "hiveop_pro_monthly:monthly"));
        assertFalse(StorePolicy.matches("hiveop_pro_monthly:monthly", "hiveop_pro"));
        assertFalse(StorePolicy.matches("credits_small", null));
    }

    @Test
    public void userIdMustBeNonBlankAndBounded() {
        assertEquals("user-1", StorePolicy.validUserId("user-1"));
        assertNull(StorePolicy.validUserId(null));
        assertNull(StorePolicy.validUserId("   "));
        assertNull(StorePolicy.validUserId(new String(new char[257]).replace('\0', 'x')));
    }

    @Test
    public void purchaseAndRestoreRefuseUntilAUserIsSet() {
        StorePolicy.Session s = new StorePolicy.Session();
        assertFalse(s.hasUser());
        assertNull(s.userId());
        assertTrue(s.setUser("user-1"));
        assertTrue(s.hasUser());
        assertEquals("user-1", s.userId());
        assertFalse(s.setUser(""));
        assertEquals("user-1", s.userId());
        s.clear();
        assertFalse(s.hasUser());
    }

    @Test
    public void outcomesAreTheFourContractValues() {
        assertEquals("purchased", StorePolicy.PURCHASED);
        assertEquals("cancelled", StorePolicy.CANCELLED);
        assertEquals("pending", StorePolicy.PENDING);
        assertEquals("failed", StorePolicy.FAILED);
    }

    @Test
    public void anUnknownProductIsAFailedOutcomeNotAnError() {
        java.util.List<String> ids = java.util.Arrays.asList("credits_small", "hiveop_pro_monthly:monthly");
        assertEquals(1, StorePolicy.indexOfProduct(ids, "hiveop_pro_monthly"));
        assertEquals(-1, StorePolicy.indexOfProduct(ids, "nope"));
        assertEquals(StorePolicy.FAILED, StorePolicy.outcomeForIndex(-1));
        assertNull(StorePolicy.outcomeForIndex(0));
    }
}

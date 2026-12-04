package io.hiveop.app;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import com.revenuecat.purchases.CustomerInfo;
import com.revenuecat.purchases.Offering;
import com.revenuecat.purchases.Offerings;
import com.revenuecat.purchases.Package;
import com.revenuecat.purchases.ProductType;
import com.revenuecat.purchases.PurchaseParams;
import com.revenuecat.purchases.Purchases;
import com.revenuecat.purchases.PurchasesConfiguration;
import com.revenuecat.purchases.PurchasesError;
import com.revenuecat.purchases.PurchasesErrorCode;
import com.revenuecat.purchases.interfaces.LogInCallback;
import com.revenuecat.purchases.interfaces.PurchaseCallback;
import com.revenuecat.purchases.interfaces.ReceiveCustomerInfoCallback;
import com.revenuecat.purchases.interfaces.ReceiveOfferingsCallback;
import com.revenuecat.purchases.models.StoreProduct;
import com.revenuecat.purchases.models.StoreTransaction;
import java.util.HashSet;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * iap-04: the `store-purchase` capability, natively. RevenueCat (Google Play Billing underneath)
 * does the buying; this class only lists offerings with localized prices, runs a purchase or a
 * restore, and reports an OUTCOME. It never reports entitlement: access changes when the backend
 * has the store event (PRD cross-repo contract).
 */
final class StoreBridge {
    interface Reply {
        void ok(Object value);

        void error(String message);
    }

    static final String[] METHODS = {"storeOfferings", "storePurchase", "storeRestore", "storeManageSubscriptions", "storeSetUser", "storeClearUser"};

    private final StorePolicy.Session session = new StorePolicy.Session();

    /** Configure RevenueCat once; false (and nothing configured) when the build carries no real public key. */
    static boolean configure(Context context) {
        if (!StorePolicy.keyConfigured(BuildConfig.REVENUECAT_ANDROID_KEY)) return false;
        try {
            if (!Purchases.isConfigured()) {
                Purchases.configure(new PurchasesConfiguration.Builder(context.getApplicationContext(), BuildConfig.REVENUECAT_ANDROID_KEY).build());
            }
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    static boolean handles(String method) {
        for (String m : METHODS) if (m.equals(method)) return true;
        return false;
    }

    void handle(Context context, String method, JSONObject args, Reply reply) {
        try {
            switch (method) {
                case "storeSetUser": setUser(args == null ? null : args.optString("userId", null), reply); break;
                case "storeClearUser": clearUser(reply); break;
                case "storeOfferings": offerings(reply); break;
                case "storePurchase": purchase(context, args == null ? null : args.optString("productId", null), reply); break;
                case "storeRestore": restore(reply); break;
                case "storeManageSubscriptions": manage(context, reply); break;
                default: reply.error("unknown method");
            }
        } catch (Exception e) {
            reply.error("store failed");
        }
    }

    private void setUser(String userId, Reply reply) {
        if (StorePolicy.validUserId(userId) == null) {
            reply.error("bad user id");
            return;
        }
        // The session is set only once RevenueCat has switched to this user, so no purchase runs under another id.
        session.clear();
        Purchases.getSharedInstance().logIn(userId, new LogInCallback() {
            @Override
            public void onReceived(CustomerInfo customerInfo, boolean created) {
                session.setUser(userId);
                reply.ok(JSONObject.NULL);
            }

            @Override
            public void onError(PurchasesError error) {
                reply.error("could not set user");
            }
        });
    }

    private void clearUser(Reply reply) {
        session.clear();
        if (Purchases.getSharedInstance().isAnonymous()) {
            reply.ok(JSONObject.NULL);
            return;
        }
        Purchases.getSharedInstance().logOut(new ReceiveCustomerInfoCallback() {
            @Override
            public void onReceived(CustomerInfo customerInfo) {
                reply.ok(JSONObject.NULL);
            }

            @Override
            public void onError(PurchasesError error) {
                reply.ok(JSONObject.NULL); // already signed out as far as the site is concerned
            }
        });
    }

    private void offerings(Reply reply) {
        Purchases.getSharedInstance().getOfferings(new ReceiveOfferingsCallback() {
            @Override
            public void onReceived(Offerings offerings) {
                try {
                    JSONArray out = new JSONArray();
                    Set<String> seen = new HashSet<>();
                    for (Offering o : offerings.getAll().values()) {
                        for (Package p : o.getAvailablePackages()) {
                            StoreProduct product = p.getProduct();
                            String id = StorePolicy.productKey(product.getId());
                            if (id == null || !seen.add(id)) continue;
                            out.put(new JSONObject()
                                .put("id", id)
                                .put("price", product.getPrice().getFormatted())
                                .put("kind", product.getType() == ProductType.SUBS ? "subscription" : "pack"));
                        }
                    }
                    reply.ok(out);
                } catch (Exception e) {
                    reply.error("offerings failed");
                }
            }

            @Override
            public void onError(PurchasesError error) {
                reply.error("offerings unavailable");
            }
        });
    }

    private void purchase(Context context, String productId, Reply reply) {
        if (!(context instanceof Activity)) {
            reply.error("no activity");
        } else if (StorePolicy.validUserId(productId) == null) {
            reply.error("bad product id");
        } else if (!session.hasUser()) {
            reply.error("no user set");
        } else {
            Activity activity = (Activity) context;
            Purchases.getSharedInstance().getOfferings(new ReceiveOfferingsCallback() {
                @Override
                public void onReceived(Offerings offerings) {
                    java.util.List<Package> packages = new java.util.ArrayList<>();
                    java.util.List<String> ids = new java.util.ArrayList<>();
                    for (Offering o : offerings.getAll().values()) {
                        for (Package p : o.getAvailablePackages()) {
                            packages.add(p);
                            ids.add(p.getProduct().getId());
                        }
                    }
                    int index = StorePolicy.indexOfProduct(ids, productId);
                    String unresolved = StorePolicy.outcomeForIndex(index);
                    if (unresolved != null) {
                        reply.ok(outcome(unresolved));
                        return;
                    }
                    Package target = packages.get(index);
                    Purchases.getSharedInstance().purchase(new PurchaseParams.Builder(activity, target).build(), new PurchaseCallback() {
                        @Override
                        public void onCompleted(StoreTransaction transaction, CustomerInfo customerInfo) {
                            reply.ok(outcome(StorePolicy.PURCHASED));
                        }

                        @Override
                        public void onError(PurchasesError error, boolean userCancelled) {
                            reply.ok(outcome(userCancelled ? StorePolicy.CANCELLED
                                : error.getCode() == PurchasesErrorCode.PaymentPendingError ? StorePolicy.PENDING : StorePolicy.FAILED));
                        }
                    });
                }

                @Override
                public void onError(PurchasesError error) {
                    reply.ok(outcome(StorePolicy.FAILED));
                }
            });
        }
    }

    private void restore(Reply reply) {
        if (!session.hasUser()) {
            reply.error("no user set");
            return;
        }
        Purchases.getSharedInstance().restorePurchases(new ReceiveCustomerInfoCallback() {
            @Override
            public void onReceived(CustomerInfo info) {
                // Outcome for the UI only: something came back, or nothing to restore (no change).
                boolean any = !info.getAllPurchasedProductIds().isEmpty();
                reply.ok(outcome(any ? StorePolicy.PURCHASED : StorePolicy.CANCELLED));
            }

            @Override
            public void onError(PurchasesError error) {
                reply.ok(outcome(StorePolicy.FAILED));
            }
        });
    }

    private void manage(Context context, Reply reply) {
        Uri uri = Uri.parse("https://play.google.com/store/account/subscriptions?package=" + context.getPackageName());
        try {
            context.startActivity(new Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            reply.ok(JSONObject.NULL);
        } catch (Exception e) {
            reply.error("could not open");
        }
    }

    private static JSONObject outcome(String value) {
        try {
            return new JSONObject().put("outcome", value);
        } catch (Exception e) {
            return new JSONObject();
        }
    }
}

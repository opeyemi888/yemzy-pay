"use strict";
const CACHE_NAME = "yemzy-pay-pwa-v186";
const CORE_ASSETS = [
  "./",
  "./index.html",
  "./maintenance.html",
  "./login.html",
  "./js/auth.js",
  "./register.html",
  "./forgot-password.html",
  "./reset-password.html",
  "./dashboard.html",
  "./notifications.html",
  "./support.html",
  "./support-chat.html",
  "./support-inbox.html",
  "./assets/support-chat.css",
  "./assets/support.css",
  "./js/support-chat.js",
  "./js/support-inbox.js",
  "./business-overview.html",
  "./business-finances.html",
  "./assets/business-insights.css",
  "./js/business-overview.js",
  "./js/business-finances.js",
  "./team-management.html",
  "./employees.html",
  "./employee-add.html",
  "./employee-profile.html",
  "./branches.html",
  "./employee-pay-settings.html",
  "./payroll.html",
  "./payments.html",
  "./salary-calculator.html",
  "./assets/salary-calculator.css",
  "./js/salary-calculator.js",
  "./payroll-approvals.html",
  "./create-payroll.html",
  "./payroll-detail.html",
  "./payroll-history.html",
  "./payroll-reports.html",
  "./manifest.webmanifest",
  "./assets/appearance.css",
  "./assets/page-transition.css",
  "./assets/page-transition.js",
  "./assets/plan-themes.css",
  "./assets/plan-experience.css",
  "./assets/dashboard-branding.css",
  "./assets/tier-dashboard.css",
  "./assets/dashboard-drawer.css",
  "./assets/global-visual-foundation.css",
  "./assets/plan-ui-polish.css",
  "./assets/premium-workspace.css",
  "./assets/responsive-foundation.css",
  "./assets/payroll-mobile-nav.css",
  "./assets/employee-directory.css",
  "./js/employee-directory.js",
  "./assets/app-navigation.css",
  "./js/plan-appearance.js",
  "./assets/payroll.css",
  "./assets/payments.css",
  "./assets/create-payroll.css",
  "./assets/payroll-detail.css",
  "./assets/payroll-reports.css",
  "./assets/payroll-approvals.css",
  "./js/appearance.js",
  "./js/notifications.js",
  "./js/support.js",
  "./js/payroll.js",
  "./js/payments.js",
  "./js/payroll-approvals.js",
  "./js/create-payroll.js",
  "./js/payroll-detail.js",
  "./js/payroll-history.js",
  "./js/payroll-reports.js",
  "./js/premium.js",
  "./assets/yemzy-app-icon.svg",
  "./assets/yemzy-logo.svg",
  "./assets/yemzy-logo-dark.svg",
  "./settings.html",
  "./business-settings.html",
  "./business-verification.html",
  "./cac-business-verification.html",
  "./non-cac-business-verification.html",
  "./assets/settings.css",
  "./assets/business-verification.css",
  "./assets/team-management.css",
  "./js/settings.js",
  "./js/business-verification.js",
  "./js/team-management.js",
  "./team-invitation.html",
  "./js/team-invitation.js"
];

self.addEventListener("install", event => {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then(cache => cache.addAll(CORE_ASSETS))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(key => key !== CACHE_NAME).map(key => caches.delete(key))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET" || new URL(request.url).origin !== self.location.origin) return;

  if (request.mode === "navigate") {
    event.respondWith(
      fetch(request).then(response => {
        if (response && response.ok) {
          const copy = response.clone();
          caches.open(CACHE_NAME).then(cache => cache.put(request, copy));
        }
        return response;
      }).catch(async () => {
        const cached = await caches.match(request, {ignoreSearch: true});
        return cached || caches.match("./dashboard.html");
      })
    );
    return;
  }

  const url = new URL(request.url);
  if (!/\.(?:html|css|js|svg|webmanifest)$/.test(url.pathname)) return;
  event.respondWith(
    fetch(request).then(response => {
      if (response && response.ok) {
        const copy = response.clone();
        caches.open(CACHE_NAME).then(cache => cache.put(request, copy));
      }
      return response;
    }).catch(() => caches.match(request, {ignoreSearch: true}))
  );
});

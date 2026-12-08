/* YEMZY PAY — LAYOUT */

.container { width: 100%; max-width: 1180px; margin: 0 auto; padding-left: 20px; padding-right: 20px; }

.site-header {
    position: sticky; top: 0; z-index: 50;
    background-color: rgba(255,255,255,0.95);
    border-bottom: 1px solid #E2E8F0;
}
.navbar { display: flex; align-items: center; justify-content: space-between; min-height: 72px; }
.nav-actions { display: flex; align-items: center; gap: 18px; }

.hero-section { padding: 72px 0 72px; background-color: #F4F7FA; }
.hero-content { display: grid; grid-template-columns: 1.1fr 0.9fr; gap: 48px; align-items: center; }
.hero-text h1 span { color: #0F9D75; display: block; }
.hero-actions { display: flex; gap: 12px; flex-wrap: wrap; }
.hero-visual { position: relative; }
.preview-heading { display: flex; align-items: flex-start; justify-content: space-between; gap: 16px; }
.preview-row { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 8px 0; }
.floating-note { position: absolute; left: -12px; bottom: -18px; display: flex; align-items: center; gap: 8px; }

.features-section { padding: 72px 0; }
.section-heading { max-width: 640px; margin-bottom: 36px; }
.features-grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 20px; }

.cta-section { padding: 64px 0; }
.cta-content { text-align: center; max-width: 700px; margin: 0 auto; }
.cta-content p { margin-bottom: 24px; }

.site-footer { padding: 36px 0; }
.footer-content { text-align: center; display: flex; flex-direction: column; align-items: center; gap: 6px; }
.footer-content p { margin-bottom: 0; }

/* Auth pages */
.auth-section { padding: 56px 0 72px; background-color: #F4F7FA; min-height: 70vh; }
.auth-wrap { max-width: 520px; margin: 0 auto; }
.auth-heading { text-align: center; margin-bottom: 24px; }
.auth-card { padding: 28px; }
.form-group { margin-bottom: 16px; }
.auth-submit { margin-top: 8px; }
.auth-footer-text { text-align: center; margin-top: 18px; }

/* Mobile */
@media (max-width: 900px) {
    .hero-content { grid-template-columns: 1fr; gap: 32px; }
    .features-grid { grid-template-columns: repeat(2, 1fr); }
    .floating-note { position: static; margin-top: 14px; }
}
@media (max-width: 560px) {
    .navbar { min-height: 64px; }
    .nav-actions { gap: 10px; }
    .nav-login { display: none; }
    .hero-section { padding: 44px 0 56px; }
    .features-grid { grid-template-columns: 1fr; }
    .hero-actions .btn { flex: 1; }
    .auth-card { padding: 20px; }
}

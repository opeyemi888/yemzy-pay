/* =========================================================
   YEMZY PAY — MAIN STYLESHEET
   File: styles.css
   ========================================================= */

:root {
    --color-navy: #142B4A;
    --color-green: #0F9D75;
    --color-green-hover: #0C7F5F;
    --color-white: #FFFFFF;
    --color-light-grey: #F4F7FA;
    --color-charcoal: #263445;
    --color-border: #E2E8F0;
    --color-muted: #64748B;
    --color-success: #0F9D75;
    --color-warning: #F59E0B;
    --color-error: #DC2626;
    --color-info: #2563EB;
    --font-main: Arial, Helvetica, sans-serif;
    --radius-small: 6px;
    --radius-medium: 12px;
    --radius-large: 20px;
    --shadow-card: 0 8px 24px rgba(20, 43, 74, 0.08);
}

* { box-sizing: border-box; }
html { scroll-behavior: smooth; }
body {
    margin: 0;
    font-family: var(--font-main);
    color: var(--color-charcoal);
    background-color: var(--color-white);
    line-height: 1.6;
    -webkit-font-smoothing: antialiased;
}
h1, h2, h3, h4, p { margin-top: 0; }
h1, h2, h3, h4 { color: var(--color-navy); line-height: 1.2; }
p { color: var(--color-muted); }
a { color: inherit; text-decoration: none; }
button, input, select, textarea { font: inherit; }
button, a { -webkit-tap-highlight-color: transparent; }

.brand {
    display: inline-flex;
    align-items: center;
    color: var(--color-navy);
    font-size: 1.35rem;
    font-weight: 800;
    letter-spacing: -0.5px;
}
.brand span { color: var(--color-green); }
.nav-login { color: var(--color-navy); font-weight: 600; transition: color 0.2s ease; }
.nav-login:hover { color: var(--color-green); }

.btn {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    min-height: 46px;
    padding: 12px 22px;
    border: 1px solid transparent;
    border-radius: var(--radius-small);
    font-weight: 700;
    text-align: center;
    cursor: pointer;
    transition: background-color 0.2s ease, color 0.2s ease, border-color 0.2s ease, transform 0.2s ease;
}
.btn:hover { transform: translateY(-1px); }
.btn-primary { color: var(--color-white); background-color: var(--color-green); }
.btn-primary:hover { background-color: var(--color-green-hover); }
.btn-secondary { color: var(--color-navy); background-color: var(--color-white); border-color: var(--color-border); }
.btn-secondary:hover { color: var(--color-green); border-color: var(--color-green); }
.btn-light { color: var(--color-navy); background-color: var(--color-white); }
.btn-light:hover { color: var(--color-green); background-color: var(--color-light-grey); }

.eyebrow {
    display: inline-block;
    margin-bottom: 16px;
    color: var(--color-green);
    font-size: 0.82rem;
    font-weight: 800;
    letter-spacing: 1.2px;
    text-transform: uppercase;
}
.hero-text h1 {
    margin-bottom: 20px;
    color: var(--color-navy);
    font-size: clamp(2.3rem, 5vw, 3.8rem);
    font-weight: 800;
    letter-spacing: -1.8px;
}
.hero-description { max-width: 560px; margin-bottom: 26px; font-size: 1.08rem; line-height: 1.8; }
.hero-note { margin-top: 16px; font-size: 0.82rem; }

.preview-card {
    padding: 28px;
    background-color: var(--color-white);
    border: 1px solid var(--color-border);
    border-radius: var(--radius-large);
    box-shadow: var(--shadow-card);
}
.preview-heading { color: var(--color-navy); font-size: 1rem; font-weight: 700; }
.preview-label { color: var(--color-muted); font-size: 0.85rem; }
.preview-icon {
    display: inline-flex; align-items: center; justify-content: center;
    width: 42px; height: 42px; color: var(--color-green);
    background-color: #E8F7F1; border-radius: var(--radius-medium); font-size: 1.2rem;
}
.preview-amount { margin: 8px 0; color: var(--color-navy); font-size: clamp(1.7rem, 4vw, 2.3rem); font-weight: 800; letter-spacing: -1px; }
.preview-caption { color: var(--color-muted); font-size: 0.85rem; }
.preview-divider { height: 1px; margin: 22px 0; background-color: var(--color-border); }
.preview-row { color: var(--color-charcoal); font-size: 0.9rem; }
.preview-status { display: inline-block; padding: 6px 12px; color: #8A5A00; background-color: #FFF4D6; border-radius: 30px; font-size: 0.78rem; font-weight: 700; }
.floating-note { padding: 12px 16px; color: var(--color-charcoal); background-color: var(--color-white); border: 1px solid var(--color-border); border-radius: var(--radius-medium); box-shadow: var(--shadow-card); font-size: 0.85rem; }
.floating-check { color: var(--color-success); font-weight: 800; }

.section-heading h2 { margin-bottom: 12px; font-size: clamp(1.8rem, 4vw, 2.5rem); letter-spacing: -0.8px; }

.feature-card {
    padding: 26px; background-color: var(--color-white);
    border: 1px solid var(--color-border); border-radius: var(--radius-medium);
    transition: transform 0.2s ease, box-shadow 0.2s ease, border-color 0.2s ease;
}
.feature-card:hover { transform: translateY(-4px); border-color: #B8DCCE; box-shadow: var(--shadow-card); }
.feature-icon {
    display: inline-flex; align-items: center; justify-content: center;
    width: 48px; height: 48px; margin-bottom: 18px; color: var(--color-green);
    background-color: #E8F7F1; border-radius: var(--radius-medium); font-size: 1.3rem;
}
.feature-card h3 { margin-bottom: 10px; font-size: 1.08rem; }
.feature-card p { margin-bottom: 0; font-size: 0.92rem; }

.cta-section { color: var(--color-white); background-color: var(--color-navy); }
.cta-content h2 { color: var(--color-white); font-size: clamp(1.8rem, 4vw, 2.5rem); }
.cta-content p { color: #D5DFEA; }

.site-footer { background-color: var(--color-light-grey); border-top: 1px solid var(--color-border); }
.footer-brand { color: var(--color-navy); font-weight: 800; }
.copyright { color: var(--color-muted); font-size: 0.85rem; }

input, select, textarea {
    width: 100%; min-height: 46px; padding: 11px 13px;
    color: var(--color-charcoal); background-color: var(--color-white);
    border: 1px solid var(--color-border); border-radius: var(--radius-small);
    outline: none; transition: border-color 0.2s ease, box-shadow 0.2s ease;
}
input:focus, select:focus, textarea:focus { border-color: var(--color-green); box-shadow: 0 0 0 3px rgba(15, 157, 117, 0.12); }
input::placeholder, textarea::placeholder { color: #94A3B8; }
label { display: block; margin-bottom: 7px; color: var(--color-charcoal); font-size: 0.9rem; font-weight: 600; }
input[type="checkbox"] { width: auto; min-height: auto; padding: 0; accent-color: var(--color-green); cursor: pointer; }

.auth-heading h1 { margin-bottom: 12px; font-size: clamp(1.9rem, 4vw, 2.5rem); letter-spacing: -0.8px; }
.auth-heading p { font-size: 0.96rem; }
.auth-card { background-color: var(--color-white); border: 1px solid var(--color-border); border-radius: var(--radius-large); box-shadow: var(--shadow-card); }
.form-group label { margin-bottom: 8px; }
.form-hint { display: block; margin-top: 7px; color: var(--color-muted); font-size: 0.8rem; }
.form-terms label { margin-bottom: 0; color: var(--color-muted); font-size: 0.85rem; font-weight: 400; cursor: pointer; }
.auth-submit { width: 100%; }
.auth-footer-text { color: var(--color-muted); font-size: 0.9rem; }
.auth-footer-text a { color: var(--color-green); font-weight: 700; }
.auth-footer-text a:hover { color: var(--color-green-hover); }

:focus-visible { outline: 3px solid rgba(15, 157, 117, 0.45); outline-offset: 3px; }
@media (prefers-reduced-motion: reduce) {
    html { scroll-behavior: auto; }
    *, *::before, *::after { transition-duration: 0.01ms !important; animation-duration: 0.01ms !important; animation-iteration-count: 1 !important; }
}

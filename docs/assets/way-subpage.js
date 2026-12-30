/* ==========================================================================
   WayIsland Subpage Shared Script (privacy.html, terms.html, 404.html)
   Bilingual toggle + gliding language underline + damped .prose-sheet sheen.
   ========================================================================== */

(function () {
  const LANG_KEY = 'wayisland-lang';
  const langSegs = Array.from(document.querySelectorAll('[data-set-lang]'));
  const langSwitch = document.querySelector('.lang-switch');
  const reduced = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  function readSavedLang() {
    try {
      const saved = window.localStorage.getItem(LANG_KEY);
      if (saved === 'zh' || saved === 'en') return saved;
    } catch (_) {}
    return (navigator.language || '').toLowerCase().startsWith('zh') ? 'zh' : 'en';
  }

  let lang = readSavedLang();
  let thumb = null;
  let ready = false;

  if (langSwitch && langSegs.length) {
    thumb = document.createElement('span');
    thumb.className = 'lang-thumb';
    thumb.setAttribute('aria-hidden', 'true');
    langSwitch.classList.add('has-glide');
    langSwitch.insertBefore(thumb, langSwitch.firstChild);
  }

  function moveThumb(instant) {
    if (!thumb || !langSwitch) return;
    const active = langSwitch.querySelector('[data-set-lang].active');
    if (!active || !active.offsetWidth) {
      thumb.style.opacity = '0';
      return;
    }
    const snap = instant || !ready;
    if (snap) thumb.classList.add('is-instant');
    thumb.style.width = `${active.offsetWidth}px`;
    thumb.style.transform = `translate3d(${active.offsetLeft}px, 0, 0)`;
    thumb.style.opacity = '1';
    if (snap) {
      void thumb.offsetWidth;
      thumb.classList.remove('is-instant');
      ready = true;
    }
  }

  function applyLang(instant) {
    document.documentElement.lang = lang === 'zh' ? 'zh-Hans' : 'en';
    const titleAttr = lang === 'zh' ? 'data-title-zh' : 'data-title-en';
    const nextTitle = document.body.getAttribute(titleAttr);
    if (nextTitle) document.title = nextTitle;
    langSegs.forEach((btn) => {
      const active = btn.getAttribute('data-set-lang') === lang;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-pressed', active ? 'true' : 'false');
    });
    document.querySelectorAll('[data-en]').forEach((el) => {
      el.textContent = el.getAttribute(lang === 'en' ? 'data-en' : 'data-zh');
    });
    moveThumb(instant);
  }

  langSegs.forEach((btn) => {
    btn.addEventListener('click', () => {
      const next = btn.getAttribute('data-set-lang');
      if (next === lang) return;
      lang = next;
      try { window.localStorage.setItem(LANG_KEY, lang); } catch (_) {}
      applyLang(false);
    });
  });

  window.addEventListener('resize', () => moveThumb(true));

  if (!reduced) {
    document.querySelectorAll('.prose-sheet').forEach((card) => {
      let cx = 24;
      let cy = 12;
      let cop = 0.42;
      let tx = 24;
      let ty = 12;
      let top = 0.42;
      let raf = 0;
      let last = 0;

      const step = (now) => {
        const dt = Math.min(0.05, Math.max(0.001, (now - last) / 1000));
        last = now;
        const k = 1 - Math.exp(-dt * 7.2);
        cx += (tx - cx) * k;
        cy += (ty - cy) * k;
        cop += (top - cop) * k;
        card.style.setProperty('--gx', `${cx.toFixed(2)}%`);
        card.style.setProperty('--gy', `${cy.toFixed(2)}%`);
        card.style.setProperty('--sheen-op', cop.toFixed(3));
        if (Math.abs(tx - cx) < 0.08 && Math.abs(ty - cy) < 0.08 && Math.abs(top - cop) < 0.005) {
          cx = tx;
          cy = ty;
          cop = top;
          card.style.setProperty('--gx', `${cx.toFixed(2)}%`);
          card.style.setProperty('--gy', `${cy.toFixed(2)}%`);
          card.style.setProperty('--sheen-op', cop.toFixed(3));
          raf = 0;
          return;
        }
        raf = window.requestAnimationFrame(step);
      };

      const kick = () => {
        if (!raf) {
          last = performance.now();
          raf = window.requestAnimationFrame(step);
        }
      };

      card.addEventListener('pointermove', (ev) => {
        const r = card.getBoundingClientRect();
        if (!r.width || !r.height) return;
        tx = ((ev.clientX - r.left) / r.width) * 100;
        ty = ((ev.clientY - r.top) / r.height) * 100;
        top = 1;
        kick();
      });
      card.addEventListener('pointerleave', () => {
        tx = 24;
        ty = 12;
        top = 0.42;
        kick();
      });
    });
  }

  applyLang(true);
  window.requestAnimationFrame(() => moveThumb(true));
})();

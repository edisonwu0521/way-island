/* WayIsland — bilingual switch (incl. SVG labels) + brew copy + FIG_01 floor state toggle. */
(function () {
  "use strict";

  var LANG_KEY = "wayisland-lang";
  var root = document.documentElement;

  function detectLang() {
    try {
      var saved = localStorage.getItem(LANG_KEY);
      if (saved === "zh" || saved === "en") return saved;
    } catch (_) {}
    return (navigator.language || "").toLowerCase().indexOf("zh") === 0 ? "zh" : "en";
  }

  var lang = detectLang();

  function pick(el, base) {
    return el.getAttribute(base + "-" + lang);
  }

  function applyLang() {
    root.lang = lang === "zh" ? "zh-Hans" : "en";

    document.querySelectorAll("[data-set-lang]").forEach(function (btn) {
      var on = btn.getAttribute("data-set-lang") === lang;
      btn.classList.toggle("active", on);
      btn.setAttribute("aria-pressed", on ? "true" : "false");
    });

    // Swaps both HTML and inline SVG <text> nodes using data-en / data-zh
    document.querySelectorAll("[data-en]").forEach(function (el) {
      if (el.getAttribute("data-copied") === "true") {
        var copiedText = pick(el, "data-copied");
        if (copiedText !== null) el.textContent = copiedText;
        return;
      }
      var t = pick(el, "data");
      if (t !== null) el.textContent = t;
    });

    document.querySelectorAll("[data-aria-label-en]").forEach(function (el) {
      var lbl = pick(el, "data-aria-label");
      if (lbl !== null) el.setAttribute("aria-label", lbl);
    });

    document.querySelectorAll("[data-src-en]").forEach(function (img) {
      var src = pick(img, "data-src");
      if (src && img.getAttribute("src") !== src) img.setAttribute("src", src);
    });

    var title = document.body && pick(document.body, "data-title");
    if (title) document.title = title;
  }

  document.querySelectorAll("[data-set-lang]").forEach(function (btn) {
    btn.addEventListener("click", function () {
      var next = btn.getAttribute("data-set-lang");
      if (next === lang) return;
      lang = next;
      try { localStorage.setItem(LANG_KEY, lang); } catch (_) {}
      applyLang();
    });
  });

  // FIG_01 interactive floor state toggle (live / alert / sleep)
  var hqShowcase = document.getElementById("hqShowcase") || document.getElementById("floorSvg");
  var floorBtns = document.querySelectorAll("[data-floor-btn]");
  floorBtns.forEach(function (btn) {
    btn.addEventListener("click", function () {
      var state = btn.getAttribute("data-floor-btn");
      if (hqShowcase) hqShowcase.setAttribute("data-floor-state", state);
      floorBtns.forEach(function (b) {
        var active = b === btn;
        b.classList.toggle("is-active", active);
        b.setAttribute("aria-pressed", active ? "true" : "false");
      });
    });
  });

  // brew command copy with fallback
  function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      return navigator.clipboard.writeText(text);
    }
    return new Promise(function (resolve, reject) {
      var ta = document.createElement("textarea");
      ta.value = text;
      ta.setAttribute("readonly", "");
      ta.style.position = "fixed";
      ta.style.top = "-1000px";
      document.body.appendChild(ta);
      ta.select();
      try { document.execCommand("copy") ? resolve() : reject(); }
      catch (e) { reject(e); }
      finally { document.body.removeChild(ta); }
    });
  }

  document.querySelectorAll("[data-copy]").forEach(function (btn) {
    var hint = btn.querySelector(".brew-hint");
    var timer = null;
    btn.addEventListener("click", function () {
      copyText(btn.getAttribute("data-copy")).then(function () {
        btn.setAttribute("data-copied", "true");
        if (hint) {
          hint.setAttribute("data-copied", "true");
          hint.textContent = hint.getAttribute("data-copied-" + lang) || "Copied";
        }
        clearTimeout(timer);
        timer = setTimeout(function () {
          btn.removeAttribute("data-copied");
          if (hint) {
            hint.removeAttribute("data-copied");
            hint.textContent = hint.getAttribute("data-" + lang);
          }
        }, 1800);
      }).catch(function () {
        var code = btn.querySelector("code");
        if (code && window.getSelection) {
          var range = document.createRange();
          range.selectNodeContents(code);
          var sel = window.getSelection();
          sel.removeAllRanges();
          sel.addRange(range);
        }
      });
    });
  });

  // Progressive scroll reveal (elements stay visible without JS)
  var revealEls = document.querySelectorAll(".reveal");
  if (revealEls.length) {
    if ("IntersectionObserver" in window) {
      root.classList.add("reveal-ready");
      var io = new IntersectionObserver(function (entries) {
        entries.forEach(function (entry) {
          if (entry.isIntersecting) {
            entry.target.classList.add("is-visible");
            io.unobserve(entry.target);
          }
        });
      }, { threshold: 0.08, rootMargin: "0px 0px -24px 0px" });
      revealEls.forEach(function (el) {
        var rect = el.getBoundingClientRect();
        if (rect.top < window.innerHeight * 0.96) {
          el.classList.add("is-visible");
        } else {
          io.observe(el);
        }
      });
    } else {
      revealEls.forEach(function (el) { el.classList.add("is-visible"); });
    }
  }

  applyLang();
})();

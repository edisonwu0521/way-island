/* ==========================================================================
   Agent Island — Real macOS App Stage Controller
   Drives the authentic demo-en.mp4 / demo-zh.mp4 hero recording,
   syncs language & Pure Quota collapse state, and overlays lightweight
   click-to-approve Red-Light feedback over the ml-pipeline room.
   ========================================================================== */
(function () {
  "use strict";

  const video = document.getElementById("heroAppVideo");
  const source = document.getElementById("heroAppSource");
  const hotspot = document.getElementById("simMlHotspot");
  const approveBtn = document.getElementById("simApproveBtn");
  const pauseBtn = document.getElementById("simPauseBtn");
  const toast = document.getElementById("heroApproveToast");
  const planeSvg = document.getElementById("heroPlaneSvg");

  if (!video || !source) return;

  const REDUCED_MOTION = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  let lang = (document.documentElement.getAttribute("data-lang") || document.documentElement.lang || "en").startsWith("zh") ? "zh" : "en";
  let officeOpen = true;
  let manuallyPaused = REDUCED_MOTION;
  let approvalState = "waiting"; // "waiting" | "approved"
  let toastTimer = null;

  function syncMediaSource(targetLang) {
    const nextPoster = `./assets/preview-overview-${targetLang}.png`;
    const nextSrc = `./assets/demo-${targetLang}.mp4`;
    if (video.getAttribute("poster") !== nextPoster) {
      video.setAttribute("poster", nextPoster);
    }
    if (source.getAttribute("src") !== nextSrc) {
      source.setAttribute("src", nextSrc);
      video.load();
    }
    if (officeOpen && !manuallyPaused) {
      const p = video.play();
      if (p && typeof p.catch === "function") p.catch(() => {});
    } else {
      video.pause();
    }
  }

  function syncButtons() {
    if (approveBtn) {
      const enText = approvalState === "waiting" ? "Approve Red-Light" : "Trigger Red-Light";
      const zhText = approvalState === "waiting" ? "拍板放行" : "模拟红灯拍板";
      approveBtn.setAttribute("data-en", enText);
      approveBtn.setAttribute("data-zh", zhText);
      approveBtn.textContent = lang === "zh" ? zhText : enText;
      approveBtn.classList.toggle("is-urgent", approvalState === "waiting");
    }
    if (pauseBtn) {
      const enText = manuallyPaused ? "Resume" : "Pause";
      const zhText = manuallyPaused ? "继续" : "暂停";
      pauseBtn.setAttribute("data-en", enText);
      pauseBtn.setAttribute("data-zh", zhText);
      pauseBtn.textContent = lang === "zh" ? zhText : enText;
    }
    if (hotspot) {
      hotspot.setAttribute(
        "aria-label",
        lang === "zh"
          ? (approvalState === "waiting" ? "点击放行 ml-pipeline 红灯拍板" : "重新触发 ml-pipeline 红灯拍板")
          : (approvalState === "waiting" ? "Approve ml-pipeline Red-Light alert" : "Re-trigger ml-pipeline Red-Light alert")
      );
      hotspot.title = lang === "zh"
        ? (approvalState === "waiting" ? "点一下拍板放行 ml-pipeline" : "点一下模拟红灯拍板")
        : (approvalState === "waiting" ? "Click to approve ml-pipeline" : "Click to trigger Red-Light alert");
    }
  }

  function showToast(text) {
    if (!toast) return;
    if (toastTimer) window.clearTimeout(toastTimer);
    toast.textContent = text;
    toast.classList.add("is-visible");
    toastTimer = window.setTimeout(() => {
      toast.classList.remove("is-visible");
    }, 2600);
  }

  function launchPlane() {
    if (!planeSvg || REDUCED_MOTION) return;
    planeSvg.classList.remove("is-flying");
    void planeSvg.getBoundingClientRect();
    planeSvg.classList.add("is-flying");
  }

  function toggleApproval() {
    if (approvalState === "waiting") {
      approvalState = "approved";
      showToast(lang === "zh" ? "✓ 已放行 · batch=64 运行中" : "✓ Approved · batch=64 running");
    } else {
      approvalState = "waiting";
      launchPlane();
      showToast(lang === "zh" ? "红灯拍板提醒已飞向刘海" : "Red-Light alert sent to notch");
    }
    syncButtons();
  }

  if (approveBtn) approveBtn.addEventListener("click", toggleApproval);
  if (hotspot) hotspot.addEventListener("click", toggleApproval);

  if (pauseBtn) {
    pauseBtn.addEventListener("click", () => {
      manuallyPaused = !manuallyPaused;
      if (manuallyPaused) {
        video.pause();
      } else if (officeOpen) {
        const p = video.play();
        if (p && typeof p.catch === "function") p.catch(() => {});
      }
      syncButtons();
    });
  }

  window.AgentIslandSim = {
    setLang(next) {
      lang = next === "zh" ? "zh" : "en";
      syncMediaSource(lang);
      syncButtons();
    },
    setOfficeOpen(open) {
      officeOpen = open;
      if (!open) {
        video.pause();
      } else if (!manuallyPaused) {
        const p = video.play();
        if (p && typeof p.catch === "function") p.catch(() => {});
      }
    }
  };

  syncMediaSource(lang);
  syncButtons();
})();

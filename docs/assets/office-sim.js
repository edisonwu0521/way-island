/* ==========================================================================
   Agent Island — Interactive Playable Mini Pixel Office Simulator
   Pure zero-dependency Retina Canvas · 4 rooms + corridor · 5 tools
   Red-Light Approval Theater + click-to-approve + coffee break + sleep room
   Respects prefers-reduced-motion & syncs cleanly with EN / 中文 toggle
   ========================================================================== */
(function () {
  "use strict";

  const canvas = document.getElementById("officeSimCanvas");
  if (!canvas) return;
  const ctx = canvas.getContext("2d");
  if (!ctx) return;

  const LOGICAL_W = 960;
  const LOGICAL_H = 440;
  const REDUCED_MOTION = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  let lang = document.documentElement.lang.startsWith("zh") ? "zh" : "en";
  let officeOpen = true;
  let paused = REDUCED_MOTION;
  let rafId = null;
  let lastTs = 0;
  let elapsed = 0;

  // Theater state for Room 2 (ml-pipeline / Claude Code)
  let approvalState = "waiting"; // "waiting" | "approved"
  let waitingStartedAt = Date.now() - 12000;
  let approvedAt = 0;
  let planeProgress = 0; // 0..1 when flying
  let planeActive = false;
  let planeCooldown = 2.0;

  // Interactive bubble selected by user click
  let selectedBubble = null; // { roomIdx, textEn, textZh, until }

  // Secretary walking patrol
  const secretary = {
    x: 520,
    y: 256,
    targetX: 430,
    bob: 0
  };

  // Room geometry (4 rooms + corridor in crisp 2x2 architectural layout)
  const rooms = [
    {
      id: "web-platform",
      name: "web-platform",
      x: 20, y: 18, w: 446, h: 196,
      floor: "#171C26",
      accent: "#38BDF8",
      statusEn: "2 tools · 1 room",
      statusZh: "双工具同屋协作",
      lit: true,
      msgEn: "AGY & Codex auto-merged into web-platform.",
      msgZh: "AGY 与 Codex 自动并入同一仓库房间。"
    },
    {
      id: "ml-pipeline",
      name: "ml-pipeline",
      x: 494, y: 18, w: 446, h: 196,
      floor: "#1C1A22",
      accent: "#F59E57",
      statusEn: "Waiting for you",
      statusZh: "等待你拍板",
      lit: true,
      msgEn: "Click to approve batch size 64.",
      msgZh: "点一下放行 batch size = 64。"
    },
    {
      id: "mobile-sdk",
      name: "mobile-sdk",
      x: 20, y: 274, w: 446, h: 148,
      floor: "#161E24",
      accent: "#22D3EE",
      statusEn: "CUR + AGY + WB",
      statusZh: "Cursor 与 AGY 运行中",
      lit: true,
      msgEn: "Cursor Composer & AGY shipping dark icons.",
      msgZh: "Cursor 与 AGY 并行补齐暗色图标。"
    },
    {
      id: "docs-archive",
      name: "docs-archive",
      x: 494, y: 274, w: 446, h: 148,
      floor: "#0F1218",
      accent: "#64748B",
      statusEn: "Idle · lights off",
      statusZh: "空闲 · 自动熄灯",
      lit: false,
      msgEn: "All idle — room dims out automatically.",
      msgZh: "全员闲置，自动关灯趴桌休息。"
    }
  ];

  // Resize backing store cleanly for Retina displays
  function resizeCanvas() {
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = Math.round(LOGICAL_W * dpr);
    canvas.height = Math.round(LOGICAL_H * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.imageSmoothingEnabled = false;
  }
  resizeCanvas();
  window.addEventListener("resize", () => {
    resizeCanvas();
    draw();
  });

  function t(en, zh) {
    return lang === "zh" ? zh : en;
  }

  function roundedRect(x, y, w, h, r) {
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.lineTo(x + w - r, y);
    ctx.quadraticCurveTo(x + w, y, x + w, y + r);
    ctx.lineTo(x + w, y + h - r);
    ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
    ctx.lineTo(x + r, y + h);
    ctx.quadraticCurveTo(x, y + h, x, y + h - r);
    ctx.lineTo(x, y + r);
    ctx.quadraticCurveTo(x, y, x + r, y);
    ctx.closePath();
  }

  function drawFloorTiles(x, y, w, h, color, lit) {
    ctx.fillStyle = color;
    ctx.fillRect(x, y, w, h);
    ctx.strokeStyle = lit ? "rgba(255,255,255,0.035)" : "rgba(255,255,255,0.015)";
    ctx.lineWidth = 1;
    for (let tx = x; tx < x + w; tx += 32) {
      ctx.beginPath();
      ctx.moveTo(tx, y);
      ctx.lineTo(tx, y + h);
      ctx.stroke();
    }
    for (let ty = y; ty < y + h; ty += 32) {
      ctx.beginPath();
      ctx.moveTo(x, ty);
      ctx.lineTo(x + w, ty);
      ctx.stroke();
    }
  }

  function drawDesk(x, y, w, h, screenColor, active, isRed) {
    // Desk shadow
    ctx.fillStyle = "rgba(0,0,0,0.35)";
    ctx.fillRect(x + 3, y + h - 2, w, 6);
    // Wooden desk top
    ctx.fillStyle = "#5C4434";
    ctx.fillRect(x, y, w, h);
    ctx.fillStyle = "#765742";
    ctx.fillRect(x + 2, y + 2, w - 4, 8);
    // Desk legs
    ctx.fillStyle = "#35261D";
    ctx.fillRect(x + 4, y + h, 5, 8);
    ctx.fillRect(x + w - 9, y + h, 5, 8);

    // Monitor
    const mx = x + w / 2 - 16;
    const my = y - 16;
    ctx.fillStyle = "#0F131A";
    ctx.fillRect(mx - 2, my - 2, 36, 22);
    ctx.fillStyle = active ? (isRed ? "#3B1215" : "#112232") : "#161B24";
    ctx.fillRect(mx, my, 32, 18);

    if (active) {
      const pulse = 0.65 + 0.35 * Math.sin(elapsed * 4.5 + x * 0.05);
      ctx.fillStyle = isRed ? `rgba(255,95,86,${pulse})` : screenColor;
      ctx.fillRect(mx + 3, my + 4, 18, 2);
      ctx.fillRect(mx + 3, my + 9, 24 - (Math.floor(elapsed * 2) % 6), 2);
      ctx.fillRect(mx + 3, my + 13, 12, 2);
    }

    // Desk lamp
    const lx = x + w - 12;
    const ly = y + 3;
    ctx.fillStyle = "#2A2F3A";
    ctx.fillRect(lx, ly + 4, 6, 4);
    if (isRed) {
      const glow = 0.25 + 0.20 * Math.sin(elapsed * 5.2);
      const grad = ctx.createRadialGradient(lx + 3, ly, 2, lx + 3, ly, 58);
      grad.addColorStop(0, `rgba(255,75,70,${glow + 0.25})`);
      grad.addColorStop(1, "rgba(255,75,70,0)");
      ctx.fillStyle = grad;
      ctx.beginPath();
      ctx.arc(lx + 3, ly, 58, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = "#FF4F4A";
      ctx.fillRect(lx, ly, 6, 4);
    } else if (active) {
      ctx.fillStyle = "#FFD166";
      ctx.fillRect(lx, ly, 6, 4);
    } else {
      ctx.fillStyle = "#3E4552";
      ctx.fillRect(lx, ly, 6, 4);
    }
  }

  function drawWorker(x, y, bodyColor, hairColor, badge, options) {
    const opts = options || {};
    const bob = opts.sleeping ? 0 : (opts.walking ? Math.abs(Math.sin(elapsed * 9)) * -3 : Math.sin(elapsed * 5 + x * 0.1) * 1.3);
    const wy = y + bob;

    // Ground shadow
    ctx.fillStyle = "rgba(0,0,0,0.3)";
    ctx.beginPath();
    ctx.ellipse(x, y + 20, 11, 4, 0, 0, Math.PI * 2);
    ctx.fill();

    // Body
    ctx.fillStyle = bodyColor;
    ctx.fillRect(x - 7, wy + 2, 14, 15);
    // Collar highlight
    ctx.fillStyle = "rgba(255,255,255,0.22)";
    ctx.fillRect(x - 5, wy + 2, 10, 3);

    // Head
    ctx.fillStyle = "#F2C9A0";
    ctx.fillRect(x - 7, wy - 12, 14, 14);
    // Hair
    ctx.fillStyle = hairColor;
    ctx.fillRect(x - 8, wy - 15, 16, 6);
    ctx.fillRect(x - 8, wy - 11, 3, 5);
    ctx.fillRect(x + 5, wy - 11, 3, 5);

    // Eyes
    if (opts.sleeping) {
      ctx.fillStyle = "#2E2520";
      ctx.fillRect(x - 4, wy - 5, 3, 1);
      ctx.fillRect(x + 1, wy - 5, 3, 1);
    } else {
      ctx.fillStyle = "#181C24";
      ctx.fillRect(x - 4, wy - 6, 2, 3);
      ctx.fillRect(x + 2, wy - 6, 2, 3);
    }

    // Raised hand (alert or waving)
    if (opts.raisedHand) {
      ctx.fillStyle = "#F2C9A0";
      ctx.fillRect(x + 8, wy - 8, 4, 10);
    }

    // Red folder for secretary
    if (opts.holdingRedFolder) {
      ctx.fillStyle = "#EF4444";
      ctx.fillRect(x - 13, wy + 1, 9, 11);
      ctx.fillStyle = "#FCA5A5";
      ctx.fillRect(x - 11, wy + 3, 5, 2);
    }

    // Crisp tool badge pill below feet
    if (badge) {
      const bw = Math.max(28, badge.length * 6.5 + 10);
      roundedRect(x - bw / 2, y + 22, bw, 14, 4);
      ctx.fillStyle = "rgba(10,12,18,0.88)";
      ctx.fill();
      ctx.strokeStyle = bodyColor;
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.fillStyle = "#F4F5F6";
      ctx.font = "bold 9px SFMono-Regular, ui-monospace, Menlo, monospace";
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillText(badge, x, y + 29.5);
    }
  }

  function drawSpeechBubble(x, y, text, color, bg) {
    ctx.font = "600 11px -apple-system, BlinkMacSystemFont, PingFang SC, sans-serif";
    const tw = ctx.measureText(text).width;
    const bw = Math.max(46, tw + 18);
    const bh = 24;
    const bx = Math.max(12, Math.min(LOGICAL_W - bw - 12, x - bw / 2));
    const by = Math.max(10, y - bh);

    roundedRect(bx, by, bw, bh, 7);
    ctx.fillStyle = bg || "rgba(12,15,22,0.94)";
    ctx.fill();
    ctx.strokeStyle = color || "rgba(255,255,255,0.28)";
    ctx.lineWidth = 1.2;
    ctx.stroke();

    ctx.fillStyle = "#F8FAFC";
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText(text, bx + bw / 2, by + bh / 2 + 0.5);
  }

  function drawEspressoBar(x, y) {
    // Counter
    ctx.fillStyle = "#3E2F26";
    ctx.fillRect(x, y, 88, 22);
    ctx.fillStyle = "#6B4F3E";
    ctx.fillRect(x, y, 88, 5);
    // Machine
    ctx.fillStyle = "#94A3B8";
    ctx.fillRect(x + 14, y - 18, 26, 18);
    ctx.fillStyle = "#334155";
    ctx.fillRect(x + 18, y - 14, 18, 10);
    // Rising steam
    const sy = (elapsed * 14) % 14;
    ctx.fillStyle = `rgba(255,255,255,${Math.max(0, 0.55 - sy / 20)})`;
    ctx.fillRect(x + 22, y - 22 - sy, 2, 4);
    ctx.fillRect(x + 29, y - 24 - ((sy + 6) % 14), 2, 4);
    // Label
    ctx.fillStyle = "rgba(255,255,255,0.45)";
    ctx.font = "600 9px SFMono-Regular, Menlo, monospace";
    ctx.textAlign = "left";
    ctx.fillText("LOUNGE", x + 46, y - 6);
  }

  function drawPaperPlane() {
    if (!planeActive) return;
    const p0 = { x: 716, y: 112 };
    const cp = { x: 640, y: -12 };
    const p1 = { x: LOGICAL_W / 2, y: 4 };
    const u = planeProgress;
    const inv = 1 - u;
    const px = inv * inv * p0.x + 2 * inv * u * cp.x + u * u * p1.x;
    const py = inv * inv * p0.y + 2 * inv * u * cp.y + u * u * p1.y;

    const dx = 2 * inv * (cp.x - p0.x) + 2 * u * (p1.x - cp.x);
    const dy = 2 * inv * (cp.y - p0.y) + 2 * u * (p1.y - cp.y);
    const angle = Math.atan2(dy, dx);

    ctx.save();
    ctx.translate(px, py);
    ctx.rotate(angle);
    ctx.fillStyle = "#FF5A52";
    ctx.beginPath();
    ctx.moveTo(11, 0);
    ctx.lineTo(-9, -6);
    ctx.lineTo(-4, 0);
    ctx.lineTo(-9, 6);
    ctx.closePath();
    ctx.fill();
    ctx.strokeStyle = "rgba(255,255,255,0.9)";
    ctx.lineWidth = 1;
    ctx.stroke();
    ctx.restore();
  }

  function draw() {
    // Obsidian office floor + central corridor
    ctx.fillStyle = "#0B0D12";
    ctx.fillRect(0, 0, LOGICAL_W, LOGICAL_H);

    // Central hallway stripe
    ctx.fillStyle = "#121620";
    ctx.fillRect(20, 222, LOGICAL_W - 40, 44);
    ctx.strokeStyle = "rgba(255,255,255,0.06)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(20, 222); ctx.lineTo(LOGICAL_W - 20, 222);
    ctx.moveTo(20, 266); ctx.lineTo(LOGICAL_W - 20, 266);
    ctx.stroke();

    // Subtle room outer rooms
    rooms.forEach((r) => {
      roundedRect(r.x, r.y, r.w, r.h, 10);
      ctx.save();
      ctx.clip();
      drawFloorTiles(r.x, r.y, r.w, r.h, r.floor, r.lit);
      ctx.restore();

      // Room border
      roundedRect(r.x, r.y, r.w, r.h, 10);
      const isAlertRoom = r.id === "ml-pipeline" && approvalState === "waiting";
      ctx.strokeStyle = isAlertRoom
        ? `rgba(255,86,80,${0.55 + 0.38 * Math.sin(elapsed * 4.5)})`
        : "rgba(255,255,255,0.11)";
      ctx.lineWidth = isAlertRoom ? 2.2 : 1;
      ctx.stroke();

      // Room top sign bar (always readable, even in lights-off docs-archive!)
      roundedRect(r.x + 12, r.y + 10, r.w - 24, 24, 5);
      ctx.fillStyle = "rgba(10,13,20,0.88)";
      ctx.fill();
      ctx.fillStyle = isAlertRoom ? "#FF6159" : (r.lit ? r.accent : "#7E8899");
      ctx.beginPath();
      ctx.arc(r.x + 25, r.y + 22, 4, 0, Math.PI * 2);
      ctx.fill();

      ctx.fillStyle = r.lit ? "#F4F5F6" : "#CBD5E1";
      ctx.font = "600 12px SFMono-Regular, ui-monospace, Menlo, monospace";
      ctx.textAlign = "left";
      ctx.textBaseline = "middle";
      ctx.fillText(r.name, r.x + 36, r.y + 22.5);

      const badgeText = r.id === "ml-pipeline"
        ? (approvalState === "waiting" ? t("WAITING", "待拍板") : t("APPROVED", "已放行"))
        : t(r.statusEn, r.statusZh);
      ctx.fillStyle = isAlertRoom ? "#FCA5A5" : "rgba(244,245,246,0.58)";
      ctx.font = "500 10.5px -apple-system, BlinkMacSystemFont, PingFang SC, sans-serif";
      ctx.textAlign = "right";
      ctx.fillText(badgeText, r.x + r.w - 22, r.y + 22.5);
    });

    // Room 1: web-platform (AGY + CDX sharing one room!)
    drawDesk(122, 114, 96, 30, "#52B8FF", true, false);
    drawWorker(170, 96, "#3B82F6", "#1E293B", "AGY");
    drawDesk(268, 114, 96, 30, "#3DE699", true, false);
    drawWorker(316, 96, "#10B981", "#2C2017", "CDX");
    if (Math.sin(elapsed * 0.9) > 0.25) {
      drawSpeechBubble(243, 66, t("→ CDX review", "→ 交给 CDX"), "#3DE699");
    }

    // Room 2: ml-pipeline (Claude Code Red-Light Approval Theater!)
    const isWaiting = approvalState === "waiting";
    drawDesk(668, 114, 102, 30, "#F59E57", true, isWaiting);
    drawWorker(719, 96, "#F59E57", "#3B281E", "CC", { raisedHand: isWaiting });

    if (isWaiting) {
      const waitSec = Math.max(1, Math.floor((Date.now() - waitingStartedAt) / 1000));
      drawSpeechBubble(
        719,
        66,
        t(`Confirm batch=64 · ${waitSec}s`, `等你拍板 · 已等 ${waitSec}s`),
        "#FF5F56",
        "rgba(96,18,18,0.95)"
      );
    } else {
      const since = (Date.now() - approvedAt) / 1000;
      if (since < 2.6) {
        ctx.save();
        ctx.globalAlpha = Math.max(0, 1 - since / 2.6);
        ctx.fillStyle = "#34D399";
        ctx.font = "bold 28px -apple-system, sans-serif";
        ctx.textAlign = "center";
        ctx.fillText("✓", 719, 64 - since * 14);
        ctx.restore();
      }
      drawSpeechBubble(719, 66, t("Running · batch=64", "已放行 · 运行中"), "#34D399");
    }

    // Room 3: mobile-sdk (Cursor + AGY!)
    drawDesk(110, 344, 92, 28, "#22D3EE", true, false);
    drawWorker(156, 326, "#06B6D4", "#1F2937", "CUR");
    drawDesk(260, 344, 92, 28, "#52B8FF", true, false);
    drawWorker(306, 326, "#3B82F6", "#2A1F18", "AGY");

    // Room 4: docs-archive (Lights-off sleeping room)
    drawDesk(666, 344, 96, 28, "#475569", false, false);
    drawWorker(714, 326, "#475569", "#1E293B", "CDX", { sleeping: true });
    // Soft dim overlay below sign bar
    roundedRect(495, 310, 444, 111, 8);
    ctx.fillStyle = "rgba(4,6,10,0.44)";
    ctx.fill();
    // Floating Zzz
    const zOff = (elapsed * 12) % 18;
    ctx.fillStyle = "rgba(186,204,226,0.75)";
    ctx.font = "bold 11px SFMono-Regular, Menlo, monospace";
    ctx.textAlign = "left";
    ctx.fillText("Zzz", 734, 316 - zOff);

    // Corridor: WorkBuddy grabbing coffee + patrolling secretary
    drawEspressoBar(80, 238);
    drawWorker(192, 230, "#A855F7", "#23192D", "WB", { walking: false });

    const secTarget = isWaiting ? 635 : (470 + Math.sin(elapsed * 0.45) * 90);
    secretary.x += (secTarget - secretary.x) * 0.04;
    drawWorker(secretary.x, 228, "#E2E8F0", "#111827", t("SEC", "秘书"), {
      walking: Math.abs(secTarget - secretary.x) > 4,
      holdingRedFolder: isWaiting
    });

    // Subtle outer spotlight dim when approval is waiting
    if (isWaiting) {
      ctx.save();
      ctx.fillStyle = "rgba(5,7,12,0.22)";
      ctx.fillRect(0, 0, 490, LOGICAL_H);
      ctx.fillRect(0, 218, LOGICAL_W, LOGICAL_H - 218);
      ctx.restore();
    }

    drawPaperPlane();

    // User click feedback bubble
    if (selectedBubble && Date.now() < selectedBubble.until) {
      const r = rooms[selectedBubble.roomIdx];
      drawSpeechBubble(r.x + r.w / 2, r.y + r.h - 14, t(selectedBubble.textEn, selectedBubble.textZh), r.accent);
    }
  }

  function tick(ts) {
    if (!lastTs) lastTs = ts;
    const dt = Math.min(0.05, (ts - lastTs) / 1000);
    lastTs = ts;

    if (officeOpen && !paused) {
      elapsed += dt;
      if (approvalState === "waiting") {
        planeCooldown -= dt;
        if (planeCooldown <= 0 && !planeActive) {
          planeActive = true;
          planeProgress = 0;
          planeCooldown = 5.5;
        }
      }
      if (planeActive) {
        planeProgress += dt * 0.95;
        if (planeProgress >= 1) {
          planeActive = false;
          planeProgress = 0;
        }
      }
      draw();
    }
    rafId = requestAnimationFrame(tick);
  }

  function syncActionButtons() {
    const approveBtn = document.getElementById("simApproveBtn");
    const pauseBtn = document.getElementById("simPauseBtn");
    if (approveBtn) {
      const enText = approvalState === "waiting" ? "Approve Red-Light" : "Trigger Red-Light";
      const zhText = approvalState === "waiting" ? "拍板放行" : "模拟红灯拍板";
      approveBtn.setAttribute("data-en", enText);
      approveBtn.setAttribute("data-zh", zhText);
      approveBtn.textContent = lang === "zh" ? zhText : enText;
      approveBtn.classList.toggle("is-urgent", approvalState === "waiting");
    }
    if (pauseBtn) {
      const enText = paused ? "Resume" : "Pause";
      const zhText = paused ? "继续" : "暂停";
      pauseBtn.setAttribute("data-en", enText);
      pauseBtn.setAttribute("data-zh", zhText);
      pauseBtn.textContent = lang === "zh" ? zhText : enText;
    }
  }

  function toggleApproval() {
    if (approvalState === "waiting") {
      approvalState = "approved";
      approvedAt = Date.now();
      planeActive = false;
    } else {
      approvalState = "waiting";
      waitingStartedAt = Date.now();
      planeActive = true;
      planeProgress = 0;
      planeCooldown = 5.5;
    }
    syncActionButtons();
    draw();
  }

  canvas.addEventListener("click", (e) => {
    const rect = canvas.getBoundingClientRect();
    const x = ((e.clientX - rect.left) / rect.width) * LOGICAL_W;
    const y = ((e.clientY - rect.top) / rect.height) * LOGICAL_H;
    for (let i = 0; i < rooms.length; i++) {
      const r = rooms[i];
      if (x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h) {
        if (r.id === "ml-pipeline") {
          toggleApproval();
        } else {
          selectedBubble = { roomIdx: i, textEn: r.msgEn, textZh: r.msgZh, until: Date.now() + 2800 };
          draw();
        }
        return;
      }
    }
  });

  const approveBtn = document.getElementById("simApproveBtn");
  if (approveBtn) approveBtn.addEventListener("click", toggleApproval);

  const pauseBtn = document.getElementById("simPauseBtn");
  if (pauseBtn) {
    pauseBtn.addEventListener("click", () => {
      paused = !paused;
      syncActionButtons();
    });
  }

  window.AgentIslandSim = {
    setLang(next) {
      lang = next === "zh" ? "zh" : "en";
      syncActionButtons();
      draw();
    },
    setOfficeOpen(open) {
      officeOpen = open;
      if (open) draw();
    }
  };

  syncActionButtons();
  draw();
  if (!REDUCED_MOTION) {
    rafId = requestAnimationFrame(tick);
  }
})();

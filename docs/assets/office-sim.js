/* ==========================================================================
   Agent Island — Interactive Mini Pixel Office Simulator (Authentic App Style)
   Exact palette & pixel-art grammar from Sources/AgentIsland/PixelCanvas.swift
   Nordic birch planks · matte pastel rugs · #161520 1px ink-outlined sprites
   Slate-stone corridor w/ brass trim · 5 tools (CC, AGY, CDX, CUR, WB)
   Red-Light Approval Theater + click-to-approve + lounge + lights-off room
   ========================================================================== */
(function () {
  "use strict";

  const canvas = document.getElementById("officeSimCanvas");
  if (!canvas) return;
  const ctx = canvas.getContext("2d");
  if (!ctx) return;

  const LOGICAL_W = 960;
  const LOGICAL_H = 440;
  const PX = 2; // 1 art pixel = 2x2 logical pixels (480 x 220 art grid)
  const ART_W = LOGICAL_W / PX;
  const ART_H = LOGICAL_H / PX;
  const REDUCED_MOTION = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  // Exact PixelPalette values from PixelCanvas.swift
  const PAL = {
    ink: "#161520",
    shadow: "rgba(26,30,46,0.22)",
    // Floor planks (warm Nordic birch / ash)
    oak: ["#E2D7C7", "#D9CCB9", "#CFC1AC"],
    oakSeam: "#C0B19B",
    // Corridor slate-stone runner + champagne brass trim
    corridorMid: "#6F7A8E",
    corridorDark: "#677285",
    corridorLine: "#818DA3",
    brassTrim: "#C9B484",
    // Furniture oak / walnut
    walnutTop: "#BC946B",
    walnutHi: "#CEA87E",
    walnutFront: "#96704B",
    walnutDark: "#694C32",
    // Hardware & screens
    metalHi: "#E2E8F0",
    metalMid: "#8D99AE",
    metalDark: "#3D4759",
    screenOff: "#1B2538",
    screenBg: "#111A2B",
    codeGreen: "#4CE098",
    codeCyan: "#61D6FB",
    codeAmber: "#F7B955",
    // Skins & hairs
    skins: [
      ["#F6D2B8", "#DDA88A"],
      ["#EBB995", "#CC906B"],
      ["#FCE0CB", "#E3B799"],
      ["#D3966C", "#AE714A"]
    ],
    hairs: [
      ["#2D242C", "#1E171E"], // espresso
      ["#222733", "#161922"], // charcoal
      ["#6D4531", "#4B2D1F"], // chestnut
      ["#8D4A36", "#623123"], // auburn
      ["#263B59", "#19273C"], // midnight blue
      ["#9BA6B8", "#6E788A"]  // silver
    ],
    // Department matte pastel rugs
    sage: { fill: "#D7E4DD", weave: "#CFE0D7", border: "#93B0A1" },
    rose: { fill: "#E8DCDC", weave: "#E1D3D3", border: "#B89C9C" },
    mist: { fill: "#D6E1EE", weave: "#CDD9E7", border: "#94ABC4" },
    lounge: { fill: "#E5E1D9", weave: "#DDD8CF", border: "#B2ABA0" },
    sleep: { fill: "#4B5768", weave: "#434E5E", border: "#36404F" },
    // Outfit colors
    emerald: { top: "#1BA86E", shade: "#11734A", accent: "#D6FFEB", pants: "#1E2D29" },
    teal: { top: "#0E9AA7", shade: "#086B75", accent: "#FFE066", pants: "#1F2A3D" },
    cobalt: { top: "#2D68F5", shade: "#1D47B5", accent: "#7CF7C8", pants: "#1E273B" },
    violet: { top: "#7A44E8", shade: "#532AA8", accent: "#7CEEFF", pants: "#25213B" },
    tangerine: { top: "#EB7F23", shade: "#B05712", accent: "#FFF0C4", pants: "#2B2524" }
  };

  let lang = (document.documentElement.getAttribute("data-lang") || document.documentElement.lang || "en").startsWith("zh") ? "zh" : "en";
  let officeOpen = true;
  let paused = REDUCED_MOTION;
  let rafId = null;
  let lastTs = 0;
  let elapsed = 0;

  // Theater state for Room 0 (ml-pipeline / Claude Code)
  let approvalState = "waiting"; // "waiting" | "approved"
  let waitingStartedAt = Date.now() - 12000;
  let approvedAt = 0;
  let planeProgress = 0;
  let planeActive = false;
  let planeCooldown = 2.0;

  // Click feedback bubble
  let selectedBubble = null; // { roomIdx, textEn, textZh, until }

  // Secretary patrolling the central slate corridor
  const secretary = {
    x: 430,
    y: 238,
    dir: 0
  };

  // Rooms in logical coordinates (exact multiples of PX=2)
  const rooms = [
    {
      id: "ml-pipeline",
      name: "ml-pipeline",
      x: 16, y: 16, w: 300, h: 200,
      rug: PAL.sage,
      lit: true,
      progress: 0.78,
      progressColor: "#F59E57",
      led: "#FF4757",
      doorX: 140, doorW: 52, doorSide: "bottom",
      statusEn: "1 waiting",
      statusZh: "待拍板",
      msgEn: "Click to approve batch size = 64.",
      msgZh: "点一下放行 batch size = 64。"
    },
    {
      id: "web-platform",
      name: "web-platform",
      x: 330, y: 16, w: 300, h: 200,
      rug: PAL.rose,
      lit: true,
      progress: 0.42,
      progressColor: "#4CE098",
      led: "#38E695",
      doorX: 454, doorW: 52, doorSide: "bottom",
      statusEn: "2 tools · 1 room",
      statusZh: "1跑 1阅",
      msgEn: "AGY & Codex auto-merged into web-platform.",
      msgZh: "AGY 与 Codex 自动住进同一仓库房间。"
    },
    {
      id: "mobile-sdk",
      name: "mobile-sdk",
      x: 644, y: 16, w: 300, h: 200,
      rug: PAL.mist,
      lit: true,
      progress: 0.34,
      progressColor: "#61D6FB",
      led: "#38E695",
      doorX: 768, doorW: 52, doorSide: "bottom",
      statusEn: "2 active",
      statusZh: "2跑",
      msgEn: "Cursor & AGY shipping dark icons in parallel.",
      msgZh: "Cursor 与 AGY 并行运行中。"
    },
    {
      id: "docs-archive",
      name: "docs-archive",
      x: 16, y: 274, w: 456, h: 150,
      rug: PAL.sleep,
      lit: false,
      progress: 0.14,
      progressColor: "#4CE098",
      led: "#8B95A5",
      doorX: 218, doorW: 52, doorSide: "top",
      statusEn: "Idle · lights off",
      statusZh: "空闲 · 熄灯",
      msgEn: "All idle — room dims out automatically.",
      msgZh: "全员闲置，自动关灯趴桌休息。"
    },
    {
      id: "lounge",
      name: "Lounge",
      x: 486, y: 274, w: 458, h: 150,
      rug: PAL.lounge,
      lit: true,
      isLounge: true,
      doorX: 688, doorW: 52, doorSide: "top",
      msgEn: "Coffee lounge — WorkBuddy taking a short break.",
      msgZh: "咖啡茶水间 — WorkBuddy 过来喘口气。"
    }
  ];

  // Crisp offscreen static floor layer so every frame stays lightweight & razor-sharp
  const floorCanvas = document.createElement("canvas");
  floorCanvas.width = LOGICAL_W;
  floorCanvas.height = LOGICAL_H;
  const fctx = floorCanvas.getContext("2d");

  function pxRect(target, ax, ay, aw, ah, color) {
    target.fillStyle = color;
    target.fillRect(Math.round(ax) * PX, Math.round(ay) * PX, Math.round(aw) * PX, Math.round(ah) * PX);
  }

  function inkRect(target, ax, ay, aw, ah, fill) {
    pxRect(target, ax, ay, aw, ah, PAL.ink);
    if (aw > 2 && ah > 2) {
      pxRect(target, ax + 1, ay + 1, aw - 2, ah - 2, fill);
    }
  }

  function buildStaticFloor() {
    fctx.imageSmoothingEnabled = false;
    // 1. Staggered warm Nordic birch oak planks across full canvas
    const plankH = 6;
    const plankW = 18;
    for (let row = 0; row <= Math.ceil(ART_H / plankH); row++) {
      const y0 = row * plankH;
      const off = (row % 2) * (plankW / 2);
      for (let col = -1; col <= Math.ceil(ART_W / plankW) + 1; col++) {
        const x0 = col * plankW + off;
        const tone = PAL.oak[Math.abs(row * 7 + col * 3) % PAL.oak.length];
        pxRect(fctx, x0, y0, plankW - 1, plankH - 1, tone);
        pxRect(fctx, x0 + plankW - 1, y0, 1, plankH, PAL.oakSeam);
      }
      pxRect(fctx, 0, y0 + plankH - 1, ART_W, 1, PAL.oakSeam);
    }

    // 2. Central slate-stone corridor (ay = 112..133 => y = 224..266)
    const cy0 = 112;
    const ch = 21;
    pxRect(fctx, 0, cy0, ART_W, ch, PAL.corridorMid);
    for (let ry = cy0 + 3; ry < cy0 + ch - 2; ry += 4) {
      pxRect(fctx, 0, ry, ART_W, 1, PAL.corridorDark);
    }
    pxRect(fctx, 0, cy0, ART_W, 1, PAL.brassTrim);
    pxRect(fctx, 0, cy0 + ch - 1, ART_W, 1, PAL.brassTrim);
    pxRect(fctx, 0, cy0 + 2, ART_W, 1, PAL.corridorLine);
    pxRect(fctx, 0, cy0 + ch - 3, ART_W, 1, PAL.corridorLine);

    // 3. Matte pastel department rugs with calm dot weave & 1px border
    rooms.forEach((r) => {
      const ax = r.x / PX;
      const ay = r.y / PX;
      const aw = r.w / PX;
      const ah = r.h / PX;
      pxRect(fctx, ax, ay, aw, ah, r.rug.border);
      pxRect(fctx, ax + 1, ay + 1, aw - 2, ah - 2, r.rug.fill);
      for (let py = ay + 4; py < ay + ah - 3; py += 6) {
        for (let px = ax + 4; px < ax + aw - 3; px += 6) {
          pxRect(fctx, px, py, 1, 1, r.rug.weave);
        }
      }
    });

    // 4. Glass-and-walnut partitions along corridor + vertical dividers
    function drawPartitionH(ax, ay, aw) {
      if (aw <= 0) return;
      pxRect(fctx, ax, ay, aw, 5, "rgba(122,184,219,0.40)");
      pxRect(fctx, ax + 4, ay + 1, Math.min(8, Math.max(0, aw - 8)), 1, "rgba(216,241,255,0.65)");
      pxRect(fctx, ax, ay + 3, aw, 2, PAL.walnutFront);
      pxRect(fctx, ax, ay + 3, aw, 1, PAL.walnutHi);
      pxRect(fctx, ax, ay + 5, aw, 1, PAL.ink);
    }

    function drawPartitionV(ax, ay, ah) {
      pxRect(fctx, ax, ay, 1, ah, PAL.walnutDark);
      pxRect(fctx, ax + 1, ay, 2, ah, "rgba(122,184,219,0.34)");
      pxRect(fctx, ax + 3, ay, 1, ah, PAL.walnutDark);
      pxRect(fctx, ax, ay, 4, 2, PAL.walnutHi);
      pxRect(fctx, ax, ay + ah - 2, 4, 2, PAL.walnutFront);
    }

    rooms.forEach((r) => {
      const ax = r.x / PX;
      const aw = r.w / PX;
      const dx = r.doorX / PX;
      const dw = r.doorW / PX;
      if (r.doorSide === "bottom") {
        const ay = (r.y + r.h) / PX - 5;
        drawPartitionH(ax, ay, dx - ax);
        drawPartitionH(dx + dw, ay, ax + aw - (dx + dw));
      } else {
        const ay = r.y / PX - 1;
        drawPartitionH(ax, ay, dx - ax);
        drawPartitionH(dx + dw, ay, ax + aw - (dx + dw));
      }
    });

    // Vertical dividers between adjacent bays
    drawPartitionV(160, 8, 100);
    drawPartitionV(317, 8, 100);
    drawPartitionV(238, 137, 75);
  }
  buildStaticFloor();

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

  // Potted plant sprite matching PixelArtAtlas.buildPottedPlant
  function drawPlant(ax, ay, dim) {
    ctx.save();
    if (dim) ctx.globalAlpha = 0.58;
    // Shadow
    pxRect(ctx, ax + 2, ay + 18, 10, 3, PAL.shadow);
    // Leaves + dark ink silhouette
    pxRect(ctx, ax + 2, ay + 2, 10, 9, PAL.ink);
    pxRect(ctx, ax + 1, ay + 4, 12, 6, PAL.ink);
    pxRect(ctx, ax + 3, ay + 3, 8, 7, "#2F6E49");
    pxRect(ctx, ax + 2, ay + 5, 4, 4, "#3D8A5B");
    pxRect(ctx, ax + 8, ay + 5, 4, 4, "#4CA36B");
    pxRect(ctx, ax + 5, ay + 2, 4, 3, "#5EC27D");
    // Ceramic pot
    inkRect(ctx, ax + 3, ay + 10, 8, 3, "#DF8F66");
    inkRect(ctx, ax + 4, ay + 12, 6, 7, "#C97A54");
    pxRect(ctx, ax + 5, ay + 17, 4, 1, "#9E5A3A");
    ctx.restore();
  }

  // Chair sprites
  function drawChairSide(ax, ay, facingRight) {
    inkRect(ctx, ax + (facingRight ? 0 : 5), ay, 4, 11, PAL.metalDark);
    inkRect(ctx, ax + 1, ay + 7, 7, 4, "#475569");
  }

  // Walnut Conference Table (matches PixelArtAtlas.swarmTable + closeup-collab/alert)
  function drawConferenceTable(ax, ay, aw, ah, hubPulse) {
    // Shadow
    pxRect(ctx, ax + 2, ay + ah - 1, aw - 2, 4, PAL.shadow);
    // Legs
    inkRect(ctx, ax + 3, ay + ah - 2, 5, 6, PAL.walnutDark);
    inkRect(ctx, ax + aw - 8, ay + ah - 2, 5, 6, PAL.walnutDark);
    // Outer tabletop
    inkRect(ctx, ax, ay, aw, ah, PAL.walnutTop);
    pxRect(ctx, ax + 1, ay + 1, aw - 2, 2, PAL.walnutHi);
    pxRect(ctx, ax + 1, ay + ah - 6, aw - 2, 5, PAL.walnutFront);
    // Metallic center inlay
    const inX = ax + 7;
    const inY = ay + 4;
    const inW = aw - 14;
    const inH = ah - 12;
    pxRect(ctx, inX, inY, inW, inH, "#B4C0D2");
    pxRect(ctx, inX, inY, inW, 1, "#CFD8E6");
    // 4 seat monitors/pads around hub
    inkRect(ctx, inX + 4, inY + 2, 9, 4, "#52B8FF");
    inkRect(ctx, inX + inW - 13, inY + 2, 9, 4, "#4CE098");
    inkRect(ctx, inX + 4, inY + inH - 6, 9, 4, "#52B8FF");
    inkRect(ctx, inX + inW - 13, inY + inH - 6, 9, 4, "#4CE098");
    // Center collaboration cross hub
    const cx = Math.floor(ax + aw / 2);
    const cy = Math.floor(ay + (ah - 5) / 2);
    pxRect(ctx, cx - 4, cy - 4, 8, 8, PAL.ink);
    const hubCol = hubPulse ? "#38BDF8" : "#2563EB";
    pxRect(ctx, cx - 3, cy - 3, 6, 6, "#1E293B");
    pxRect(ctx, cx - 2, cy - 1, 4, 2, hubCol);
    pxRect(ctx, cx - 1, cy - 2, 2, 4, hubCol);
  }

  // Paper stack prop next to table
  function drawPaperStack(ax, ay, highAlert) {
    inkRect(ctx, ax, ay + 2, 8, 10, "#E2E8F0");
    inkRect(ctx, ax + 1, ay, 8, 10, "#F8FAFC");
    pxRect(ctx, ax + 2, ay + 2, 4, 2, highAlert ? "#EF4444" : "#94A3B8");
    pxRect(ctx, ax + 2, ay + 5, 5, 1, "#CBD5E1");
    pxRect(ctx, ax + 2, ay + 7, 4, 1, "#CBD5E1");
  }

  // Walnut Solo Desk with monitor (matches closeup-collab & closeup-sleep)
  function drawSoloDesk(ax, ay, active, accentColor) {
    const aw = 46;
    const ah = 18;
    // Shadow
    pxRect(ctx, ax + 1, ay + ah - 1, aw, 4, PAL.shadow);
    // Legs
    inkRect(ctx, ax + 3, ay + ah - 2, 4, 5, PAL.walnutDark);
    inkRect(ctx, ax + aw - 7, ay + ah - 2, 4, 5, PAL.walnutDark);
    // Top & front panel
    inkRect(ctx, ax, ay, aw, ah, PAL.walnutTop);
    pxRect(ctx, ax + 1, ay + 1, aw - 2, 2, PAL.walnutHi);
    pxRect(ctx, ax + 1, ay + ah - 5, aw - 2, 4, PAL.walnutFront);
    // Keyboard & mouse mat on left
    pxRect(ctx, ax + 6, ay + 7, 13, 5, "#475569");
    pxRect(ctx, ax + 7, ay + 8, 11, 1, "#CBD5E1");
    pxRect(ctx, ax + 7, ay + 10, 8, 1, "#CBD5E1");
    // Desk lamp left edge
    pxRect(ctx, ax + 3, ay + 3, 4, 4, active ? "#E2B159" : "#64748B");
    if (active) pxRect(ctx, ax + 4, ay + 4, 2, 2, "#FFE8A3");
    // Monitor on right
    const mx = ax + 25;
    const my = ay + 1;
    inkRect(ctx, mx, my, 16, 12, active ? PAL.screenBg : PAL.screenOff);
    pxRect(ctx, mx + 6, my + 12, 4, 2, PAL.metalDark);
    if (active) {
      const scan = Math.floor(elapsed * 2.5) % 4;
      pxRect(ctx, mx + 2, my + 3, 8, 1, accentColor);
      pxRect(ctx, mx + 2, my + 5, 11 - scan, 1, PAL.codeGreen);
      pxRect(ctx, mx + 2, my + 7, 7, 1, PAL.codeAmber);
      pxRect(ctx, mx + 2, my + 9, 9, 1, "#94A3B8");
    } else {
      pxRect(ctx, mx + 7, my + 5, 2, 2, "#475569");
    }
  }

  // Pixel worker sprite with exact #161520 1px outline
  function drawWorker(ax, ay, opts) {
    const o = opts || {};
    const skin = PAL.skins[o.skin || 0];
    const hair = PAL.hairs[o.hair || 0];
    const outfit = o.outfit || PAL.emerald;
    const bob = o.sleeping ? 0 : (o.walking ? (Math.floor(elapsed * 7) % 2) : Math.sin(elapsed * 4 + ax * 0.2) > 0.65 ? -1 : 0);
    const wy = ay + bob;

    // Ground shadow
    if (!o.noShadow) {
      pxRect(ctx, ax - 6, ay + 20, 12, 3, PAL.shadow);
    }

    // Active status ring underneath
    if (o.ringColor) {
      ctx.save();
      ctx.strokeStyle = o.ringColor;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.ellipse(ax * PX, (ay + 19) * PX, 16, 6, 0, 0, Math.PI * 2);
      ctx.stroke();
      ctx.restore();
    }

    if (o.sleeping) {
      // Face-down sleeping sprite (matches closeup-sleep-zh.png)
      inkRect(ctx, ax - 7, wy + 7, 14, 9, outfit.top);
      pxRect(ctx, ax - 5, wy + 12, 10, 2, outfit.shade);
      // Head resting on arms
      inkRect(ctx, ax - 6, wy + 1, 12, 10, skin[0]);
      pxRect(ctx, ax - 6, wy + 1, 12, 4, hair[0]);
      pxRect(ctx, ax - 5, wy + 2, 10, 1, hair[1]);
      // Closed eyes
      pxRect(ctx, ax - 3, wy + 7, 2, 1, PAL.ink);
      pxRect(ctx, ax + 1, wy + 7, 2, 1, PAL.ink);
    } else if (o.facing === "right") {
      // Side profile seated worker
      inkRect(ctx, ax - 5, wy + 10, 10, 11, outfit.top);
      pxRect(ctx, ax - 4, wy + 11, 4, 8, outfit.shade);
      inkRect(ctx, ax - 5, wy - 1, 10, 12, skin[0]);
      pxRect(ctx, ax - 6, wy - 2, 8, 5, hair[0]);
      pxRect(ctx, ax - 6, wy + 2, 4, 6, hair[0]);
      pxRect(ctx, ax + 2, wy + 5, 2, 2, PAL.ink); // eye
      // Arm reaching to table
      inkRect(ctx, ax + 4, wy + 12, 5, 4, outfit.top);
      pxRect(ctx, ax + 8, wy + 13, 2, 2, skin[0]);
    } else {
      // Front-facing iconic Pixel Employee (matches closeup-collab/alert)
      // Legs / pants
      if (!o.seated) {
        inkRect(ctx, ax - 5, wy + 17, 4, 5, outfit.pants);
        inkRect(ctx, ax + 1, wy + 17, 4, 5, outfit.pants);
      }
      // Torso / sweater
      inkRect(ctx, ax - 6, wy + 9, 12, 10, outfit.top);
      pxRect(ctx, ax - 5, wy + 16, 10, 2, outfit.shade);
      // Collar accent
      pxRect(ctx, ax - 2, wy + 10, 4, 2, outfit.accent);
      // Raised arm
      if (o.raisedArm) {
        inkRect(ctx, ax + 5, wy + 1, 4, 11, outfit.top);
        pxRect(ctx, ax + 6, wy, 2, 3, skin[0]);
      }
      // Red folder for secretary
      if (o.holdingFolder) {
        inkRect(ctx, ax - 10, wy + 10, 6, 8, "#EF4444");
        pxRect(ctx, ax - 8, wy + 12, 2, 2, "#FCA5A5");
      }
      // Head
      inkRect(ctx, ax - 6, wy - 2, 12, 12, skin[0]);
      pxRect(ctx, ax - 5, wy + 7, 10, 2, skin[1]);
      // Hair
      pxRect(ctx, ax - 6, wy - 3, 12, 5, hair[0]);
      pxRect(ctx, ax - 6, wy + 1, 2, 4, hair[0]);
      pxRect(ctx, ax + 4, wy + 1, 2, 4, hair[0]);
      pxRect(ctx, ax - 4, wy - 2, 4, 1, hair[1]);
      // Crisp pixel eyes
      pxRect(ctx, ax - 3, wy + 3, 2, 3, PAL.ink);
      pxRect(ctx, ax + 1, wy + 3, 2, 3, PAL.ink);
    }

    // Crisp dark pill source badge (CC / AGY / CDX / CUR / WB / 秘书)
    if (o.badge) {
      drawSourceBadge(ax * PX, (o.badgeY || ay + 24) * PX, o.badge, o.badgeColor || outfit.top);
    }
  }

  function drawSourceBadge(cx, cy, text, accent) {
    ctx.font = "bold 9px SFMono-Regular, ui-monospace, Menlo, monospace";
    const tw = ctx.measureText(text).width;
    const bw = Math.max(26, tw + 10);
    const bh = 13;
    roundedRect(cx - bw / 2, cy - bh / 2, bw, bh, 3.5);
    ctx.fillStyle = "rgba(18,24,36,0.92)";
    ctx.fill();
    ctx.strokeStyle = accent;
    ctx.lineWidth = 1;
    ctx.stroke();
    ctx.fillStyle = "#F4F5F6";
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText(text, cx, cy + 0.5);
  }

  // Pixel floating signs matching PixelArtAtlas (! red, ✓ blue/green)
  function drawPixelSign(ax, ay, fill, glyph) {
    inkRect(ctx, ax - 6, ay - 6, 12, 11, fill);
    pxRect(ctx, ax - 5, ay - 5, 10, 1, "rgba(255,255,255,0.45)");
    pxRect(ctx, ax - 1, ay + 5, 2, 2, PAL.ink); // little tail
    if (glyph === "!") {
      pxRect(ctx, ax - 1, ay - 3, 2, 4, "#FFFFFF");
      pxRect(ctx, ax - 1, ay + 2, 2, 1, "#FFFFFF");
    } else if (glyph === "check") {
      pxRect(ctx, ax - 3, ay, 1, 2, "#FFFFFF");
      pxRect(ctx, ax - 2, ay + 1, 1, 2, "#FFFFFF");
      pxRect(ctx, ax - 1, ay + 1, 1, 1, "#FFFFFF");
      pxRect(ctx, ax, ay, 1, 1, "#FFFFFF");
      pxRect(ctx, ax + 1, ay - 1, 1, 1, "#FFFFFF");
      pxRect(ctx, ax + 2, ay - 2, 1, 1, "#FFFFFF");
    }
  }

  // Coffee Lounge props matching PixelArtAtlas builders
  function drawEspressoBar(ax, ay) {
    pxRect(ctx, ax + 2, ay + 12, 44, 6, PAL.shadow);
    inkRect(ctx, ax, ay + 4, 48, 12, PAL.walnutTop);
    pxRect(ctx, ax + 1, ay + 11, 46, 4, PAL.walnutFront);
    pxRect(ctx, ax + 2, ay + 5, 44, 6, "#D7D3CA"); // marble top
    // Espresso machine
    inkRect(ctx, ax + 6, ay - 2, 14, 10, PAL.metalMid);
    pxRect(ctx, ax + 7, ay - 1, 12, 3, PAL.metalHi);
    pxRect(ctx, ax + 9, ay + 3, 8, 4, "#262B36");
    pxRect(ctx, ax + 16, ay, 2, 2, PAL.codeGreen);
    // Cups
    pxRect(ctx, ax + 24, ay + 4, 3, 4, "#F5EFE6");
    pxRect(ctx, ax + 29, ay + 4, 3, 4, "#E6A96E");
    // Pastry dome
    pxRect(ctx, ax + 35, ay + 3, 8, 4, "rgba(168,213,238,0.65)");
    pxRect(ctx, ax + 37, ay + 5, 4, 2, "#D48A4A");
    // Rising pixel steam
    const sy = Math.floor(elapsed * 4) % 4;
    pxRect(ctx, ax + 12, ay - 4 - sy, 1, 2, "rgba(255,255,255,0.85)");
    pxRect(ctx, ax + 14, ay - 6 - ((sy + 2) % 4), 1, 2, "rgba(255,255,255,0.55)");
    // Bar stools
    inkRect(ctx, ax + 11, ay + 19, 6, 4, "#8D99AE");
    inkRect(ctx, ax + 27, ay + 19, 6, 4, "#8D99AE");
  }

  function drawWaterCooler(ax, ay) {
    pxRect(ctx, ax + 1, ay + 16, 10, 3, PAL.shadow);
    inkRect(ctx, ax + 2, ay, 8, 8, "#7DD3FC");
    pxRect(ctx, ax + 3, ay + 1, 3, 4, "#E0F2FE");
    inkRect(ctx, ax + 1, ay + 7, 10, 11, "#E2E8F0");
    pxRect(ctx, ax + 3, ay + 10, 2, 2, "#EF4444");
    pxRect(ctx, ax + 7, ay + 10, 2, 2, "#3B82F6");
  }

  function drawLoungeSofa(ax, ay) {
    pxRect(ctx, ax + 1, ay + 13, 36, 4, PAL.shadow);
    inkRect(ctx, ax, ay, 36, 14, "#3B7A69");
    pxRect(ctx, ax + 1, ay + 1, 34, 4, "#2A5A4D"); // backrest
    pxRect(ctx, ax + 4, ay + 5, 13, 7, "#4D9480");
    pxRect(ctx, ax + 19, ay + 5, 13, 7, "#4D9480");
    // Tiny wood coffee table above sofa
    inkRect(ctx, ax + 9, ay - 12, 18, 8, PAL.walnutTop);
  }

  // Authentic Department Sign Bar (matches buildDepartmentSign in PixelOfficeScene+Layout.swift)
  function drawDepartmentSign(r) {
    const sx = r.x + 8;
    const sy = r.y + 6;
    const sw = r.w - 16;
    const sh = 22;

    if (r.isLounge) {
      roundedRect(sx, sy, sw, sh, 4);
      ctx.fillStyle = "rgba(41,36,31,0.92)";
      ctx.fill();
      ctx.strokeStyle = "rgba(189,158,112,0.72)";
      ctx.lineWidth = 1;
      ctx.stroke();

      ctx.fillStyle = "#F5E3C2";
      ctx.font = "600 10.5px -apple-system, BlinkMacSystemFont, PingFang SC, sans-serif";
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillText(t("☕ Coffee Lounge", "☕ 咖啡茶水间 · Lounge"), sx + sw / 2, sy + sh / 2 + 0.5);
      return;
    }

    const isWaiting = r.id === "ml-pipeline" && approvalState === "waiting";
    roundedRect(sx, sy, sw, sh, 4);
    ctx.fillStyle = "rgba(25,33,46,0.92)";
    ctx.fill();
    ctx.strokeStyle = isWaiting ? "rgba(255,95,86,0.85)" : "rgba(87,107,143,0.72)";
    ctx.lineWidth = 1;
    ctx.stroke();

    // Subtle brass architectural trim line along top
    ctx.fillStyle = "rgba(199,173,122,0.45)";
    ctx.fillRect(sx + 6, sy + 1, sw - 12, 1);

    // Status LED
    ctx.fillStyle = r.id === "ml-pipeline"
      ? (isWaiting ? "#FF4757" : "#38E695")
      : r.led;
    ctx.beginPath();
    ctx.arc(sx + 11, sy + sh / 2 - 0.5, 3.2, 0, Math.PI * 2);
    ctx.fill();

    // Room title
    ctx.fillStyle = r.lit ? "#FFFFFF" : "rgba(255,255,255,0.92)";
    ctx.font = "600 11px -apple-system, BlinkMacSystemFont, PingFang SC, sans-serif";
    ctx.textAlign = "left";
    ctx.textBaseline = "middle";
    ctx.fillText(r.name, sx + 19, sy + sh / 2 - 0.5);

    // Right compact live status counter
    const statusText = r.id === "ml-pipeline"
      ? (isWaiting ? t("1 waiting", "待拍板") : t("Running", "已放行"))
      : t(r.statusEn, r.statusZh);
    ctx.fillStyle = isWaiting ? "#FCA5A5" : (r.lit ? "#5CEEA8" : "rgba(226,232,240,0.68)");
    ctx.font = "bold 9px SFMono-Regular, ui-monospace, Menlo, monospace";
    ctx.textAlign = "right";
    ctx.fillText(statusText, sx + sw - 8, sy + sh / 2 - 0.5);

    // Inlaid bottom 2px context gauge rim
    const barW = sw - 10;
    const bx = sx + 5;
    const by = sy + sh - 3.5;
    ctx.fillStyle = "rgba(255,255,255,0.14)";
    ctx.fillRect(bx, by, barW, 2);
    ctx.fillStyle = r.id === "ml-pipeline" && !isWaiting ? "#38E695" : r.progressColor;
    ctx.fillRect(bx, by, Math.max(4, barW * r.progress), 2);
  }

  function drawTooltipPill(cx, cy, text, stroke, bg) {
    ctx.font = "600 10.5px -apple-system, BlinkMacSystemFont, PingFang SC, sans-serif";
    const tw = ctx.measureText(text).width;
    const bw = Math.max(54, tw + 16);
    const bh = 21;
    const bx = Math.max(10, Math.min(LOGICAL_W - bw - 10, cx - bw / 2));
    const by = Math.max(8, cy - bh / 2);
    roundedRect(bx, by, bw, bh, 6);
    ctx.fillStyle = bg || "rgba(18,24,36,0.95)";
    ctx.fill();
    ctx.strokeStyle = stroke || "rgba(255,255,255,0.28)";
    ctx.lineWidth = 1.2;
    ctx.stroke();
    ctx.fillStyle = "#F8FAFC";
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText(text, bx + bw / 2, by + bh / 2 + 0.5);
  }

  function drawPaperPlane() {
    if (!planeActive) return;
    const p0 = { x: 176, y: 108 };
    const cp = { x: 300, y: -14 };
    const p1 = { x: LOGICAL_W / 2, y: 2 };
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
    ctx.fillStyle = "#FF4757";
    ctx.beginPath();
    ctx.moveTo(11, 0);
    ctx.lineTo(-9, -6);
    ctx.lineTo(-4, 0);
    ctx.lineTo(-9, 6);
    ctx.closePath();
    ctx.fill();
    ctx.strokeStyle = PAL.ink;
    ctx.lineWidth = 1.4;
    ctx.stroke();
    ctx.restore();
  }

  function draw() {
    ctx.imageSmoothingEnabled = false;
    // Blit crisp cached Nordic birch floor + slate corridor + matte pastel rugs + glass partitions
    ctx.drawImage(floorCanvas, 0, 0);

    const isWaiting = approvalState === "waiting";

    // Draw room sign bars first (below animated props/badges)
    rooms.forEach(drawDepartmentSign);

    // ------------------------------------------------------------------
    // ROOM 0: ml-pipeline (Claude Code · Red-Light Approval Theater)
    // ------------------------------------------------------------------
    drawPlant(15, 22, false);
    drawWorker(83, 56, { skin: 1, hair: 0, outfit: PAL.emerald, raisedArm: isWaiting, seated: true, badge: "CC", badgeColor: "#F59E57", badgeY: 82 });
    drawChairSide(46, 67, true);
    drawWorker(54, 60, { skin: 3, hair: 1, outfit: PAL.emerald, facing: "right", seated: true, ringColor: isWaiting ? "#FF4757" : "#22D3EE", badge: "CC", badgeColor: "#F59E57", badgeY: 86 });
    drawConferenceTable(63, 68, 42, 22, !isWaiting);
    drawPaperStack(103, 68, isWaiting);

    if (isWaiting) {
      // Red pulsing room halo matching real app preview-overview-zh.png
      const pulse = 0.55 + 0.40 * Math.sin(elapsed * 4.8);
      ctx.save();
      ctx.strokeStyle = `rgba(255,71,87,${pulse})`;
      ctx.lineWidth = 3;
      roundedRect(17.5, 17.5, 297, 197, 2);
      ctx.stroke();
      ctx.restore();

      // Pixel red ! badge floating above raised hand
      const bob = Math.sin(elapsed * 6) > 0 ? 0 : -1;
      drawPixelSign(92, 46 + bob, "#FF4757", "!");

      // Red waiting timer pill placed cleanly BELOW the room sign bar (y=56, NEVER overlaps ml-pipeline!)
      const waitSec = Math.max(1, Math.floor((Date.now() - waitingStartedAt) / 1000));
      drawTooltipPill(
        166,
        58,
        t(`CC · batch=64 · ${waitSec}s`, `CC · 等你拍板 · ${waitSec}s`),
        "#FF8A80",
        "rgba(196,42,42,0.95)"
      );
    } else {
      const since = (Date.now() - approvedAt) / 1000;
      drawPixelSign(92, 46, "#10B981", "check");
      if (since < 2.2) {
        ctx.save();
        ctx.globalAlpha = Math.max(0, 1 - since / 2.2);
        drawTooltipPill(166, 58 - since * 8, t("✓ Approved · running", "✓ 已放行 · 运行中"), "#6EE7B7", "rgba(6,95,70,0.96)");
        ctx.restore();
      }
    }

    // ------------------------------------------------------------------
    // ROOM 1: web-platform (AGY + CDX sharing one repo room)
    // ------------------------------------------------------------------
    drawPlant(172, 22, false);
    drawWorker(242, 40, { skin: 0, hair: 4, outfit: PAL.emerald, seated: true, badge: "AGY", badgeColor: "#52B8FF", badgeY: 66 });
    drawChairSide(204, 49, true);
    drawWorker(213, 42, { skin: 2, hair: 2, outfit: PAL.emerald, facing: "right", seated: true, ringColor: "#20D98B", badge: "AGY", badgeColor: "#52B8FF", badgeY: 68 });
    drawConferenceTable(222, 50, 42, 22, Math.floor(elapsed * 2) % 2 === 0);
    // Solo Codex desk below
    drawWorker(243, 73, { skin: 0, hair: 1, outfit: PAL.emerald, raisedArm: true, seated: true, badge: "CDX", badgeColor: "#3DE699", badgeY: 98 });
    drawSoloDesk(220, 84, true, PAL.codeCyan);
    drawPixelSign(252, 65, "#38BDF8", "check");
    // Periodic handoff bubble between AGY and CDX
    if (Math.sin(elapsed * 1.1) > -0.2) {
      drawTooltipPill(516, 62, t("→ CDX review", "→ 交给 CDX"), "#3DE699", "rgba(18,24,36,0.92)");
    }

    // ------------------------------------------------------------------
    // ROOM 2: mobile-sdk (Cursor CUR + Antigravity AGY side-by-side)
    // ------------------------------------------------------------------
    drawPlant(329, 22, false);
    drawWorker(365, 58, { skin: 1, hair: 2, outfit: PAL.emerald, seated: true, badge: "CUR", badgeColor: "#22D3EE", badgeY: 88 });
    drawSoloDesk(342, 68, true, PAL.codeCyan);
    drawWorker(427, 58, { skin: 2, hair: 0, outfit: PAL.emerald, seated: true, badge: "AGY", badgeColor: "#52B8FF", badgeY: 88 });
    drawSoloDesk(404, 68, true, PAL.codeGreen);

    // ------------------------------------------------------------------
    // ROOM 3: docs-archive (Lights-off sleeping room matching closeup-sleep)
    // ------------------------------------------------------------------
    drawPlant(15, 152, true);
    drawWorker(122, 165, { skin: 1, hair: 1, outfit: PAL.emerald, sleeping: true, noShadow: true, badge: "CDX", badgeColor: "#3DE699", badgeY: 190 });
    drawSoloDesk(99, 174, false, PAL.codeCyan);
    // Floating pixel Zzz
    const zShift = Math.floor(elapsed * 3) % 4;
    ctx.save();
    ctx.fillStyle = "#E2E8F0";
    ctx.strokeStyle = PAL.ink;
    ctx.lineWidth = 2.5;
    ctx.font = "bold 11px SFMono-Regular, Menlo, monospace";
    ctx.textAlign = "left";
    const zx = 258;
    const zy = 330 - zShift * 3;
    ctx.strokeText("Z", zx, zy);
    ctx.fillText("Z", zx, zy);
    ctx.font = "bold 8px SFMono-Regular, Menlo, monospace";
    ctx.strokeText("z", zx + 11, zy - 9);
    ctx.fillText("z", zx + 11, zy - 9);
    ctx.restore();

    // ------------------------------------------------------------------
    // ROOM 4: Coffee Lounge (WorkBuddy taking a break)
    // ------------------------------------------------------------------
    drawEspressoBar(268, 161);
    drawWaterCooler(342, 155);
    drawLoungeSofa(384, 176);
    drawPlant(448, 172, false);
    drawWorker(324, 168, { skin: 0, hair: 3, outfit: PAL.violet, walking: false, badge: "WB", badgeColor: "#A855F7", badgeY: 196 });

    // ------------------------------------------------------------------
    // CORRIDOR: Patrolling Secretary with red folder when waiting
    // ------------------------------------------------------------------
    const secTarget = isWaiting ? 166 : (480 + Math.sin(elapsed * 0.45) * 180);
    secretary.x += (secTarget - secretary.x) * 0.035;
    drawWorker(Math.round(secretary.x / PX), 108, {
      skin: 2,
      hair: 4,
      outfit: PAL.teal,
      walking: Math.abs(secTarget - secretary.x) > 4,
      holdingFolder: isWaiting,
      badge: t("SEC", "秘书"),
      badgeColor: isWaiting ? "#FF4757" : "#38BDF8",
      badgeY: 134
    });

    // Subtle dimming spotlight over non-alert rooms when Red-Light is active
    if (isWaiting) {
      ctx.save();
      ctx.fillStyle = "rgba(10,14,22,0.16)";
      ctx.fillRect(318, 0, LOGICAL_W - 318, 224);
      ctx.fillRect(0, 266, LOGICAL_W, LOGICAL_H - 266);
      ctx.restore();
    }

    // Paper plane flying toward the notch
    drawPaperPlane();

    // User click feedback tooltip
    if (selectedBubble && Date.now() < selectedBubble.until) {
      const r = rooms[selectedBubble.roomIdx];
      drawTooltipPill(r.x + r.w / 2, r.y + r.h - 18, t(selectedBubble.textEn, selectedBubble.textZh), r.led || "#38BDF8", "rgba(18,24,36,0.96)");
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
        planeProgress += dt * 0.92;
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

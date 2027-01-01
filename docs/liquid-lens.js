/**
 * macOS 26 Liquid Lens v2 — Crystal Glass Refraction Engine
 * Copied cleanly from the locked Liquid Glass v2 baseline:
 *   bezel: 18, thickness: 34, ior: 1.56, dispersion: 0.065,
 *   dome: 0.16, blur: 1.8, mapBlur: 2.2, rimWidth: 1.5
 *
 * Uses SVG feDisplacementMap Snell bevel bending + 3-channel RGB chromatic
 * dispersion on Chromium, and degrades cleanly on Safari/Firefox with low-blur
 * optical glass (blur(1.8px)) + specular conic rim without throwing errors.
 */
(() => {
  'use strict';

  const SVG_NS = 'http://www.w3.org/2000/svg';

  const DEFAULTS = {
    bezel: 18,
    thickness: 34,
    ior: 1.56,
    dispersion: 0.065,
    dome: 0.16,
    blur: 1.8,
    mapBlur: 2.2,
    profile: 'squircle',
    mapScale: 1,
    strength: 1.0,
    rimWidth: 1.5,
  };

  function detectSvgBackdropSupport() {
    const ua = navigator.userAgent || '';
    const brands = navigator.userAgentData?.brands || [];
    const hasChromiumBrand = brands.some((b) => /Chrom|Edge|Opera|Brave/i.test(b.brand || ''));
    const hasChromiumUA = /(Chrome|Chromium|Edg|OPR)\//.test(ua);
    const isSafariOnly = /Safari\//.test(ua) && !hasChromiumBrand && !hasChromiumUA;
    const isFirefox = /Firefox\//.test(ua);
    if (isSafariOnly || isFirefox) return false;
    try {
      return (
        CSS.supports('backdrop-filter', 'url(#ll-probe)') ||
        CSS.supports('-webkit-backdrop-filter', 'url(#ll-probe)')
      );
    } catch {
      return false;
    }
  }

  const SUPPORTS_REFRACTION = detectSvgBackdropSupport();

  function clamp(v, min, max) {
    return v < min ? min : v > max ? max : v;
  }

  function smoothstep(a, b, x) {
    const t = clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
  }

  function roundedRectSDF(px, py, hw, hh, r) {
    const cr = Math.min(r, hw, hh);
    const qx = Math.abs(px) - hw + cr;
    const qy = Math.abs(py) - hh + cr;
    return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - cr;
  }

  function roundedRectNormal(px, py, hw, hh, r) {
    const eps = 1.0;
    const gx = roundedRectSDF(px + eps, py, hw, hh, r) - roundedRectSDF(px - eps, py, hw, hh, r);
    const gy = roundedRectSDF(px, py + eps, hw, hh, r) - roundedRectSDF(px, py - eps, hw, hh, r);
    const len = Math.hypot(gx, gy) || 1;
    return [gx / len, gy / len];
  }

  function surfaceHeight(t, profile) {
    const u = clamp(t, 0, 1);
    if (profile === 'circle') {
      return Math.sqrt(Math.max(0, 1 - (1 - u) * (1 - u)));
    }
    if (profile === 'lip') {
      const c = Math.pow(Math.max(0, 1 - Math.pow(1 - u, 3.6)), 0.28);
      return clamp(c - 0.06 * Math.sin(u * Math.PI) * u, 0, 1);
    }
    const soft = Math.pow(u, 0.92);
    return Math.pow(Math.max(0, 1 - Math.pow(1 - soft, 4)), 0.25);
  }

  function surfaceSlope(t, profile) {
    const dt = 0.012;
    const a = clamp(t - dt, 0.025, 1);
    const b = clamp(t + dt, 0.025, 1);
    return clamp((surfaceHeight(b, profile) - surfaceHeight(a, profile)) / (b - a), 0, 2.35);
  }

  function snellShift(slope, height, thickness, ior) {
    const theta1 = Math.atan(slope);
    const sinTheta2 = clamp(Math.sin(theta1) / ior, -0.98, 0.98);
    const theta2 = Math.asin(sinTheta2);
    const bend = Math.tan(theta1) - Math.tan(theta2);
    return (height * thickness + thickness * 0.22) * bend;
  }

  function buildDisplacementData(width, height, radius, opts) {
    const scale = opts.mapScale;
    const w = Math.max(12, Math.round(width * scale));
    const h = Math.max(12, Math.round(height * scale));
    const hw = w * 0.5;
    const hh = h * 0.5;
    const r = clamp(radius * scale, 2, Math.min(hw, hh));
    const bezel = clamp(opts.bezel * scale, 4, Math.min(hw, hh) * 0.96);
    const thickness = opts.thickness * scale * opts.strength;

    const dxArr = new Float32Array(w * h);
    const dyArr = new Float32Array(w * h);
    let maxAbs = 1;

    for (let y = 0; y < h; y++) {
      const py = y + 0.5 - hh;
      for (let x = 0; x < w; x++) {
        const px = x + 0.5 - hw;
        const idx = y * w + x;
        const sd = roundedRectSDF(px, py, hw, hh, r);
        let dx = 0;
        let dy = 0;

        if (sd <= 2.0) {
          const distIn = Math.max(0, -sd);
          const [nx, ny] = roundedRectNormal(px, py, hw, hh, r);

          if (distIn < bezel) {
            const t = distIn / bezel;
            const sh = surfaceHeight(t, opts.profile);
            const sl = surfaceSlope(t, opts.profile);
            const mag = snellShift(sl, sh, thickness, opts.ior);
            const innerFade = 1 - smoothstep(0.18, 1.0, t);
            const outerFade = smoothstep(-1.5, 2.5, -sd);
            const weight = innerFade * outerFade;
            dx -= nx * mag * weight;
            dy -= ny * mag * weight;
          }

          if (opts.dome > 0) {
            const u = px / hw;
            const v = py / hh;
            const r2 = clamp(u * u + v * v, 0, 1.2);
            const edgeGuard = smoothstep(0.0, 0.16, distIn / bezel);
            const domeFactor = opts.dome * 0.085 * (1 - 0.35 * r2) * edgeGuard;
            dx -= px * domeFactor;
            dy -= py * domeFactor;
          }
        }

        dxArr[idx] = dx;
        dyArr[idx] = dy;
        const ax = Math.abs(dx);
        const ay = Math.abs(dy);
        if (ax > maxAbs) maxAbs = ax;
        if (ay > maxAbs) maxAbs = ay;
      }
    }

    const canvas = document.createElement('canvas');
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext('2d');
    if (!ctx) return null;
    const img = ctx.createImageData(w, h);
    const out = img.data;
    const inv = 0.5 / maxAbs;

    for (let i = 0; i < w * h; i++) {
      const p = i * 4;
      out[p] = clamp(Math.round((dxArr[i] * inv + 0.5) * 255), 0, 255);
      out[p + 1] = clamp(Math.round((dyArr[i] * inv + 0.5) * 255), 0, 255);
      out[p + 2] = 128;
      out[p + 3] = 255;
    }
    ctx.putImageData(img, 0, 0);

    return {
      url: canvas.toDataURL('image/png'),
      maxScale: (maxAbs * 2) / scale,
    };
  }

  let svgRoot = null;
  let svgDefs = null;
  function getDefs() {
    if (svgDefs) return svgDefs;
    svgRoot = document.createElementNS(SVG_NS, 'svg');
    svgRoot.setAttribute('width', '1');
    svgRoot.setAttribute('height', '1');
    svgRoot.setAttribute('aria-hidden', 'true');
    svgRoot.style.cssText =
      'position:fixed;top:0;left:0;width:1px;height:1px;opacity:0.001;pointer-events:none;overflow:hidden;';
    svgDefs = document.createElementNS(SVG_NS, 'defs');
    svgRoot.appendChild(svgDefs);
    document.body.appendChild(svgRoot);
    return svgDefs;
  }

  function svgEl(tag, attrs = {}) {
    const node = document.createElementNS(SVG_NS, tag);
    for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, String(v));
    return node;
  }

  function mountFilter(id, width, height, mapData, opts) {
    const defs = getDefs();
    const prev = document.getElementById(id);
    if (prev) prev.remove();

    const pad = Math.ceil(Math.max(8, mapData.maxScale * 0.7));
    const filter = svgEl('filter', {
      id,
      filterUnits: 'userSpaceOnUse',
      primitiveUnits: 'userSpaceOnUse',
      'color-interpolation-filters': 'sRGB',
      x: -pad,
      y: -pad,
      width: width + pad * 2,
      height: height + pad * 2,
    });

    let src = 'SourceGraphic';
    if (opts.blur > 0.05) {
      filter.appendChild(
        svgEl('feGaussianBlur', {
          in: 'SourceGraphic',
          stdDeviation: Math.min(2.5, opts.blur).toFixed(2),
          edgeMode: 'duplicate',
          result: 'll_blurred',
        }),
      );
      src = 'll_blurred';
    }

    const feImg = svgEl('feImage', {
      x: 0,
      y: 0,
      width,
      height,
      preserveAspectRatio: 'none',
      href: mapData.url,
      result: 'll_map_raw',
    });
    feImg.setAttributeNS('http://www.w3.org/1999/xlink', 'xlink:href', mapData.url);
    filter.appendChild(feImg);

    filter.appendChild(
      svgEl('feGaussianBlur', {
        in: 'll_map_raw',
        stdDeviation: Math.max(0.8, opts.mapBlur).toFixed(2),
        edgeMode: 'duplicate',
        result: 'll_map',
      }),
    );

    const dispFactor = clamp(opts.dispersion, 0.005, 0.25);
    const scaleG = Math.min(mapData.maxScale, 88);
    const scaleR = scaleG * (1 + dispFactor * 1.15);
    const scaleB = scaleG * Math.max(0.45, 1 - dispFactor * 1.15);

    filter.appendChild(
      svgEl('feDisplacementMap', {
        in: src,
        in2: 'll_map',
        scale: scaleR.toFixed(2),
        xChannelSelector: 'R',
        yChannelSelector: 'G',
        result: 'll_dR',
      }),
    );
    filter.appendChild(
      svgEl('feColorMatrix', {
        in: 'll_dR',
        type: 'matrix',
        values: '1 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 1 0',
        result: 'll_R',
      }),
    );

    filter.appendChild(
      svgEl('feDisplacementMap', {
        in: src,
        in2: 'll_map',
        scale: scaleG.toFixed(2),
        xChannelSelector: 'R',
        yChannelSelector: 'G',
        result: 'll_dG',
      }),
    );
    filter.appendChild(
      svgEl('feColorMatrix', {
        in: 'll_dG',
        type: 'matrix',
        values: '0 0 0 0 0  0 1 0 0 0  0 0 0 0 0  0 0 0 1 0',
        result: 'll_G',
      }),
    );

    filter.appendChild(
      svgEl('feDisplacementMap', {
        in: src,
        in2: 'll_map',
        scale: scaleB.toFixed(2),
        xChannelSelector: 'R',
        yChannelSelector: 'G',
        result: 'll_dB',
      }),
    );
    filter.appendChild(
      svgEl('feColorMatrix', {
        in: 'll_dB',
        type: 'matrix',
        values: '0 0 0 0 0  0 0 0 0 0  0 0 1 0 0  0 0 0 1 0',
        result: 'll_B',
      }),
    );

    filter.appendChild(
      svgEl('feComposite', {
        in: 'll_R',
        in2: 'll_G',
        operator: 'arithmetic',
        k1: 0,
        k2: 1,
        k3: 1,
        k4: 0,
        result: 'll_RG',
      }),
    );
    filter.appendChild(
      svgEl('feComposite', {
        in: 'll_RG',
        in2: 'll_B',
        operator: 'arithmetic',
        k1: 0,
        k2: 1,
        k3: 1,
        k4: 0,
      }),
    );

    defs.appendChild(filter);
    return { scaleR, scaleG, scaleB };
  }

  function ensureLayers(el) {
    if (!el.hasAttribute('data-ll-nowrap') && !el.querySelector(':scope > .ll-content')) {
      const content = document.createElement('div');
      content.className = 'll-content';
      while (el.firstChild) content.appendChild(el.firstChild);
      el.appendChild(content);
    }
    for (const cls of ['ll-glare', 'll-prism', 'll-rim']) {
      if (!el.querySelector(`:scope > .${cls}`)) {
        const layer = document.createElement('span');
        layer.className = cls;
        layer.setAttribute('aria-hidden', 'true');
        el.appendChild(layer);
      }
    }
  }

  function readRadius(el, width, height) {
    const attr = el.dataset.llRadius;
    if (attr !== undefined) return clamp(parseFloat(attr), 0, Math.min(width, height) * 0.5);
    const cs = getComputedStyle(el);
    const r = Math.max(
      parseFloat(cs.borderTopLeftRadius) || 0,
      parseFloat(cs.borderBottomLeftRadius) || 0,
    );
    return clamp(r, 0, Math.min(width, height) * 0.5);
  }

  function readOpts(el, overrides = {}) {
    const d = el.dataset;
    return {
      ...DEFAULTS,
      ...(d.llBezel ? { bezel: parseFloat(d.llBezel) } : {}),
      ...(d.llThickness ? { thickness: parseFloat(d.llThickness) } : {}),
      ...(d.llIor ? { ior: parseFloat(d.llIor) } : {}),
      ...(d.llDispersion ? { dispersion: parseFloat(d.llDispersion) } : {}),
      ...(d.llDome ? { dome: parseFloat(d.llDome) } : {}),
      ...(d.llBlur ? { blur: parseFloat(d.llBlur) } : {}),
      ...(d.llMapBlur ? { mapBlur: parseFloat(d.llMapBlur) } : {}),
      ...(d.llStrength ? { strength: parseFloat(d.llStrength) } : {}),
      ...(d.llProfile ? { profile: d.llProfile } : {}),
      ...(d.llRimWidth ? { rimWidth: parseFloat(d.llRimWidth) } : {}),
      ...overrides,
    };
  }

  function applyCrystalFallback(el, blurPx) {
    const safeBlur = Math.min(2.5, Math.max(0.5, blurPx || 1.8));
    el.style.setProperty(
      '--ll-backdrop-filter',
      `blur(${safeBlur}px) saturate(var(--ll-sat)) brightness(var(--ll-bri)) contrast(var(--ll-con))`,
    );
    el.dataset.llMode = 'css-crystal';
  }

  let uid = 0;
  const instances = new Map();

  function renderLens(el, overrides = {}) {
    ensureLayers(el);
    let inst = instances.get(el);
    if (!inst) {
      inst = { id: `ll-filter-${++uid}`, lastKey: '' };
      instances.set(el, inst);
    }

    const rect = el.getBoundingClientRect();
    const width = Math.round(rect.width);
    const height = Math.round(rect.height);
    if (width < 8 || height < 8) return;

    const opts = readOpts(el, overrides);
    const radius = readRadius(el, width, height);
    el.style.setProperty('--ll-rim-width', `${opts.rimWidth}px`);

    if (!SUPPORTS_REFRACTION) {
      applyCrystalFallback(el, opts.blur);
      return;
    }

    const key = [
      width,
      height,
      radius.toFixed(1),
      opts.bezel,
      opts.thickness,
      opts.ior,
      opts.dispersion,
      opts.dome,
      opts.blur,
      opts.mapBlur,
      opts.profile,
      opts.strength,
    ].join('|');

    if (inst.lastKey === key && el.dataset.llMode === 'svg-snell') return;
    inst.lastKey = key;

    const prevId = inst.activeId;
    const nextId = `ll-filter-${++uid}`;
    const mapData = buildDisplacementData(width, height, radius, opts);
    if (!mapData || !mapData.url.startsWith('data:image/png;base64,') || !(mapData.maxScale > 0.5)) {
      applyCrystalFallback(el, opts.blur);
      return;
    }

    try {
      mountFilter(nextId, width, height, mapData, opts);
    } catch {
      applyCrystalFallback(el, opts.blur);
      return;
    }

    el.style.setProperty(
      '--ll-backdrop-filter',
      `url(#${nextId}) saturate(var(--ll-sat)) brightness(var(--ll-bri)) contrast(var(--ll-con))`,
    );
    inst.activeId = nextId;
    if (prevId && prevId !== nextId) {
      document.getElementById(prevId)?.remove();
    }

    el.dataset.llMode = 'svg-snell';
  }

  let pointerBound = false;
  function bindPointerLight() {
    if (pointerBound || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    pointerBound = true;
    document.addEventListener(
      'pointermove',
      (e) => {
        document.querySelectorAll('.liquid-lens').forEach((el) => {
          const rect = el.getBoundingClientRect();
          if (rect.width === 0 || rect.height === 0) return;
          const cx = rect.left + rect.width * 0.5;
          const cy = rect.top + rect.height * 0.5;
          const px = clamp(((e.clientX - rect.left) / rect.width) * 100, -10, 110);
          const py = clamp(((e.clientY - rect.top) / rect.height) * 100, -10, 110);
          const angle = (Math.atan2(e.clientY - cy, e.clientX - cx) * 180) / Math.PI + 90;
          el.style.setProperty('--ll-px', `${px.toFixed(1)}%`);
          el.style.setProperty('--ll-py', `${py.toFixed(1)}%`);
          el.style.setProperty('--ll-light-angle', `${angle.toFixed(1)}deg`);
        });
      },
      { passive: true },
    );
  }

  const roTimers = new WeakMap();
  const ro = new ResizeObserver((entries) => {
    for (const entry of entries) {
      const el = entry.target;
      const prev = roTimers.get(el);
      if (prev) clearTimeout(prev);
      roTimers.set(
        el,
        setTimeout(() => renderLens(el), 70),
      );
    }
  });

  function initAll(overrides = {}) {
    bindPointerLight();
    document.querySelectorAll('.liquid-lens').forEach((el) => {
      renderLens(el, overrides);
      ro.observe(el);
    });
  }

  window.LiquidLens = {
    init: initAll,
    update: (overrides) => document.querySelectorAll('.liquid-lens').forEach((el) => renderLens(el, overrides)),
    render: renderLens,
    supportsRefraction: SUPPORTS_REFRACTION,
  };

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', () => initAll());
  } else {
    initAll();
  }
})();

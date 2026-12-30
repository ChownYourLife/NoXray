// NoXray bindings for the vendored @moerat/liquid-glass vanilla engine.
(function () {
  "use strict";

  const host = document.querySelector("[data-glass-morph]");
  if (!host) return;
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");
  const opaque = matchMedia("(prefers-contrast: more), (prefers-reduced-transparency: reduce), (forced-colors: active)");
  let scene, engine, group;

  function markExpanded(host, expanded) {
    host.dataset.morphExpanded = host.dataset.expanded = String(expanded);
    const toggle = host.querySelector("button[aria-expanded]");
    if (toggle) {
      toggle.setAttribute("aria-expanded", String(expanded));
      toggle.dataset.tool = expanded ? "collapseTools" : "expandTools";
      toggle.title = t(toggle.dataset.tool);
      toggle.setAttribute("aria-label", toggle.title);
    }
    host.querySelectorAll(":scope > [data-lg-piece]").forEach((piece, index) => {
      piece.inert = index > 0 && !expanded;
    });
  }

  function prepare(host) {
    host.setAttribute("data-lg-group", "");
    host.setAttribute("data-lg-morph", "");
    host.style.gap = Number(host.dataset.morphGap ?? 16) + "px";
    for (const button of host.querySelectorAll(":scope > button")) {
      const piece = document.createElement("span");
      piece.className = "nx-glass-piece";
      piece.setAttribute("data-lg-piece", "");
      piece.setAttribute("data-lg-ignore", "");
      button.before(piece);
      piece.append(button);
      button.setAttribute("data-lg-button", "");
      const face = document.createElement("span");
      face.className = "nx-glass-face";
      face.setAttribute("data-lg-button-face", "");
      face.append(...button.childNodes);
      const ring = document.createElement("span");
      ring.className = "nx-glass-ring";
      ring.setAttribute("data-lg-button-ring", "");
      ring.setAttribute("data-lg-ignore", "");
      ring.setAttribute("aria-hidden", "true");
      button.append(face, ring);
    }
    markExpanded(host, host.dataset.morphExpanded !== "false");
  }

  function toggle() {
    const expanded = host.dataset.expanded !== "true";
    markExpanded(host, expanded);
    group?.move(expanded);
  }

  function mountMorph(host) {
    const handle = scene.addSurface(host, {
      body: false, material: "regular", overhang: 64, overhangY: 64,
    });
    const events = new AbortController();
    const spring = engine.createSpring(Number(host.dataset.expanded === "true"));
    const spacing = Math.max(0, Number(host.dataset.morphSpacing ?? 12));
    const pieces = Array.from(host.querySelectorAll(":scope > [data-lg-piece]"), el => {
      const button = el.querySelector("button");
      return {
        el, button, face: button.querySelector("[data-lg-button-face]"), ring: button.querySelector("[data-lg-button-ring]"),
        machine: engine.createPressMachine({ reducedMotion: () => reduced.matches }),
        frame: null, active: false,
      };
    });
    let cancel = null, last = 0;
    let paintFrame = 0;
    const poses = [];

    // The worker may present a glass frame later than the page. Keep the
    // matching icon pose with each submitted frame, even when frames coalesce.
    function present() {
      paintFrame = 0;
      const { shown } = scene.frameOf(host);
      let latest;
      while (poses.length && (poses[0].frame <= shown || performance.now() - poses[0].time > 160)) {
        latest = poses.shift();
      }
      if (latest) apply(latest.styles);
      if (poses.length) paintFrame = requestAnimationFrame(present);
    }

    function apply(styles) {
      styles.forEach(({ transform, opacity, face }, i) => {
        const p = pieces[i];
        scene.glide(p.el, { transform, opacity });
        scene.glide(p.face, { transform: face });
        scene.glide(p.ring, { transform: face });
      });
    }

    // Read resting geometry together. The animation only writes transforms
    // and shapes, never reads layout back from a transformed element.
    function measure() {
      if (!host.clientWidth || !host.clientHeight) return;
      const cx = host.clientWidth / 2, cy = host.clientHeight / 2;
      for (const p of pieces) {
        p.w = p.el.offsetWidth;
        p.h = p.el.offsetHeight;
        p.x = p.el.offsetLeft;
        p.y = p.el.offsetTop;
        p.dx = cx - p.x - p.w / 2;
        p.dy = cy - p.y - p.h / 2;
        p.radii = Array(4).fill(Math.min(p.w, p.h) / 2);
        p.machine.size(p.w, p.h);
      }
      draw();
    }

    function draw(syncToGlass = false) {
      const progress = spring.value;
      const folded = 1 - Math.min(1, Math.max(0, progress));
      const scale = 1 - folded * folded;
      const fade = Math.min(1, Math.max(0, (progress - .25) * 2));
      const merge = spacing * (24 / 7.33) * scale;
      const shapes = [];
      const styles = [];
      pieces.forEach((p, index) => {
        const dx = p.dx * (1 - progress), dy = p.dy * (1 - progress);
        const s = index ? scale : 1;
        styles.push({
          transform: "translate(" + dx + "px," + dy + "px) scale(" + s + ")",
          opacity: index ? String(fade * fade * (3 - 2 * fade)) : "1",
          face: p.transform || "",
        });
        if (s <= .001) return;
        const x = p.x + dx + p.w * (1 - s) / 2, y = p.y + dy + p.h * (1 - s) / 2;
        const bodies = p.frame ? engine.pressShapes(p.frame, p.radii) :
          [engine.shape("body", { x: 0, y: 0, width: p.w, height: p.h }, p.radii)];
        for (const body of bodies) {
          const r = body.rect;
          shapes.push({
            ...body,
            rect: { x: x + r.x * s, y: y + r.y * s, width: r.width * s, height: r.height * s },
            radii: body.radii.map(radius => radius * s),
            merge: body.role === "body" ? merge : body.merge,
            taperMerge: body.role === "body",
          });
        }
      });
      handle.setShapes(shapes, "members");
      if (!syncToGlass || reduced.matches || scene.error) {
        poses.length = 0;
        apply(styles);
        return;
      }
      const { next } = scene.frameOf(host);
      if (poses.at(-1)?.frame === next) poses.pop();
      poses.push({ frame: next, styles, time: performance.now() });
      if (!paintFrame) paintFrame = requestAnimationFrame(present);
    }

    function tick(now) {
      const dt = Math.max(0, now - last) / 1000;
      last = Math.max(last, now);
      let moving = spring.active && engine.stepSpring(spring, dt);
      for (const p of pieces) {
        if (!p.active) continue;
        const frame = p.machine.advance(dt);
        p.active = frame.moving || p.machine.pressed;
        p.frame = p.active ? frame : null;
        const b = frame.body;
        const dx = b.x + (b.width - p.w) / 2, dy = b.y + (b.height - p.h) / 2;
        p.transform = p.active && p.w && p.h ?
          "translate(" + dx + "px," + dy + "px) scale(" + b.width / p.w + "," + b.height / p.h + ")" : "";
        moving ||= frame.moving;
      }
      draw(true);
      // Returning false stops scheduling. Only the disposer unregisters
      // this callback from future scene frames, including those from polling.
      if (!moving) {
        cancel();
        cancel = null;
      }
      return moving;
    }

    function wake() {
      if (cancel) return;
      last = performance.now();
      cancel = scene.animate(tick, { movesLayout: false });
    }

    function move(expanded) {
      const target = Number(expanded);
      if (reduced.matches || scene.error || !host.hasAttribute("data-lg-entered")) {
        engine.springSet(spring, target);
        draw();
      } else {
        engine.springTo(spring, target, {
          dampingRatio: expanded ? .91 : .94, response: expanded ? .46 : .42,
        });
        wake();
      }
    }

    for (const p of pieces) {
      const { button, machine } = p;
      let pointer = null, bounds;
      const on = (name, handler) => button.addEventListener(name, handler, { signal: events.signal });
      const point = e => ({
        x: (e.clientX - bounds.left) * p.w / (bounds.width || 1),
        y: (e.clientY - bounds.top) * p.h / (bounds.height || 1),
      });
      on("pointerdown", e => {
        if (e.button !== 0 || button.disabled || pointer !== null || scene.error || !host.hasAttribute("data-lg-entered")) return;
        bounds = button.getBoundingClientRect();
        pointer = e.pointerId;
        if (e.isTrusted && !button.hasPointerCapture(pointer)) button.setPointerCapture(pointer);
        machine.press(point(e));
        p.active = true;
        wake();
      });
      on("pointermove", e => {
        if (pointer !== e.pointerId) return;
        machine.move(point(e));
        wake();
      });
      const release = e => {
        if (pointer !== e.pointerId) return;
        pointer = null;
        machine.release();
        p.active = true;
        wake();
      };
      on("pointerup", release);
      on("pointercancel", release);
      on("lostpointercapture", release);
      on("keydown", e => {
        if (e.repeat || (e.key !== " " && e.key !== "Enter") || machine.pressed || scene.error) return;
        machine.press();
        p.active = true;
        wake();
      });
      function endPress() {
        if (!machine.pressed) return;
        pointer = null;
        machine.release();
        p.active = true;
        wake();
      }
      on("keyup", e => {
        if (e.key === " " || e.key === "Enter") endPress();
      });
      on("blur", endPress);
    }
    measure();
    return {
      move, measure,
      remove() {
        cancel?.();
        cancelAnimationFrame(paintFrame);
        events.abort();
        for (const p of pieces) p.face.style.transform = p.ring.style.transform = "";
        handle.remove();
      },
    };
  }

  function sync() {
    if (!scene) return;
    if (!host.getClientRects().length || opaque.matches || scene.error) {
      group?.remove();
      group = null;
    } else if (group) {
      group.measure();
    } else {
      group = mountMorph(host);
    }
  }

  async function init() {
    prepare(host);
    host.querySelector("[aria-expanded]").addEventListener("click", toggle);
    if (typeof OffscreenCanvas === "undefined" || typeof Worker === "undefined" ||
        !HTMLCanvasElement.prototype.transferControlToOffscreen) return;
    reduced.addEventListener("change", () => {
      if (reduced.matches) group?.move(host.dataset.expanded === "true");
    });
    opaque.addEventListener("change", sync);
    // Only the toolbar is a live surface. Its fixed color and ignored icon
    // subtree keep the renderer from capturing buttons or the scrolling page.
    try {
      engine = await import("/vendor/liquid-glass/index.js");
      scene = engine.createGlassScene({
        root: host, backdrop: "#112039", appearance: "dark", material: "regular", adaptive: false,
      });
      new ResizeObserver(sync).observe(host);
      new MutationObserver(sync).observe(document.documentElement, { attributes: true, attributeFilter: ["dir"] });
      // A body-less surface loses its canvas without a fallback attribute
      // if the browser cannot create (or loses) its WebGL context.
      new MutationObserver(() => { if (scene.error && group) sync(); }).observe(host, { childList: true });
      sync();
    } catch (err) {
      console.warn("Liquid Glass unavailable, using CSS:", err);
    }
  }

  init();
})();

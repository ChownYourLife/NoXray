// Run after "bash openwrt/build.sh host" with Playwright and Chromium installed.
// The host runs on loopback with a disposable store and no TPROXY rules.
const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { mkdtemp, rm } = require("node:fs/promises");
const { createServer } = require("node:net");
const { tmpdir } = require("node:os");
const { join } = require("node:path");
const { setTimeout: pause } = require("node:timers/promises");
const { chromium } = require("playwright");

async function run() {
  const socket = createServer().listen(0, "127.0.0.1");
  await once(socket, "listening");
  const address = "127.0.0.1:" + socket.address().port;
  await new Promise(resolve => socket.close(resolve));
  const url = "http://" + address;
  const data = await mkdtemp(join(tmpdir(), "noxray-ui-"));
  const server = spawn(join(__dirname, "../build/host/noxray-openwrt"), [
    "-listen", address, "-data", data, "-no-tproxy", "-assets", join(__dirname, "../../app/build/core/geo"),
  ], { stdio: "inherit" });
  let browser;
  try {
    await once(server, "spawn");
    for (let attempts = 0; attempts < 80; attempts++) {
      if (server.exitCode !== null) throw Error("Local test server exited");
      if (await fetch(url + "/api/status").then(r => r.ok, () => false)) break;
      await pause(50);
    }
    browser = await chromium.launch({
      executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
      args: ["--enable-unsafe-swiftshader"],
    });
    const page = await browser.newPage({ viewport: { width: 1250, height: 812 } });
    page.setDefaultTimeout(8000);
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    page.on("console", msg => { if (msg.type() === "error") errors.push(msg.text()); });
    page.on("response", res => { if (res.status() >= 400) errors.push(res.status() + " " + res.url()); });
    await page.route("**/*", route => {
      const request = route.request();
      const u = new URL(request.url());
      // Only the temporary server's language preference can be changed.
      if (u.origin !== url || (request.method() !== "GET" && u.pathname !== "/api/settings")) {
        errors.push("Unexpected request " + u.pathname);
        return route.abort();
      }
      return route.continue();
    });
    await page.goto(url);
    const group = page.locator("[data-glass-morph]");
    const toggle = group.locator("button[aria-expanded]");
    const importTool = group.locator('[data-tool="importBtn"]');
    const piece = group.locator("[data-lg-piece]");
    await page.waitForSelector("[data-glass-morph][data-lg-entered]");
    const sideNav = page.locator("#sideNav");
    const sideLens = sideNav.locator(":scope > .nav-lens");
    assert.equal(await sideLens.count(), 1);
    assert.equal(await sideLens.evaluate(el => getComputedStyle(el).backdropFilter), "none");
    await sideNav.locator('[data-sec="servers"]').click();
    await page.waitForSelector("#page-servers.active");
    assert.equal(await sideNav.locator(".active").getAttribute("data-sec"), "servers");
    assert.notEqual(await sideNav.evaluate(el => getComputedStyle(el).getPropertyValue("--nav-lens-y")), "0px");
    await sideNav.locator('[data-sec="servers"]').focus();
    await page.keyboard.press("ArrowUp");
    await page.waitForSelector("#page-dashboard.active");
    assert.equal(await sideNav.locator(".active").getAttribute("data-sec"), "dashboard");
    const row = await group.boundingBox();
    assert.equal(row.width, 248);
    assert.equal(row.height, 50);
    assert.equal(await piece.count(), 4);
    for (let i = 0; i < 4; i++) {
      const b = await piece.nth(i).boundingBox();
      assert.deepEqual(b, { x: row.x + i * 66, y: row.y, width: 50, height: 50 });
    }
    assert(await group.locator("#dashTestAllBtn").isDisabled());
    const waitForFold = () => page.waitForFunction(() => {
      const host = document.querySelector("[data-glass-morph]");
      const rect = host.getBoundingClientRect();
      const [first, ...rest] = host.querySelectorAll("[data-lg-piece]");
      const b = first.getBoundingClientRect();
      return Math.abs(b.left + b.width / 2 - rect.left - rect.width / 2) < .01 &&
        rest.every(p => p.inert && p.getBoundingClientRect().width === 0);
    });
    await toggle.click();
    await waitForFold();
    assert.deepEqual(await group.boundingBox(), row);
    await page.keyboard.press("Tab");
    assert(!await group.evaluate(g => g.contains(document.activeElement)));
    await toggle.press("Space");
    await page.waitForFunction(() => {
      const w = document.querySelectorAll("[data-lg-piece]")[1].getBoundingClientRect().width;
      return w > 0 && w < 50;
    });
    await toggle.press("Enter");
    await waitForFold();
    await toggle.click();
    await page.waitForFunction(() => document.querySelectorAll("[data-lg-piece]")[1].getBoundingClientRect().width === 50);
    await page.waitForTimeout(1850);
    // One full status poll after the spring settles must not restart the animation.
    const idle = await group.evaluate(g => new Promise(resolve => {
      let count = 0;
      const observer = new MutationObserver(records => {
        count += records.filter(r => !r.target.matches("canvas")).length;
      });
      observer.observe(g, { subtree: true, attributes: true, childList: true });
      setTimeout(() => { observer.disconnect(); resolve(count); }, 1700);
    }));
    assert.equal(idle, 0, "toolbar still updating at rest");
    console.log("Passed geometry, interruption, keyboard and idle checks");

    async function dialog(trigger, small = false) {
      await trigger.click();
      await page.waitForSelector("#modalBg.open #modalBox");
      const content = page.locator("#modalContent");
      assert.equal(await page.locator("#modalBox canvas").count(), 0);
      assert(await content.evaluate(el => el.scrollWidth <= el.clientWidth + 1), "dialog overflows horizontally");
      if (small) {
        assert(await content.evaluate(el => el.scrollHeight <= el.clientHeight + 1), "short dialog scrolls");
        await page.locator("#mImportText").fill("unsaved draft");
        await page.waitForTimeout(1600);
        assert.equal(await page.locator("#mImportText").inputValue(), "unsaved draft");
      }
      await page.keyboard.press("Escape");
      assert(!await page.locator("#modalBox").isVisible());
      assert(await trigger.evaluate(el => document.activeElement === el), "dialog did not restore focus");
    }
    // The page never samples scrolling controls into panels or navigation.
    const checkPanels = async () => {
      const moving = await page.evaluate(() => {
        const surfaces = document.querySelectorAll(".nx-card, .sidebar, .nav-item, .bottom-nav, .modal, .modal-bg, .more-sheet, .sheet-bg, .seg");
        return [...surfaces].filter(el => el.querySelector("canvas") ||
          getComputedStyle(el).backdropFilter !== "none").map(el => el.id || el.className);
      });
      assert.deepEqual(moving, [], "panels reflecting scrolling content");
    };
    await checkPanels();
    await page.mouse.wheel(0, 720);
    await page.waitForFunction(() => window.scrollY > 0);
    await checkPanels();
    await page.evaluate(() => scrollTo(0, 0));
    await dialog(importTool, true);
    await dialog(importTool);
    async function inspect(section) {
      await page.waitForSelector("#page-" + section + ".active");
      await checkPanels();
      const issues = await page.evaluate(() => {
        const issues = [];
        if (document.documentElement.scrollWidth > innerWidth) issues.push("page width");
        if (document.querySelector("[data-lg-surface]:not([data-glass-morph])")) issues.push("unexpected canvas");
        for (const el of document.querySelectorAll(".page.active :is(button,select,input,textarea), .bottom-nav button")) {
          if (!el.offsetWidth || el.closest(".table-scroll")) continue;
          const r = el.getBoundingClientRect();
          if (r.left < -1 || r.right > innerWidth + 1) issues.push("offscreen " + (el.id || el.textContent));
        }
        return issues;
      });
      assert.deepEqual(issues, [], section);
      assert.deepEqual(errors, []);
    }
    for (const width of [1250, 390, 320, 768, 1040]) {
      await page.setViewportSize({ width, height: 812 });
      if (width <= 740) {
        const bottomLens = page.locator("#bottomNav > .nav-lens");
        assert.equal(await bottomLens.count(), 1);
        assert.equal(await bottomLens.evaluate(el => getComputedStyle(el).backdropFilter), "none");
      }
      if (width === 390 || width === 768) {
        if (width === 390) await page.locator("#mobileMoreBtn").click();
        const language = width === 390 ? "fa" : "en";
        await Promise.all([
          page.waitForResponse(r => r.url().endsWith("/api/settings")),
          page.locator(width === 390 ? ".more-sheet-foot button" : "#langToggle").click(),
        ]);
        assert.equal(await page.locator("html").getAttribute("lang"), language);
        const a = await piece.first().boundingBox(), b = await piece.last().boundingBox();
        assert.equal(a.x > b.x, language === "fa");
      }
      await inspect("dashboard");
      if (width === 1040) break;
      for (const section of ["servers", "subscriptions", "chains", "routing", "connections", "logs", "settings", "dashboard"]) {
        const selector = ' [data-sec="' + section + '"]';
        const nav = width > 740 ? "#sideNav" : "#bottomNav";
        if (await page.locator(nav + selector).count()) {
          await page.locator(nav + selector).click();
        } else {
          await page.locator("#mobileMoreBtn").click();
          await page.waitForSelector("#moreSheet");
          await checkPanels();
          await page.locator("#moreSheetNav" + selector).click();
        }
        await inspect(section);
        if (section === "servers") {
          await page.locator('[data-group="flat"]').click();
          await page.locator("#serverSearch").fill("test");
          await page.waitForSelector('[data-group="flat"].active');
          await inspect(section);
        }
        if (section === "settings") {
          await page.locator('[onclick="addExtraPortRow()"]').click();
          assert.equal(await page.locator("#extraPortsList select").inputValue(), "auto:");
          await inspect(section);
        }
        if ([1250, 320].includes(width) && ["servers", "subscriptions", "chains", "routing"].includes(section)) {
          await dialog(page.locator(".page.active .page-header .primary"));
        }
      }
      console.log("Passed all eight sections at " + width + "px");
    }

    await page.waitForSelector("[data-glass-morph][data-lg-entered]");
    await page.emulateMedia({ reducedMotion: "reduce" });
    await toggle.click();
    await waitForFold();
    await toggle.click();
    assert.equal((await piece.nth(1).boundingBox()).width, 50);
    await page.emulateMedia({ forcedColors: "active" });
    await page.waitForSelector("[data-lg-surface]", { state: "detached" });
    await toggle.click();
    assert.equal((await toggle.boundingBox()).x + 25, (await group.boundingBox()).x + 124);
    await toggle.click();
    assert(await importTool.isVisible());
    assert.deepEqual(errors, []);
    console.log("Passed reduced motion and CSS fallback checks");

    // Fill the client with a large fixture without storing any real targets.
    await page.emulateMedia({ reducedMotion: "no-preference", forcedColors: "none" });
    await page.route(url + "/api/state", async route => {
      const response = await route.fetch();
      const state = await response.json();
      state.nodes = Array.from({ length: 60 }, (_, i) => ({
        id: "demo-" + i, name: "Sample " + i + " " + "X".repeat(64), proto: "vless",
        latencyMs: [499, 500, 999, 1000][i] || 0,
        address: "example.invalid", port: 443, subscriptionId: "fixture",
      }));
      state.subscriptions = [{ id: "fixture", name: "Long test subscription", enabled: true }];
      await route.fulfill({ response, json: state });
    });
    await page.setViewportSize({ width: 320, height: 720 });
    await page.reload();
    await page.waitForSelector("#dashTestAllBtn:enabled");
    await group.locator('[data-tool="navServers"]').click();
    await inspect("servers");
    assert.equal(await page.locator("#serversList [data-ping]").count(), 60);
    assert.deepEqual(
      await page.locator("#serversList .delay-btn").evaluateAll(buttons =>
        buttons.slice(0, 4).map(button =>
          ["ok", "good", "mid", "bad"].find(name => button.classList.contains(name)) || "untested",
        ),
      ),
      ["ok", "good", "good", "mid"],
    );
    await page.locator(".group-head").click();
    assert(!await page.locator(".group-body").isVisible());
    await page.locator(".group-head").click();
    await page.locator("#serversList [data-ping]").last().scrollIntoViewIfNeeded();
    await checkPanels();
    await page.locator("#serverSearch").fill("Sample 17 ");
    assert.equal(await page.locator("#serversList [data-ping]").count(), 1);
    await page.locator('#bottomNav [data-sec="dashboard"]').click();
    assert.equal(await page.evaluate(() => window.scrollY), 0);
    await page.waitForSelector("[data-glass-morph][data-lg-entered]");
    await checkPanels();
    assert.deepEqual(errors, []);
    console.log("Passed scrolling and filtering with 60 local fixture rows");

    await browser.close();
    browser = await chromium.launch({
      executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
      args: ["--disable-webgl"],
    });
    const fallback = await browser.newPage();
    fallback.setDefaultTimeout(8000);
    // Chromium can still create a WebGL context in a worker with
    // --disable-webgl. Simulate browsers without worker canvases too.
    await fallback.addInitScript(() => { delete window.OffscreenCanvas; });
    fallback.on("pageerror", error => errors.push(error.message));
    await fallback.goto(url);
    const tools = fallback.locator("[data-glass-morph]");
    await fallback.waitForSelector("[data-glass-morph] [data-lg-piece]");
    assert.equal(await tools.locator("canvas").count(), 0);
    await tools.locator("[aria-expanded=true]").click();
    assert.equal(await tools.locator("button:visible").count(), 1);
    await tools.locator("[aria-expanded=false]").click();
    assert.equal(await tools.locator("button:visible").count(), 4);
    assert.deepEqual(errors, []);
    console.log("Passed without WebGL or worker canvases");
  } finally {
    await browser?.close();
    if (server.pid && server.exitCode === null) {
      const exit = once(server, "exit");
      server.kill("SIGTERM");
      await exit;
    }
    await rm(data, { recursive: true, force: true });
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });

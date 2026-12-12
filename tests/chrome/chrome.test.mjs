// Renders the branded CryptPad and asserts that named elements equal the suite
// kit's tokens, read from the rendered page, so the kit and the toolbar cannot
// drift. Apps run in a sandbox frame; the toolbar is measured inside it.
import assert from "node:assert/strict";
import { after, before, describe, test } from "node:test";
import { chromium } from "playwright";
import { ORIGIN, SANDBOX_ORIGIN, start } from "./serve.mjs";

const WIDTHS = [393, 1280];
const SCHEMES = ["light", "dark"];
const TOLERANCE = 0.51;
const SLOW = 240000;

let server;
let browser;
let session;
let controlFonts;

before(async () => {
  server = await start();
  browser = await chromium.launch();
  controlFonts = await defaultControlFonts();
  session = await register();
  await seed();
}, { timeout: SLOW });

after(async () => {
  await browser?.close();
  server?.stop();
});

// The font each control takes from the browser when no stylesheet names one.
async function defaultControlFonts() {
  const page = await browser.newPage();
  await page.setContent("<button></button><input><select></select><textarea></textarea>");
  const fonts = await page.evaluate(() =>
    Object.fromEntries([...document.body.children].map((node) => [node.localName, getComputedStyle(node).fontFamily])));
  await page.close();
  return fonts;
}

async function register() {
  const context = await browser.newContext();
  const page = await context.newPage();
  page.setDefaultTimeout(60000);
  await page.goto(`${ORIGIN}/register/`);
  const password = "correct horse battery staple";
  await page.fill("#username", `user${Date.now()}`);
  await page.fill("#password", password);
  await page.fill("#password-confirm", password);
  await page.click("button#register");
  await page.click("button.btn-confirm");
  await page.waitForURL(/\/drive\//);
  await page.locator("#cp-loading").waitFor({ state: "detached" }).catch(() => {});
  const state = await context.storageState();
  await context.close();
  return state;
}

// A folder holding a folder, and a team, for the sidebars that need them.
async function seed() {
  const { page, frame, context } = await openApp({ path: "/drive/", width: 1280, scheme: "light" });
  for (const name of ["Projects", "Planting plan"]) {
    await frame.locator("button.cp-app-drive-toolbar-new").click();
    await frame.locator(".cp-toolbar-bottom .cp-dropdown-content [role=menuitem]:visible", { hasText: "Folder" }).first().click();
    const input = frame.locator("#cp-app-drive-content input:visible");
    await input.fill(name);
    await input.press("Enter");
    await frame.locator("#cp-app-drive-content .cp-app-drive-element-folder", { hasText: name }).dblclick();
  }
  await frame.locator(treeRow("Drive")).click();
  await page.goto(`${ORIGIN}/teams/`);
  const teams = await settledFrame(page, ".cp-team-cat-create");
  await teams.locator(".cp-team-cat-create").click();
  await teams.fill("#cp-team-name", "Allotment");
  await teams.locator(".cp-team-create button").click();
  await teams.locator(TEAM).waitFor();
  await context.close();
}

const sandboxFrame = (page) => page.frames().find((frame) => frame.url().startsWith(SANDBOX_ORIGIN));

// Frames are replaced while an app loads, so each wait looks the frame up again.
async function appFrame(page, selector) {
  const deadline = Date.now() + 90000;
  for (;;) {
    const frame = sandboxFrame(page);
    if (frame && (await frame.locator(selector).first().isVisible().catch(() => false))) {
      return frame;
    }
    assert.ok(Date.now() < deadline, `${selector} did not appear in the app frame`);
    await page.waitForTimeout(250);
  }
}

// The loading screens replace the frame, so the one measured is the one that outlasts them.
async function settledFrame(page, selector) {
  for (;;) {
    const frame = await appFrame(page, selector);
    await page.waitForTimeout(2000);
    if (frame === sandboxFrame(page) && !frame.isDetached()) {
      return frame;
    }
  }
}

// A new pad opens on its creation screen; creating it shows the editor.
async function createDocument(page) {
  const frame = await appFrame(page, ".cp-creation-create button, .cp-toolbar-top");
  const create = frame.locator(".cp-creation-create button").first();
  if (await create.isVisible().catch(() => false)) {
    await create.click();
    await page.locator("body").evaluate(() => {});
    await appFrame(page, ".cp-toolbar-title");
    await page.waitForTimeout(2500);
  }
  return settledFrame(page, ".cp-toolbar-top .cp-toolbar-user-dropdown button");
}

async function openApp({ path, width, scheme, creates }) {
  const context = await browser.newContext({ viewport: { width, height: 900 }, colorScheme: scheme, storageState: session });
  const page = await context.newPage();
  page.setDefaultTimeout(60000);
  await page.goto(`${ORIGIN}${path}`);
  const frame = creates ? await createDocument(page) : await settledFrame(page, ".cp-toolbar-top .cp-toolbar-user-dropdown button");
  return { page, frame, context };
}

async function openGate({ path, width, scheme, ready }) {
  const context = await browser.newContext({ viewport: { width, height: 900 }, colorScheme: scheme });
  const page = await context.newPage();
  page.setDefaultTimeout(60000);
  await page.goto(`${ORIGIN}${path}`);
  await page.waitForSelector(ready);
  return { page, frame: page, context };
}

// Resolves a kit expression, such as "calc(var(--bar) + 1px)", to pixels in the page.
const px = (frame, expression) =>
  frame.evaluate((value) => {
    const probe = document.createElement("div");
    probe.style.cssText = `position:absolute;visibility:hidden;width:${value}`;
    document.body.append(probe);
    const width = probe.getBoundingClientRect().width;
    probe.remove();
    return width;
  }, expression);

const token = (frame, name) => frame.evaluate((key) => getComputedStyle(document.documentElement).getPropertyValue(key).trim(), name);

// The computed value of a property when it is set to a token, for comparison with an element's.
const resolved = (frame, property, expression) =>
  frame.evaluate(([name, value]) => {
    const probe = document.createElement("div");
    probe.style.cssText = "position:absolute;visibility:hidden";
    probe.style[name] = value;
    document.body.append(probe);
    const result = getComputedStyle(probe)[name];
    probe.remove();
    return result;
  }, [property, expression]);

const rect = (frame, selector) =>
  frame.locator(selector).first().evaluate((node) => {
    const { x, y, width, height } = node.getBoundingClientRect();
    return { x, y, width, height };
  });

const style = (frame, selector, property) => frame.locator(selector).first().evaluate((node, name) => getComputedStyle(node)[name], property);

function near(actual, expected, message) {
  assert.ok(Math.abs(actual - expected) <= TOLERANCE, `${message}: ${actual} is not ${expected}`);
}

async function assertToken(frame, property, selector, expression) {
  assert.equal(await style(frame, selector, property), await resolved(frame, property, expression), `${selector} ${property} is ${expression}`);
}

// A gate page's bar spans the page and holds the home link alone, in the text colour.
async function assertGateBar(frame, width, label) {
  const bar = await rect(frame, ".suite-bar");
  near(bar.height, await px(frame, "calc(var(--bar) + 1px)"), `${label} bar height`);
  near(bar.x, 0, `${label} bar starts at the page's edge`);
  near(bar.width, width, `${label} bar spans the page`);
  assert.equal(await frame.locator(".suite-bar > *").count(), 1, `${label} bar holds the home link only`);
  assert.equal(await frame.locator(".suite-bar .suite-home").count(), 1);
  await assertToken(frame, "color", ".suite-bar .suite-name", "var(--text)");
}

const TREE = "#cp-app-drive-tree";
const treeRow = (name) => `${TREE} .cp-app-drive-element-row:has(> .cp-app-drive-element:text-is("${name}"))`;
const category = (name) => `#cp-sidebarlayout-leftside .cp-sidebarlayout-category:has(> .cp-sidebarlayout-category-name:text-is("${name}"))`;
const TEAM = ".cp-team-list-team:not(.empty)";
const TOP = ".cp-toolbar-top";
const SWITCH = `${TOP} .suite-switcher`;
const ACCOUNT = `${TOP} .cp-toolbar-user-dropdown`;
const TOKENS = ["--space-1", "--space-2", "--space-3", "--text-sm", "--text-md", "--text-control", "--radius", "--mark", "--bar", "--target", "--control", "--sidebar", "--menu-width", "--gate-width"];
const COLOURS = ["--bg", "--surface", "--text", "--muted", "--border", "--accent", "--on-accent", "--focus"];

async function assertToolbar(frame) {
  for (const name of [...TOKENS, ...COLOURS]) {
    assert.notEqual(await token(frame, name), "", `${name} is declared`);
  }
  near((await rect(frame, TOP)).height, await px(frame, "calc(var(--bar) + 1px)"), "toolbar height includes its border");
  assert.equal(await style(frame, TOP, "borderBottomWidth"), "1px");
  for (const side of ["paddingLeft", "paddingRight"]) {
    near(parseFloat(await style(frame, TOP, side)), await px(frame, "var(--space-3)"), `toolbar ${side}`);
  }
  await assertToken(frame, "columnGap", TOP, "var(--space-2)");
  await assertToken(frame, "backgroundColor", TOP, "var(--surface)");
  const mark = await rect(frame, `${TOP} .suite-mark`);
  near(mark.width, await px(frame, "var(--mark)"), "mark width");
  near(mark.height, await px(frame, "var(--mark)"), "mark height");
  await assertToken(frame, "fontSize", `${TOP} .suite-name`, "var(--text-md)");
  assert.equal(await style(frame, `${TOP} .suite-name`, "fontWeight"), "700");
  await assertToken(frame, "color", `${TOP} .suite-name`, "var(--text)");
  assert.equal(await token(frame, "--radius"), "0.375rem", "the fixture theme's radius replaces the kit's");
}

async function assertSwitcher(frame, appName) {
  const button = `${SWITCH} > button`;
  assert.equal((await frame.locator(button).innerText()).trim(), appName);
  assert.equal(await frame.locator(button).getAttribute("aria-label"), `${appName}, switch app`);
  await assertToken(frame, "minHeight", button, "var(--target)");
  near((await rect(frame, button)).height, await px(frame, "var(--target)"), "switcher height");
  assert.equal(await style(frame, button, "borderTopWidth"), "1px");
  await assertToken(frame, "borderTopColor", button, "var(--border)");
  await assertToken(frame, "borderTopLeftRadius", button, "var(--radius)");
  await assertToken(frame, "color", button, "var(--text)");
  await assertToken(frame, "paddingLeft", button, "var(--space-3)");
  await assertToken(frame, "fontSize", button, "var(--text-control)");
  assert.equal(await frame.locator(`${TOP} .suite-links, ${TOP} .suite-navlink`).count(), 0, "no inline switcher links");
  await frame.locator(`${TOP} .suite-home`).focus();
  await frame.page().keyboard.press("Tab");
  assert.equal(await frame.evaluate(() => document.activeElement.className), "suite-switch", "Tab moves from the home link to the switcher");
  // The toolbar's buttons ease every property, the outline included.
  const ring = await frame.evaluate(async () => {
    await Promise.all(document.activeElement.getAnimations().map((animation) => animation.finished));
    const { outlineStyle, outlineWidth, outlineColor, outlineOffset } = getComputedStyle(document.activeElement);
    return { outlineStyle, outlineWidth, outlineColor, outlineOffset };
  });
  assert.deepEqual(ring, { outlineStyle: "solid", outlineWidth: "3px", outlineColor: await resolved(frame, "color", "var(--focus)"), outlineOffset: "2px" }, "the switcher shows the kit's focus ring");
  await frame.locator(button).click();
  const list = `${SWITCH} .cp-dropdown-content`;
  await frame.locator(list).waitFor({ state: "visible" });
  near((await rect(frame, list)).width, await px(frame, "var(--menu-width)"), "switcher panel width");
  assert.equal((await frame.locator(`${list} [aria-current="page"]`).innerText()).trim(), appName);
  assert.deepEqual(
    (await frame.locator(`${list} [role="menuitem"]`).allInnerTexts()).map((text) => text.trim()),
    ["Home", "Chat", "Docs", "Mail"],
  );
  await frame.locator(button).click();
}

async function assertTitle(frame) {
  const title = `${TOP} .cp-toolbar-title-value`;
  await assertToken(frame, "fontSize", title, "var(--text-md)");
  assert.equal(await style(frame, title, "fontWeight"), "700");
  const box = await rect(frame, title);
  const line = parseFloat(await style(frame, title, "lineHeight"));
  assert.ok(box.height < 2 * line, `the title is one line: ${box.height} against ${line}`);
  const bar = await rect(frame, TOP);
  near(box.y + box.height / 2, bar.y + (bar.height - 1) / 2, "the title sits on the bar's centre line");
  const switcher = await rect(frame, `${SWITCH} > button`);
  near((await rect(frame, `${TOP} .cp-toolbar-title`)).x, switcher.x + switcher.width + (await px(frame, "var(--space-2)")), "the title starts the app's side of the bar");
  const phone = bar.width < 480;
  near((await rect(frame, `${TOP} .suite-name`)).width > 1 ? 0 : 1, phone ? 1 : 0, "the wordmark shows except on a phone");
  if (await frame.locator(`${title}.cp-toolbar-title-editable`).count()) {
    assert.ok(box.width >= 48, `a document's title keeps room: ${box.width}`);
  }
  const spinner = `${TOP} .cp-toolbar-spinner`;
  if (await frame.locator(spinner).count()) {
    await assertToken(frame, "color", spinner, "var(--muted)");
    await assertToken(frame, "fontSize", spinner, "var(--text-sm)");
    if (await frame.locator(spinner).first().isVisible()) {
      const state = await rect(frame, spinner);
      assert.ok(state.x >= box.x + box.width - TOLERANCE, "the save state follows the title");
      assert.ok(await frame.locator(spinner).first().evaluate((node) => node.scrollWidth <= node.clientWidth + 1), "the save state is not cut");
      assert.ok(state.y < box.y + box.height && state.y + state.height > box.y, "the save state shares the title's row");
    }
  }
}

async function assertUserCluster(frame) {
  const account = `${ACCOUNT} > button`;
  const box = await rect(frame, account);
  near(box.width, await px(frame, "var(--target)"), "account width");
  near(box.height, await px(frame, "var(--target)"), "account height");
  assert.equal(await style(frame, account, "borderTopWidth"), "1px");
  await assertToken(frame, "borderTopLeftRadius", account, "var(--radius)");
  assert.equal(await style(frame, account, "textTransform"), "uppercase");
  const bell = await rect(frame, `${TOP} .cp-notifications-bell`);
  near(bell.width, await px(frame, "var(--target)"), "bell width");
  near(bell.height, await px(frame, "var(--target)"), "bell height");
  near((await rect(frame, `${TOP} .cp-notifications-bell svg`)).width, await px(frame, "calc(var(--target) / 2)"), "bell glyph");
}

async function assertUserPanel(frame) {
  await frame.locator(`${ACCOUNT} > button`).click();
  const list = `${ACCOUNT} .cp-dropdown-content`;
  await frame.locator(list).waitFor({ state: "visible" });
  const panel = await rect(frame, list);
  const bar = await rect(frame, TOP);
  const edge = await px(frame, "100vw");
  near(panel.width, await px(frame, "min(var(--menu-width), 100vw - 2 * var(--space-3))"), "panel width");
  near(panel.x + panel.width, edge - (await px(frame, "var(--space-3)")), "the panel's right edge");
  near(panel.y, bar.y + bar.height + (await px(frame, "var(--space-1)")), "the panel's top");
  await assertToken(frame, "borderTopLeftRadius", list, "var(--radius)");
  assert.equal(await style(frame, list, "borderTopWidth"), "1px");
  assert.equal(await style(frame, list, "boxShadow"), "none");
  assert.doesNotMatch(await frame.locator(list).innerText(), /CryptPad/);
  assert.equal(await frame.locator(`${list} > li:visible`).first().locator(".cp-toolbar-account").count(), 1, "the identity row comes first");
  const items = frame.locator(`${list} [role="menuitem"]`).filter({ visible: true });
  for (const item of await items.all()) {
    assert.ok((await item.boundingBox()).height >= (await px(frame, "var(--target)")) - TOLERANCE, `${await item.innerText()} is a touch target`);
    assert.equal(await item.locator("a").evaluate((node) => getComputedStyle(node).fontSize), await resolved(frame, "fontSize", "var(--text-control)"));
  }
  await frame.locator(`${ACCOUNT} > button`).click();
}

// Buttons do not inherit a font, so each control with text needs a rule that names one.
async function assertControlFonts(frame, view) {
  const unstyled = await frame.evaluate((defaults) =>
    [...document.querySelectorAll("button, input, select, textarea")]
      .filter((node) => node.checkVisibility({ visibilityProperty: true }))
      .filter((node) => !["checkbox", "radio", "range", "color", "hidden"].includes(node.type))
      .filter((node) => node.localName !== "button" || node.innerText.trim())
      .filter((node) => getComputedStyle(node).fontFamily === defaults[node.localName])
      .map((node) => `${node.localName}.${node.className} "${(node.innerText || node.placeholder || "").trim().slice(0, 40)}"`), controlFonts);
  assert.deepEqual(unstyled, [], `${view}: controls in the browser's default font`);
}

// The rule between a sidebar and its content; stacked below 600px, a sidebar has none.
// The drive's is drawn inside the tree, so that its splitter's widths are exact.
async function assertSidebarRule(frame, selector, width) {
  const inset = selector === TREE;
  if (inset) {
    assert.equal(await style(frame, selector, "borderInlineEndWidth"), "0px", `${selector}'s rule takes no width`);
  }
  if (width <= 600) {
    assert.equal(await style(frame, selector, "borderInlineEndWidth"), "0px", `${selector} is stacked without a rule`);
    assert.equal(await style(frame, selector, "boxShadow"), "none", `${selector} is stacked without a rule`);
    return;
  }
  if (inset) {
    await assertToken(frame, "boxShadow", selector, "inset -1px 0 0 0 var(--border)");
    return;
  }
  assert.equal(await style(frame, selector, "borderInlineEndWidth"), "1px", `${selector} has a rule`);
  assert.equal(await style(frame, selector, "borderInlineEndStyle"), "solid");
  await assertToken(frame, "borderInlineEndColor", selector, "var(--border)");
}

async function assertToolbarButtons(frame) {
  const button = ".cp-toolbar-bottom button:visible";
  assert.ok(await frame.locator(button).count(), "the toolbar has buttons");
  for (const node of await frame.locator(button).all()) {
    assert.equal(await node.evaluate((el) => getComputedStyle(el).textTransform), "none");
    assert.equal(await node.evaluate((el) => getComputedStyle(el).fontSize), await resolved(frame, "fontSize", "var(--text-control)"));
    assert.equal(await node.evaluate((el) => getComputedStyle(el).borderTopLeftRadius), await resolved(frame, "borderTopLeftRadius", "var(--radius)"));
  }
}

// Reduced motion and CryptPad's easing leave a computed style at its start until the next frames.
const settle = (frame) => frame.evaluate(async () => {
  await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)));
  await Promise.all(document.getAnimations().filter((animation) => animation.effect.getTiming().iterations !== Infinity).map((animation) => animation.finished));
});

async function assertNavBox(frame, selector) {
  await assertToken(frame, "borderTopLeftRadius", selector, "var(--radius)");
  await assertToken(frame, "borderTopRightRadius", selector, "var(--radius)");
  await assertToken(frame, "paddingLeft", selector, "var(--space-2)");
  await assertToken(frame, "paddingRight", selector, "var(--space-2)");
  await assertToken(frame, "columnGap", selector, "var(--space-2)");
  await assertToken(frame, "marginBottom", selector, "var(--space-1)");
  assert.equal(await style(frame, selector, "boxShadow"), "none", `${selector} casts no shadow`);
  const { height } = await rect(frame, selector);
  assert.ok(height >= (await px(frame, "var(--target)")) - TOLERANCE, `${selector} is a target tall, not ${height}`);
}

async function assertNavRow(frame, selector, current) {
  await settle(frame);
  await assertToken(frame, "backgroundColor", selector, current ? "var(--nav-current)" : "transparent");
  await assertToken(frame, "color", selector, current ? "var(--nav-current-text)" : "var(--text)");
  assert.equal(await style(frame, selector, "fontWeight"), current ? "600" : "400", `${selector} weight`);
  await assertToken(frame, "fontSize", selector, "var(--text-control)");
  await assertNavBox(frame, selector);
  const icon = `${selector} > svg`;
  if (await frame.locator(icon).count()) {
    await assertToken(frame, "color", icon, "var(--muted)");
  }
}

async function assertHover(frame, selector) {
  await frame.locator(selector).first().hover();
  await settle(frame);
  await assertToken(frame, "backgroundColor", selector, "var(--nav-hover)");
}

// A key press first, so that the browser draws the focus it is then given.
async function assertRing(frame, selector) {
  await frame.page().keyboard.press("Shift");
  await frame.locator(selector).first().focus();
  await settle(frame);
  assert.equal(await style(frame, selector, "outlineStyle"), "solid", `${selector} shows a ring`);
  assert.equal(await style(frame, selector, "outlineWidth"), "3px");
  assert.equal(await style(frame, selector, "outlineOffset"), "-3px");
  await assertToken(frame, "outlineColor", selector, "var(--focus)");
}

async function assertSidebarRows(frame, current, other) {
  await frame.page().mouse.move(0, 0);
  await assertNavRow(frame, current, true);
  await assertNavRow(frame, other, false);
  await assertHover(frame, other);
  await frame.locator(current).first().hover();
  await assertNavRow(frame, current, true);
  await assertRing(frame, other);
  await frame.page().mouse.move(0, 0);
}

// The WCAG ratio of two CSS colours, painted to read them in any notation.
const contrast = (frame, a, b) =>
  frame.evaluate((colours) => {
    const context = Object.assign(document.createElement("canvas"), { width: 1, height: 1 }).getContext("2d");
    const [light, dark] = colours.map((colour) => {
      context.fillStyle = colour;
      context.fillRect(0, 0, 1, 1);
      const [r, g, b] = [...context.getImageData(0, 0, 1, 1).data].map((value) => value / 255)
        .map((value) => (value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4));
      return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    }).sort((x, y) => y - x);
    return (light + 0.05) / (dark + 0.05);
  }, [a, b]);

async function expand(frame, name) {
  const toggle = frame.locator(`${treeRow(name)} > .cp-app-drive-icon-expcol`);
  if ((await toggle.getAttribute("aria-expanded")) === "false") {
    await toggle.click();
  }
}

// The sidebar runs from the top bar to the foot of the window.
async function assertMeetsBar(frame, sidebar, height) {
  const bar = await rect(frame, TOP);
  const box = await rect(frame, sidebar);
  near(box.y, bar.y + bar.height, `${sidebar} starts at the top bar`);
  near(box.y + box.height, height, `${sidebar} reaches the foot`);
  return box;
}

async function assertSecondRow(frame, row = ".cp-toolbar-bottom") {
  const tree = await assertMeetsBar(frame, TREE, 900);
  const box = await rect(frame, row);
  near(box.x, tree.x + tree.width, `${row} starts where the tree ends`);
  const content = await rect(frame, "#cp-app-drive-content-container");
  near(content.x, tree.x + tree.width, "the content starts where the tree ends");
  assert.ok(content.y >= box.y + box.height - TOLERANCE, `the content is below ${row}`);
}

async function assertNoOverflow(frame) {
  const row = await rect(frame, ".cp-toolbar-bottom");
  for (const button of await frame.locator(".cp-toolbar-bottom button:visible").all()) {
    const box = await button.evaluate((node) => node.getBoundingClientRect().toJSON());
    assert.ok(box.x >= row.x - TOLERANCE && box.right <= row.x + row.width + TOLERANCE, `a toolbar button leaves the row: ${box.x} to ${box.right}`);
  }
}

async function assertStacked(frame, sidebar, width) {
  const row = await rect(frame, ".cp-toolbar-bottom");
  near(row.x, 0, "the second row starts at the edge");
  near(row.width, width, "the second row spans a phone");
  const box = await rect(frame, sidebar);
  near(box.width, width, `${sidebar} spans a phone`);
  assert.ok(box.y >= row.y + row.height - TOLERANCE, `${sidebar} is stacked below the second row`);
}

// A team view without a drive keeps CryptPad's layout: the sidebar below the toolbar, the page beside it.
async function assertTeamPage(frame) {
  await settle(frame);
  const toolbar = await rect(frame, "#cp-toolbar");
  const side = await rect(frame, "#cp-sidebarlayout-leftside");
  const view = await rect(frame, "#cp-sidebarlayout-rightside");
  near(side.y, toolbar.y + toolbar.height, "the sidebar starts below the toolbar");
  near(side.y + side.height, 900, "the sidebar reaches the foot");
  near(view.x, side.x + side.width, "the page is beside the sidebar");
  near(view.y, side.y, "the page starts with the sidebar");
}

async function dragSplitter(frame, distance) {
  const box = await frame.locator(".cp-splitter").boundingBox();
  const mouse = frame.page().mouse;
  await mouse.move(box.x + box.width / 2, box.y + box.height / 2);
  await mouse.down();
  await mouse.move(box.x + box.width / 2 + distance, box.y + box.height / 2, { steps: 5 });
  await mouse.up();
}

for (const width of WIDTHS) {
  for (const scheme of SCHEMES) {
    describe(`${width}px ${scheme}`, () => {
      const pages = {};

      before(async () => {
        pages.drive = await openApp({ path: "/drive/", width, scheme });
        pages.kanban = await openApp({ path: "/kanban/", width, scheme, creates: true });
        pages.pad = await openApp({ path: "/pad/", width, scheme, creates: true });
        pages.settings = await openApp({ path: "/settings/", width, scheme });
      }, { timeout: SLOW });

      after(async () => {
        for (const opened of Object.values(pages)) {
          await opened.context.close();
        }
      });

      for (const name of ["drive", "kanban", "pad"]) {
        test(`${name}: the toolbar matches the kit`, { timeout: SLOW }, async () => {
          const { frame } = pages[name];
          await assertToolbar(frame);
          await assertTitle(frame);
          await assertUserCluster(frame);
          await assertToolbarButtons(frame);
        });

        test(`${name}: the switcher is one menu button`, { timeout: SLOW }, async () => {
          await assertSwitcher(pages[name].frame, "Docs");
        });

        test(`${name}: the user panel follows the kit`, { timeout: SLOW }, async () => {
          await assertUserPanel(pages[name].frame);
        });
      }

      test("the drive's tree and backgrounds follow the kit", { timeout: SLOW }, async () => {
        const { frame } = pages.drive;
        const tree = await rect(frame, "#cp-app-drive-tree");
        if (width > 600) {
          near(tree.width, await px(frame, "var(--sidebar)"), "tree width");
        } else {
          near(tree.width, (await rect(frame, "#cp-app-drive-content-container, #cp-app-drive-container")).width, "tree is full width");
        }
        await assertToken(frame, "backgroundColor", "body", "var(--bg)");
      });

      for (const [name, sidebar] of [["drive", "#cp-app-drive-tree"], ["settings", "#cp-sidebarlayout-leftside"]]) {
        test(`${name}: the sidebar is ruled off`, { timeout: SLOW }, async () => {
          await assertSidebarRule(pages[name].frame, sidebar, width);
        });
      }

      for (const name of ["drive", "settings"]) {
        test(`${name}: controls and menus use a named font`, { timeout: SLOW }, async () => {
          const { frame } = pages[name];
          await assertControlFonts(frame, name);
          for (const menu of [SWITCH, ACCOUNT]) {
            await frame.locator(`${menu} > button`).click();
            await frame.locator(`${menu} .cp-dropdown-content`).waitFor({ state: "visible" });
            await assertControlFonts(frame, `${name} ${menu}`);
            const font = await style(frame, "body", "fontFamily");
            for (const link of await frame.locator(`${menu} [role=menuitem] > a:visible`).all()) {
              assert.equal(await link.evaluate((el) => getComputedStyle(el).fontFamily), font, `${name} ${menu}: item font`);
            }
            assert.ok(await frame.locator(`${menu} [role=menuitem] > a:visible`).count(), `${menu} has items`);
            await frame.locator(`${menu} > button`).click();
          }
        });
      }

      test("the sidebar row colours are mixed from the theme", { timeout: SLOW }, async () => {
        const { frame } = pages.drive;
        for (const [name, mix] of [
          ["--nav-hover", "color-mix(in srgb, var(--text) 7%, transparent)"],
          ["--nav-current", "color-mix(in srgb, var(--accent) 14%, var(--bg))"],
          ["--nav-current-text", "color-mix(in srgb, var(--accent) 80%, var(--text))"],
        ]) {
          assert.notEqual(await token(frame, name), "", `${name} is declared`);
          assert.equal(await resolved(frame, "backgroundColor", `var(${name})`), await resolved(frame, "backgroundColor", mix), name);
        }
      });

      test("drive: the tree's rows are the kit's, on no cards", { timeout: SLOW }, async () => {
        const { frame } = pages.drive;
        await frame.locator(treeRow("Drive")).click();
        await assertSidebarRows(frame, treeRow("Drive"), treeRow("Recent"));
        for (const group of ["ul.cp-app-drive-tree-category", "ul.cp-app-drive-tree-docs"]) {
          await assertToken(frame, "backgroundColor", `${TREE} ${group}`, "transparent");
          assert.equal(await style(frame, `${TREE} ${group}`, "boxShadow"), "none", `${group} casts no shadow`);
        }
        const icons = [];
        for (const name of ["Recent", "Drive", "Trash"]) {
          icons.push((await rect(frame, `${treeRow(name)} > svg`)).x);
        }
        near(icons[1], icons[0], "the root's icon aligns with the other rows'");
        near(icons[2], icons[0], "the icons align");
        const expander = await style(frame, `${treeRow("Drive")} > .cp-app-drive-icon-expcol`, "color");
        const ratio = await contrast(frame, expander, await resolved(frame, "backgroundColor", "var(--nav-current)"));
        assert.ok(ratio >= 3, `the expander on the current row is ${ratio.toFixed(2)}:1`);
      });

      test("drive: a selected subfolder is the current row", { timeout: SLOW }, async () => {
        const { frame } = pages.drive;
        await expand(frame, "Drive");
        await expand(frame, "Projects");
        await frame.locator(treeRow("Planting plan")).click();
        await assertNavRow(frame, treeRow("Planting plan"), true);
        await assertNavRow(frame, treeRow("Projects"), false);
        const [parent, child] = [await rect(frame, treeRow("Projects")), await rect(frame, treeRow("Planting plan"))];
        assert.ok(child.x > parent.x, "a child is indented");
        const toggle = await rect(frame, `${treeRow("Projects")} > .cp-app-drive-icon-expcol`);
        const tree = await rect(frame, TREE);
        assert.ok(toggle.x >= tree.x && toggle.x + toggle.width <= (await rect(frame, `${treeRow("Projects")} > svg`)).x + TOLERANCE, "the expander precedes its icon");
        near(toggle.y + toggle.height / 2, parent.y + parent.height / 2, "the expander sits on its row's centre line");
        await frame.locator(treeRow("Drive")).click();
      });

      for (const [path, current, other] of [["settings", "Account", "Profile"], ["notifications", "All", "History"], ["teams", "Teams", "New"]]) {
        test(`${path}: the categories are the kit's rows`, { timeout: SLOW }, async () => {
          const { frame, context } = await openApp({ path: `/${path}/`, width, scheme });
          await assertSidebarRows(frame, category(current), category(other));
          await context.close();
        });
      }

      test("team chat: the switcher names the app at this path", { timeout: SLOW }, async () => {
        const { frame, context } = await openApp({ path: "/teams/", width, scheme });
        await assertSwitcher(frame, "Chat");
        await context.close();
      });

      test("a team's narrow sidebar and drive use the kit's rows", { timeout: SLOW }, async () => {
        const { page, frame, context } = await openApp({ path: "/teams/", width, scheme });
        await frame.locator(TEAM).click();
        const team = await settledFrame(page, treeRow("Drive"));
        await page.mouse.move(width - 1, 899);
        await assertNavRow(team, category("Drive"), true);
        await assertNavRow(team, category("Members"), false);
        const row = await rect(team, category("Members"));
        const side = await rect(team, "#cp-sidebarlayout-leftside");
        assert.ok(row.x >= side.x && row.x + row.width <= side.x + side.width, "a narrow row stays in its sidebar");
        assert.ok(row.width >= (await px(team, "var(--target)")) - TOLERANCE, `a narrow row is a target wide, not ${row.width}`);
        await assertSidebarRows(team, treeRow("Drive"), treeRow("Recent"));
        await context.close();
      });

      test("a calendar's row takes the sidebar row's box and hover", { timeout: SLOW }, async () => {
        const { frame, context } = await openApp({ path: "/calendar/", width, scheme });
        const entry = ".cp-calendar-entry:not(.cp-ghost)";
        if (!(await frame.locator(entry).isVisible())) {
          await frame.locator(".cp-toolbar-bottom button:visible").first().click();
        }
        await assertNavBox(frame, entry);
        await assertHover(frame, entry);
        await context.close();
      });

      test("drive: the sidebar meets the top bar", { timeout: SLOW }, async () => {
        const { frame, page, context } = await openApp({ path: "/drive/", width, scheme });
        if (width <= 600) {
          await assertStacked(frame, TREE, width);
          await context.close();
          return;
        }
        await assertSecondRow(frame);
        const before = (await rect(frame, TREE)).width;
        await dragSplitter(frame, 80);
        near((await rect(frame, TREE)).width, before + 80, "the splitter resizes the tree");
        await assertSecondRow(frame);
        await page.setViewportSize({ width: 601, height: 900 });
        await settle(frame);
        await assertSecondRow(frame);
        await assertNoOverflow(frame);
        await page.setViewportSize({ width, height: 900 });
        await frame.locator(".cp-toolbar-bottom .cp-toolbar-history-button, .cp-toolbar-bottom button:has-text('History')").first().click();
        await frame.locator(".cp-toolbar-history").waitFor({ state: "visible" });
        await assertSecondRow(frame, ".cp-toolbar-history");
        await context.close();
      });

      test("a team's drive: the sidebars meet the top bar", { timeout: SLOW }, async () => {
        const { page, frame, context } = await openApp({ path: "/teams/", width, scheme });
        await frame.locator(TEAM).click();
        const team = await settledFrame(page, treeRow("Drive"));
        const side = "#cp-sidebarlayout-leftside";
        // A narrow sidebar widens under the pointer.
        const away = async () => {
          await page.mouse.move(page.viewportSize().width - 1, 899);
          await settle(team);
        };
        await away();
        if (width <= 600) {
          await assertStacked(team, side, width);
          await context.close();
          return;
        }
        const assertLayout = async () => {
          const narrow = await assertMeetsBar(team, side, 900);
          near((await rect(team, TREE)).x, narrow.x + narrow.width, "the tree follows the narrow sidebar");
          await assertSecondRow(team);
        };
        await assertLayout();
        const before = (await rect(team, TREE)).width;
        await dragSplitter(team, 80);
        await away();
        near((await rect(team, TREE)).width, before + 80, "the splitter resizes the tree");
        await assertLayout();
        await page.setViewportSize({ width: 601, height: 900 });
        await away();
        await assertLayout();
        await assertNoOverflow(team);
        await page.setViewportSize({ width, height: 900 });
        await team.locator(category("Members")).click();
        await away();
        await assertTeamPage(team);
        await team.locator(category("Drive")).click();
        await away();
        await assertLayout();
        await team.locator(category("Back to teams")).click();
        await team.locator(TEAM).waitFor();
        await away();
        await assertTeamPage(team);
        await context.close();
      });

      test("drive: a restricted folder's row stays muted", { timeout: SLOW }, async () => {
        const { frame } = pages.drive;
        const row = frame.locator(treeRow("Trash"));
        // The class CryptPad gives a shared folder the account can no longer open.
        await row.evaluate((node) => node.classList.add("cp-app-drive-element-restricted"));
        await frame.page().mouse.move(0, 0);
        await settle(frame);
        await assertToken(frame, "color", treeRow("Trash"), "var(--muted)");
        assert.notEqual(await resolved(frame, "color", "var(--muted)"), await resolved(frame, "color", "var(--text)"));
        await row.evaluate((node) => node.classList.remove("cp-app-drive-element-restricted"));
      });

      for (const name of ["drive", "settings"]) {
        test(`${name}: the storage bar's fill stands out from its track`, { timeout: SLOW }, async () => {
          const { frame } = pages[name];
          const fill = frame.locator(".cp-limit-bar .cp-limit-usage").first();
          await fill.waitFor({ state: "attached" });
          const track = await style(frame, ".cp-limit-bar", "backgroundColor");
          for (const state of ["warning", "above", "normal"]) {
            const colour = await fill.evaluate((node, name) => {
              node.className = `cp-limit-usage cp-limit-usage-${name}`;
              return getComputedStyle(node).backgroundColor;
            }, state);
            const ratio = await contrast(frame, colour, track);
            assert.ok(ratio >= 3, `${state}: ${colour} on ${track} is ${ratio.toFixed(2)}:1`);
          }
        });
      }

      test("settings: stacked categories keep the room below them", { timeout: SLOW }, async () => {
        assert.equal(await style(pages.settings.frame, "#cp-sidebarlayout-leftside", "paddingBottom"), width <= 600 ? "20px" : "0px");
      });

      test("settings: the sidebar meets the top bar", { timeout: SLOW }, async () => {
        if (width <= 600) return;
        await assertMeetsBar(pages.settings.frame, "#cp-sidebarlayout-leftside", 900);
      });

      test("the 404 page is a gate page", { timeout: SLOW }, async () => {
        const { frame, context } = await openGate({ path: "/nope/missing/", width, scheme, ready: ".gate" });
        await assertGateBar(frame, width, "404");
        await assertToken(frame, "backgroundColor", "body", "var(--bg)");
        await assertToken(frame, "backgroundColor", ".gate", "var(--surface)");
        near((await rect(frame, ".gate")).width, Math.min(await px(frame, "var(--gate-width)"), width - 2 * (await px(frame, "var(--space-3)"))), "card width");
        await context.close();
      });

      test("the sign-in and information pages are gate pages", { timeout: SLOW }, async () => {
        for (const [path, ready] of [["/login/", "button.login"], ["/index.html", ".suite-bar"]]) {
          const { frame, context } = await openGate({ path, width, scheme, ready });
          await assertGateBar(frame, width, path);
          if (path === "/login/") {
            near((await rect(frame, "#cp-main > .cp-container")).width, Math.min(await px(frame, "var(--gate-width)"), width - 2 * (await px(frame, "var(--space-3)"))), "card width");
            const submit = "button.login";
            assert.equal(await style(frame, submit, "textTransform"), "none");
            await assertToken(frame, "fontSize", submit, "var(--text-control)");
            await assertToken(frame, "borderTopLeftRadius", submit, "var(--radius)");
          }
          await context.close();
        }
      });
    });
  }
}

// Loads each screen of the sample app in a headless browser and runs axe-core
// against it, in light and dark themes. Fails when any WCAG 2 A or AA rule is
// broken (UI-04).
//
//   cd examples/host_app && mix run priv/repo/a11y_seed.exs && mix phx.server &
//   cd scripts/a11y && npm install && npx playwright install chromium
//   BASE_URL=http://localhost:4000 npm run check
import { chromium } from "playwright";
import AxeBuilder from "@axe-core/playwright";

const base = process.env.BASE_URL ?? "http://localhost:4000";
const email = process.env.A11Y_EMAIL ?? "a11y@example.com";
const password = process.env.A11Y_PASSWORD ?? "a-long-valid-password";

const publicPages = ["/", "/users/log-in", "/users/register", "/users/reset-password"];
const signedInPages = [
  "/users/settings",
  "/users/sessions",
  "/workspaces",
  "/workspaces/new",
  "/w/a11y",
  "/w/a11y/members",
  "/w/a11y/invitations",
  "/w/a11y/roles",
  "/w/a11y/apps",
  "/w/a11y/settings",
  "/w/a11y/audit",
  "/w/a11y/webhooks",
  "/w/a11y/api-keys",
  "/w/a11y/audit?action=member.removed",
  "/w/a11y/members?role[]=viewer&page=2",
  "/w/a11y/invitations?status[]=pending",
  "/w/a11y/roles?permission[]=invoice:read",
  "/w/a11y/departments",
  "/w/a11y/departments?status=archived",
  "/w/a11y/departments/reporting",
  "/w/a11y/departments/new",
  "/w/a11y/apps?status[]=off",
  "/w/a11y/domains",
  "/w/a11y/custom-domains",
  "/users/settings/api-tokens",
  "/users/settings/passkeys",
  "/users/sessions?device[]=other",
  "/users/confirm-identity",
  "/users/notifications",
  "/users/settings/notifications",
  "/admin/features",
  "/admin/workspaces",
];
const languages = ["en-IN", "hi-IN"];
const themes = ["light", "dark"];

// On a phone no page may scroll sideways: a wide table scrolls inside its card,
// and nothing hidden may stick out beyond it.
async function noSideways(page, label) {
  for (const path of [
    "/w/a11y/members",
    "/w/a11y/invitations",
    "/w/a11y/roles",
    "/w/a11y/departments",
    "/w/a11y/departments/reporting",
    "/w/a11y/audit",
    "/w/a11y/domains",
    "/w/a11y/custom-domains",
    "/users/sessions",
    "/users/settings/api-tokens",
    "/admin/users",
    "/admin/workspaces",
  ]) {
    await page.goto(base + path, { waitUntil: "networkidle" });
    const extra = await page.evaluate(
      () => document.documentElement.scrollWidth - window.innerWidth,
    );
    if (extra > 1) {
      failures++;
      console.error(`✗ ${label} phone: ${path} scrolls sideways by ${extra}px`);
    }
  }
}

const browser = await chromium.launch();
let failures = 0;

async function check(page, path, label, prepare) {
  await page.goto(base + path, { waitUntil: "networkidle" });
  if (prepare) await prepare(page);
  const { violations } = await new AxeBuilder({ page })
    .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"])
    .analyze();

  if (violations.length === 0) {
    console.log(`ok    ${label} ${path}`);
    return;
  }
  failures += violations.length;
  console.log(`FAIL  ${label} ${path}`);
  for (const v of violations) {
    console.log(`        ${v.id} (${v.impact}): ${v.help}`);
    for (const node of v.nodes.slice(0, 3)) console.log(`          ${node.target.join(" ")}`);
  }
}

// The collapsed rail, by keyboard only: focus opens a group's flyout, its links can be
// reached, and Escape hides it and returns focus to the group's button (WCAG 1.4.13).
async function keyboardFlyout(page, label) {
  const name = `${label} keyboard: collapsed flyout`;
  await page.goto(base + "/w/a11y/members", { waitUntil: "networkidle" });
  await page.mouse.move(700, 600);
  const flyoutShown = () =>
    page.evaluate(() => {
      const g = document.querySelector('#sidenav [data-group] [role="group"]');
      return g.offsetParent !== null;
    });
  const focusedInFlyout = () =>
    page.evaluate(() => !!document.activeElement.closest('#sidenav [role="group"]'));
  const focusedOnGroupButton = () =>
    page.evaluate(() => document.activeElement.matches("#sidenav [data-group] > button"));

  await page.locator("#sidenav [data-group] > button").first().focus();
  const problems = [];
  if (!(await flyoutShown())) problems.push("focus does not open the flyout");
  await page.keyboard.press("Tab");
  if (!(await focusedInFlyout())) problems.push("Tab does not reach a flyout link");
  await page.keyboard.press("Escape");
  if (await flyoutShown()) problems.push("Escape does not hide the flyout");
  if (!(await focusedOnGroupButton())) problems.push("Escape did not return focus to the group button");

  if (problems.length === 0) return console.log(`ok    ${name}`);
  failures += problems.length;
  console.log(`FAIL  ${name}`);
  for (const p of problems) console.log(`        ${p}`);
}

for (const locale of languages) {
  for (const theme of themes) {
    const context = await browser.newContext({ locale, colorScheme: theme });
    const page = await context.newPage();
    const label = `[${locale} ${theme}]`;

    for (const path of publicPages) await check(page, path, label);

    // Wait for LiveView to connect, or the form is reset under the typing.
    await page.goto(base + "/users/log-in", { waitUntil: "networkidle" });
    await page.fill('#login_form_password input[name="user[email]"]', email);
    await page.fill('#login_form_password input[name="user[password]"]', password);
    await Promise.all([page.waitForURL((url) => !url.pathname.startsWith("/users/log-in")), page.click("#login_form_password button")]);

    for (const path of signedInPages) await check(page, path, label);

    // One department's pages: the link is read from the list, since the id is not fixed.
    await page.goto(base + "/w/a11y/departments", { waitUntil: "networkidle" });
    const department = await page
      .locator("#departments a[href*='/departments/']")
      .first()
      .getAttribute("href");
    await check(page, department, label);
    await check(page, `${department}?sub=1`, label);
    await check(page, `${department}/roles`, label);
    await check(page, `${department}/edit`, label);

    // Parts of a page that only exist once something is opened.
    const open = (name) => async (p) => {
      await p.getByRole("button", { name }).first().click();
      await p.waitForTimeout(350);
    };
    await check(page, "/w/a11y/members", `${label} filter drawer`, open("Filters"));
    await check(page, "/w/a11y/audit", `${label} audit filters (combobox)`, async (p) => {
      await open("Filters")(p);
      await p.locator("#audit_actor").first().click({ trial: true }).catch(() => {});
    });
    await check(page, "/w/a11y/invitations", `${label} invite drawer`, open("Invite people"));
    await check(page, "/w/a11y/roles", `${label} role filters`, open("Filters"));
    await check(page, "/w/a11y/departments", `${label} collapsed department`, async (p) => {
      await p.getByRole("button", { name: /^Collapse/ }).first().click();
      await p.waitForTimeout(250);
    });
    await check(page, "/w/a11y/departments/reporting", `${label} opened reporting branch`, async (p) => {
      await p.getByRole("button", { name: /^Show the reports of|^Mostrar|^.* के अधीनस्थ दिखाएँ/ }).first().click();
      await p.waitForTimeout(250);
    });
    await check(page, "/w/a11y/members", `${label} manager drawer`, async (p) => {
      await p.locator('[id^="change_manager_"]').first().click();
      await p.waitForTimeout(350);
    });
    await check(page, "/w/a11y/domains", `${label} claim-domain drawer`, async (p) => {
      await p.locator("#claim_domain_button").click();
      await p.waitForTimeout(350);
    });
    await check(page, "/users/settings/api-tokens", `${label} create-token drawer`, async (p) => {
      // Tokens are off in some setups; then there is no button to open.
      if (await p.locator("#create_token_button").count()) {
        await p.locator("#create_token_button").click();
        await p.waitForTimeout(350);
      }
    });
    await check(page, "/w/a11y/members", `${label} edit-roles drawer`, async (p) => {
      await p.locator('[id^="member_actions_"] button', { hasText: "Change roles" }).first().click();
      await p.waitForTimeout(350);
    });

    // The collapsed rail with a group flyout, and the phone layout with the menu and a row menu.
    await page.addInitScript(() => localStorage.setItem("dwarpal:sidebar", "collapsed"));
    await check(page, "/w/a11y/members", `${label} collapsed sidebar flyout`, async (p) => {
      await p.locator("#sidenav [data-group] > button").first().hover();
      await p.waitForTimeout(250);
    });
    await keyboardFlyout(page, label);
    await page.setViewportSize({ width: 390, height: 800 });
    await noSideways(page, label);
    await check(page, "/w/a11y/members", `${label} phone`, async () => {});
    await check(page, "/w/a11y/departments", `${label} phone department row menu`, async (p) => {
      await p.getByRole("button", { name: /^Actions for/ }).first().click();
      await p.waitForTimeout(250);
    });
    await check(page, "/w/a11y/members", `${label} phone row menu`, async (p) => {
      await p.getByRole("button", { name: /^Actions for/ }).first().click();
      await p.waitForTimeout(250);
    });
    await check(page, "/w/a11y", `${label} phone nav menu`, async (p) => {
      await p.getByRole("button", { name: "Open menu" }).first().click();
      await p.waitForTimeout(350);
    });
    await context.close();
  }
}

await browser.close();

if (failures > 0) {
  console.error(`\n${failures} accessibility violation(s).`);
  process.exit(1);
}
console.log("\nNo accessibility violations.");

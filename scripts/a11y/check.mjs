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
];
const languages = ["en-IN", "hi-IN"];
const themes = ["light", "dark"];

const browser = await chromium.launch();
let failures = 0;

async function check(page, path, label) {
  await page.goto(base + path, { waitUntil: "networkidle" });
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

for (const locale of languages) {
  for (const theme of themes) {
    const context = await browser.newContext({ locale, colorScheme: theme });
    const page = await context.newPage();
    const label = `[${locale} ${theme}]`;

    for (const path of publicPages) await check(page, path, label);

    await page.goto(base + "/users/log-in");
    await page.fill('#login_form_password input[name="user[email]"]', email);
    await page.fill('#login_form_password input[name="user[password]"]', password);
    await Promise.all([page.waitForURL((url) => !url.pathname.startsWith("/users/log-in")), page.click("#login_form_password button")]);

    for (const path of signedInPages) await check(page, path, label);
    await context.close();
  }
}

await browser.close();

if (failures > 0) {
  console.error(`\n${failures} accessibility violation(s).`);
  process.exit(1);
}
console.log("\nNo accessibility violations.");

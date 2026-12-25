// Engine for bin/shots (see its header for usage).
import { createRequire } from "node:module";
import { mkdirSync } from "node:fs";
import { resolve, join } from "node:path";

const [pwDir, ...argv] = process.argv.slice(2);
const { chromium } = createRequire(import.meta.url)(pwDir);

const opts = { base: process.env.SHOTS_BASE || "http://localhost:3000", out: process.cwd(), name: "", state: "", cookies: [], waitFor: "", full: false, only: "", settle: 4000 };
const targets = [];
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  const next = () => argv[++i];
  if (a === "--base") opts.base = next().replace(/\/$/, "");
  else if (a === "--out") opts.out = next();
  else if (a === "--name") opts.name = next();
  else if (a === "--state") opts.state = next();
  else if (a === "--cookie") opts.cookies.push(next());
  else if (a === "--wait-for") opts.waitFor = next();
  else if (a === "--full") opts.full = true;
  else if (a === "--settle") opts.settle = Number(next());
  else if (a === "--only") opts.only = next();
  else if (a.startsWith("--")) { console.error(`shots: unknown option ${a}`); process.exit(2); }
  else targets.push(a);
}
if (!targets.length) { console.error("usage: shots <url-or-path>... [--base URL] [--out DIR] (see `shots --help`)"); process.exit(2); }
mkdirSync(opts.out, { recursive: true });

const devices = [
  { key: "desktop", viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 },
  { key: "phone", viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true,
    userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1" },
].filter((d) => !opts.only || d.key === opts.only);

const slug = (t) => t.replace(/^https?:\/\/[^/]+/, "").replace(/[^a-z0-9]+/gi, "-").replace(/^-|-$/g, "") || "home";
// The Playwright found may expect a different chromium build than the one cached here; fall back to
// whichever headless shell is in ~/.cache/ms-playwright instead of downloading one.
import { readdirSync, existsSync } from "node:fs";
import { homedir } from "node:os";
let executablePath;
if (!existsSync(chromium.executablePath())) {
  const cache = join(homedir(), ".cache/ms-playwright");
  const shell = readdirSync(cache).filter((d) => d.startsWith("chromium_headless_shell-")).sort().pop();
  if (shell) executablePath = join(cache, shell, "chrome-headless-shell-linux64/chrome-headless-shell");
}
const browser = await chromium.launch({ args: ["--no-sandbox"], ...(executablePath ? { executablePath } : {}) });
let failed = 0;
// Warm each page once first: a cold Vite dev server compiling for 8 parallel loads times them all out.
{
  const ctx = await browser.newContext();
  const page = await ctx.newPage();
  for (const t of targets) {
    const url = /^https?:/.test(t) ? t : opts.base + (t.startsWith("/") ? t : `/${t}`);
    await page.goto(url, { waitUntil: "load", timeout: 180_000 }).catch(() => {});
  }
  await ctx.close();
}
try {
  const jobs = [];
  for (const t of targets) {
    const url = /^https?:/.test(t) ? t : opts.base + (t.startsWith("/") ? t : `/${t}`);
    const prefix = (targets.length > 1 || !opts.name) ? `${opts.name ? opts.name + "-" : ""}${slug(t)}` : opts.name;
    for (const d of devices) for (const scheme of ["light", "dark"]) {
      jobs.push((async () => {
        const { key, ...ctxOpts } = d;
        const ctx = await browser.newContext({ ...ctxOpts, colorScheme: scheme, ...(opts.state ? { storageState: opts.state } : {}) });
        if (opts.cookies.length) {
          await ctx.addCookies(opts.cookies.map((c) => {
            const eq = c.indexOf("=");
            return { name: c.slice(0, eq), value: c.slice(eq + 1), url: new URL(url).origin };
          }));
        }
        const page = await ctx.newPage();
        const file = resolve(join(opts.out, `${prefix}-${key}-${scheme}.png`));
        try {
          const res = await page.goto(url, { waitUntil: "load", timeout: 90_000 });
          if (opts.waitFor) await page.locator(opts.waitFor).first().waitFor({ state: "visible", timeout: 60_000 });
          else await page.waitForLoadState("networkidle", { timeout: 20_000 }).catch(() => {});
          await page.waitForTimeout(opts.settle);
          await page.screenshot({ path: file, fullPage: opts.full });
          console.log(`${file}  (${res ? res.status() : "?"} ${page.url()})`);
        } catch (e) {
          failed++;
          console.error(`FAILED ${url} ${key} ${scheme}: ${e.message.split("\n")[0]}`);
        } finally {
          await ctx.close();
        }
      })());
    }
  }
  await Promise.all(jobs);
} finally {
  await browser.close();
}
process.exit(failed ? 1 : 0);

// The rig's configuration, read from one place: medium-sync.config.json next to
// these scripts, or the file named by MEDIUM_SYNC_CONFIG. Everything specific to
// your blog and your Medium publication lives in that file, so the scripts
// themselves carry no site-specific values. config.example.json lists every key.
//
//   node config.mjs           print the resolved configuration
//   node config.mjs --check   exit non-zero unless the configuration is usable
import { existsSync, readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { RIG } from "./rig-paths.mjs";

export const DEFAULTS = {
  postPath: "/blog/{slug}",
  titleSuffix: "",
  contactEmail: null,
  skipLines: [],
  cardAspect: 1.905,
  cdpPort: 9251,
  postsFile: "posts.json",
};
export const REQUIRED = ["blogOrigin", "publicationName", "publicationSlug"];

// Same syntax the installer greps SKILL.md for. A value still shaped like this
// was copied from config.example.json and never filled in.
const PLACEHOLDER_RE = /\{\{[A-Z][A-Z_]*\}\}/;

export const configPath = () =>
  process.env.MEDIUM_SYNC_CONFIG ? resolve(process.env.MEDIUM_SYNC_CONFIG) : resolve(RIG, "medium-sync.config.json");

// Defaults merged with the file. A missing file is not an error here, so the
// scripts that only need the browser (drive, delete-drafts) run without one;
// need() is what fails, loudly, when a script asks for a key nobody set.
export function config() {
  const file = configPath();
  let fromFile = {};
  if (existsSync(file)) {
    try {
      fromFile = JSON.parse(readFileSync(file, "utf8"));
    } catch (e) {
      throw new Error(`${file} is not valid JSON: ${e.message}`);
    }
  }
  return { ...DEFAULTS, ...fromFile };
}

export function need(key) {
  const value = config()[key];
  if (value === undefined || value === null || value === "") {
    throw new Error(`"${key}" is not set in ${configPath()}. Copy config.example.json there and fill it in.`);
  }
  if (typeof value === "string" && PLACEHOLDER_RE.test(value)) {
    throw new Error(`"${key}" in ${configPath()} is still a placeholder (${value}).`);
  }
  return value;
}

export const cdpUrl = () => `http://127.0.0.1:${config().cdpPort}`;

// The canonical URL of a post on the blog, which is what Medium imports from.
export const postUrl = (slug) =>
  need("blogOrigin").replace(/\/+$/, "") + need("postPath").replace("{slug}", slug);

const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

// The suffix the site template appends to <title>, which the importer keeps.
// Medium stores a non-breaking space where the site had a plain one, so a
// literal match never fires; every space in the suffix matches any whitespace.
export function titleSuffixRe() {
  const suffix = config().titleSuffix;
  if (!suffix || PLACEHOLDER_RE.test(suffix)) return null;
  return new RegExp(suffix.split(/\s+/).map(escapeRe).join("\\s+") + "$");
}

// True once the editor URL has flipped to a story inside the publication.
export const inPublicationRe = () => new RegExp(`/${escapeRe(need("publicationSlug"))}/`);

// The slug -> story registry. Resolved relative to the config file, so pointing
// postsFile at an absolute path keeps it in a repo of your choosing.
export function postsPath() {
  return resolve(dirname(configPath()), config().postsFile);
}
export function posts() {
  const file = postsPath();
  if (!existsSync(file)) {
    throw new Error(`No post registry at ${file}. Start one from posts.example.json.`);
  }
  return JSON.parse(readFileSync(file, "utf8"));
}

// Every problem with the configuration, so --check can report them all at once.
export function problems() {
  const out = [];
  if (!existsSync(configPath())) return [`No config file at ${configPath()}.`];
  let c;
  try {
    c = config();
  } catch (e) {
    return [e.message];
  }
  for (const key of REQUIRED) {
    try {
      need(key);
    } catch (e) {
      out.push(e.message);
    }
  }
  for (const [key, value] of Object.entries(c)) {
    if (!REQUIRED.includes(key) && typeof value === "string" && PLACEHOLDER_RE.test(value)) {
      out.push(`"${key}" is still a placeholder (${value}). Set it, or set it to "" if it does not apply.`);
    }
  }
  if (c.blogOrigin && !PLACEHOLDER_RE.test(c.blogOrigin)) {
    try {
      new URL(c.blogOrigin);
    } catch {
      out.push(`"blogOrigin" is not a URL (${c.blogOrigin}).`);
    }
  }
  if (!String(c.postPath).includes("{slug}")) out.push(`"postPath" must contain {slug} (${c.postPath}).`);
  if (!Number.isInteger(c.cdpPort)) out.push(`"cdpPort" must be an integer (${c.cdpPort}).`);
  if (!(c.cardAspect > 0)) out.push(`"cardAspect" must be a positive number (${c.cardAspect}).`);
  if (!Array.isArray(c.skipLines)) out.push(`"skipLines" must be an array of regular expressions.`);
  else {
    for (const s of c.skipLines) {
      try {
        new RegExp(s);
      } catch {
        out.push(`"skipLines" entry is not a valid regular expression: ${s}`);
      }
    }
  }
  return out;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  if (process.argv.includes("--check")) {
    const found = problems();
    if (found.length) {
      for (const p of found) console.error(p);
      process.exit(1);
    }
    console.log(`ok ${configPath()}`);
  } else {
    console.log(JSON.stringify({ file: configPath(), ...config(), postsFile: postsPath() }, null, 2));
  }
}

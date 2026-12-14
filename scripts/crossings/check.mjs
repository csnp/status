#!/usr/bin/env node
// Crossings check.
//
// Rule: no CSNP service reads another service's database, and every exchange between two services
// is a crossing that is written down in crossings.json at the repository root. This script fails
// the build when the code names a sibling that the file does not declare.
//
//   node scripts/crossings/check.mjs              check; exit 1 on any failure
//   node scripts/crossings/check.mjs --discover   list every hit, declared or not (to write the file from)
//   node scripts/crossings/check.mjs --self-test  run the built-in cases against the matcher
//   node scripts/crossings/check.mjs --root DIR   read another checkout (to list a sibling's hits
//                                                 before its own copy of this script lands)
//
// It fails when:
//   1. crossings.json is missing, is missing a field, or an "aggregate" entry has no floor.
//   2. A tracked file names a host on one of CSNP's domains, a deployment name on the hosting
//      provider's domain, or a Supabase project, that is not this repository's own and that no entry
//      declares. A request path on a sibling host
//      (/api/, /rest/, /functions/, /auth/, /graphql/, /storage/) needs a "calls" entry with that
//      host and route, or a "serves" entry that lists that address in "returnsTo". A sibling host
//      without such a path (a link in page copy, an allowed origin) passes when the host is in
//      "links", in "otherHosts", in a "calls" entry, or in a "serves" entry's "callers". A wildcard
//      ("*.csnp.org") or a suffix (".csnp.org", as in an allowed-origin test or a cookie's Domain)
//      is a name of its own, "*.csnp.org", and is declared the same way.
//   3. A tracked file names a setting that carries a sibling service's prefix and that no entry
//      lists in "secretSetting", "hostSetting" or "settings".
//   4. A tracked file names a Supabase address or key under a general name that no entry lists,
//      and either the repository declares no Supabase project of its own (so the setting can only
//      hold a sibling's), or the name carries a prefix that is not a framework's (SUPABASE_URL and
//      VITE_SUPABASE_URL pass in a repository with its own project; OTHER_SUPABASE_URL does not).
//
// What it reads: the files `git ls-files` lists, except the ones named under SKIPPED below. A file
// whose name starts or ends with ".env" is left out in the pathspec itself, so the script does not
// open it.
//
// Its limits: it reads text. A name put together from parts when the code runs is not seen, and
// neither is a host written as a regular expression (csnp\.org). Reading the setting names on each
// deployment is a separate check that this script does not do. A file over 1,500,000 bytes, a file
// that is not text and a symbolic link are not read; the check prints how many there are and names
// the first of them. A source file (by its extension) counts as text even when it holds a NUL byte.
//
// The file, camelCase keys:
//   schemaVersion  1
//   repository     "csnp/<name>"
//   about          (optional) one or two sentences on what the file is, for a reader who opens it first
//   own            { hosts: [], supabaseProjects: [], settingPrefixes: [] }  what is this repository's own;
//                  own.settings (optional) lists single setting names of its own that rule 3 or 4
//                  would otherwise ask about
//   serves         what this repository's deployment answers to a sibling
//   calls          what it asks of a sibling
//   links          hosts of sibling sites whose public pages this repository links to, or checks are
//                  up (hosts only, no data moves)
//   otherHosts     names that take part in no crossing: a mail domain, a retired name, a made-up name
//                  in a test, an entry in an allow-list that nothing uses. Each needs a reason:
//                  [{ host, why }]
//   notSettings    names that carry a sibling's prefix and are not settings: [{ name, why }]
//   gaps           known shortfalls that belong to no single entry (a list of sentences)
// Each "serves" and "calls" entry:
//   id                  "<owner>.<name>.v<N>", for example "cyberscore.exampleCounts.v1"
//   route, version      the route as the owner serves it, and its version (a whole number)
//   class               publicData | aggregate | ownData | command
//   purpose             why the exchange exists
//   consentOrNotice     whose consent or which notice covers it
//   readers             who may read what crosses (a list)
//   receiverKeeps       how long the receiver keeps what it gets
//   secretSetting       the NAME of the setting that holds its one secret, never the value; null only
//                       for publicData, or with a "secretNote" that says why there is none
//   ownerLogsEveryCall  true or false
//   aggregate only:     floor (a whole number, 1 or more), method, asOf
//   calls only:         host, or hostSetting (the name of the setting that holds the sibling's address);
//                       supabaseProject when the sibling is reached through its Supabase project
//   optional:           settings (more setting names), callers (serves: sibling hosts that call it),
//                       returnsTo (serves: "host/path" addresses on a sibling that the owner sends the
//                       browser back to, for example after sign-in), gaps (known shortfalls, shown in
//                       the estate list), retired (a note)

import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, lstatSync, readFileSync } from "node:fs";
import { dirname, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

// The domains CSNP runs services on. A host under one of them that is not this repository's own
// is a sibling.
export const CSNP_DOMAINS = ["csnp.org", "cyberscore.org", "cybersecuritynp.org"];

// Deployments also answer on names under the hosting provider's domain (some-name.vercel.app,
// for example). Such a name that is not this repository's own must be declared too.
export const HOSTING_DOMAINS = ["vercel.app"];

// Prefixes of setting names that belong to a service. A repository lists its own in
// own.settingPrefixes; any other one found in its files must be declared.
export const SERVICE_SETTING_PREFIXES = ["CYBERSCORE", "CYPRES", "PORTAL", "MARKETING"];

// SHA-256 of the five Supabase project references the CSNP organization held on 2026-12-14. Each
// run of 20 lowercase letters in the text is hashed and looked up here, so a bare reference to one
// of the five is caught wherever it stands, and no plain list of the organization's projects sits
// in this file. A project made later is not known here until its hash is added.
export const CSNP_PROJECT_HASHES = new Set([
  "288a2ba82ce2463869400c1d3d72d00c98a7a377d2f206fcc74be5e2a6a41ad6",
  "30c6ff3db1cafddf0308734a2f1f4cfe87258ba9f0ee1d1f8a2c48dbfa6fdf2f",
  "4cbbeb3d5a84009b5f8399a669495cd3062df5635b37d2bff951e2e121c7ef5c",
  "90acc9d1f4d621d695ea1fb987e1815bfef8b165dcfd70a40177b3844e3347e1",
  "b1bd87526be949e480c53cff2eb51cdb4a8d370f573b8f088b6cffa234192ca7",
]);

// A path under one of these on a sibling host is a request, not a link.
export const REQUEST_PATHS = ["/api/", "/rest/", "/functions/", "/auth/", "/graphql/", "/storage/"];

export const CLASSES = ["publicData", "aggregate", "ownData", "command"];

// A file whose name starts or ends with ".env" does not reach the script: it is excluded where the
// files are listed.
export const LS_FILES_ARGS = [
  "ls-files", "-z", "--", ".",
  ":(exclude,glob)**/.env*", ":(exclude,glob).env*", ":(exclude,glob)**/*.env", ":(exclude,glob)*.env",
];

// Documentation and planning folders at the top of the repository, the declaration at the root, lock
// files, and files that are not text. A folder of the same name deeper in the tree is read, and so
// is a file named crossings.json anywhere but the root.
const TOP_FOLDERS = ["docs", "todo", "notes"];
const DECLARATION = "crossings.json";
export const SKIPPED = {
  folders: TOP_FOLDERS.map((name) => `${name}/`),
  files: ["package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lockb"],
  extensions: [
    ".md", ".png", ".jpg", ".jpeg", ".gif", ".webp", ".avif", ".ico", ".svg", ".pdf", ".woff", ".woff2",
    ".ttf", ".otf", ".eot", ".mp3", ".mp4", ".webm", ".zip", ".gz", ".map", ".snap", ".pkpass",
  ],
};

// This script's own file is skipped too, wherever a repository keeps it: it holds the made-up hosts
// of its self-test. Its path from the repository root, for example scripts/crossings/check.mjs.
const SELF = fileURLToPath(import.meta.url);
const HOME = resolve(dirname(SELF), "..", "..");
export const SELF_PATH = relative(HOME, SELF).split(sep).join("/");

const MAX_BYTES = 1_500_000;
const NAME = /^[A-Z][A-Z0-9_]*$/;
const ID = /^[a-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)+\.v[0-9]+$/;

const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const domainAlt = CSNP_DOMAINS.map(escapeRe).join("|");
const hostingAlt = HOSTING_DOMAINS.map(escapeRe).join("|");
// What may not follow a host: more of a label, or a dot and another label (csnp.org.example.com).
const HOST_END = "(?![A-Za-z0-9-]|\\.[A-Za-z0-9])";

// A host under a CSNP domain, or a deployment name under the hosting domain, with the path that
// follows it when there is one. The lookbehind keeps email addresses (name@csnp.org) and longer
// names (notcsnp.org) out.
const HOST_RE = new RegExp(
  `(?<![A-Za-z0-9.@_-])((?:[a-z0-9-]+\\.)*(?:${domainAlt})|(?:[a-z0-9-]+\\.)+(?:${hostingAlt}))${HOST_END}` +
    `(\\/[^\\s"'\`)<>\\\\,;]*)?`,
  "gi",
);
const WILDCARD_RE = new RegExp(`\\*\\.(${domainAlt}|${hostingAlt})${HOST_END}`, "gi");
// The same wildcard written as a suffix: ".csnp.org" in an allowed-origin test or a cookie's Domain.
// The lookbehind leaves a full host (portal.csnp.org) and the starred form to the two patterns above.
const SUFFIX_RE = new RegExp(`(?<![A-Za-z0-9.@_*-])\\.(${domainAlt}|${hostingAlt})${HOST_END}`, "gi");
const SUPABASE_HOST_RE = /(?<![A-Za-z0-9.-])([a-z0-9]{20})\.supabase\.(?:co|in)(?![A-Za-z0-9-])/g;
const SUPABASE_REF_RE = /(?:--project-ref[= ]|project_id\s*=\s*"|\/projects\/|\bsb-)([a-z]{20})(?![a-z0-9])/g;
const REF_TOKEN_RE = /(?<![A-Za-z0-9])[a-z]{20}(?![A-Za-z0-9])/g;
const sha256 = (s) => createHash("sha256").update(s).digest("hex");
const SETTING_RE = new RegExp(`\\b((${SERVICE_SETTING_PREFIXES.join("|")})_[A-Z0-9_]+)\\b`, "g");
// A Supabase address or key under a general name, with or without a framework's prefix.
const SUPABASE_SETTING_NAMES = [
  "URL", "ANON_KEY", "PUBLISHABLE_KEY", "SERVICE_ROLE_KEY", "SECRET_KEY", "ACCESS_TOKEN", "JWT_SECRET", "DB_URL", "KEY",
];
// Prefixes a framework puts before a setting it lets the browser read. A general Supabase name with
// only such a prefix is taken as the repository's own project, when it has one.
export const FRAMEWORK_PREFIXES = ["VITE_", "NEXT_PUBLIC_", "PUBLIC_", "EXPO_PUBLIC_", "NUXT_PUBLIC_"];
const SUPABASE_SETTING_RE = new RegExp(
  `\\b((?:[A-Z][A-Z0-9]*_)*SUPABASE_(?:${SUPABASE_SETTING_NAMES.join("|")}))\\b`,
  "g",
);

/** Every hit on one line of text. Pure: no file access, no declaration. */
export function hitsInLine(line, projectHashes = CSNP_PROJECT_HASHES) {
  const hits = [];
  for (const m of line.matchAll(HOST_RE)) {
    hits.push({ kind: "host", host: m[1].toLowerCase(), path: m[2] ?? "" });
  }
  for (const m of [...line.matchAll(WILDCARD_RE), ...line.matchAll(SUFFIX_RE)]) {
    hits.push({ kind: "host", host: `*.${m[1].toLowerCase()}`, path: "" });
  }
  const refs = new Set();
  for (const m of line.matchAll(SUPABASE_HOST_RE)) refs.add(m[1]);
  for (const m of line.matchAll(SUPABASE_REF_RE)) refs.add(m[1]);
  for (const m of line.matchAll(REF_TOKEN_RE)) if (projectHashes.has(sha256(m[0]))) refs.add(m[0]);
  for (const ref of refs) hits.push({ kind: "supabase", ref });
  for (const m of line.matchAll(SETTING_RE)) hits.push({ kind: "setting", name: m[1], prefix: m[2] });
  for (const m of line.matchAll(SUPABASE_SETTING_RE)) {
    const before = m[1].slice(0, m[1].indexOf("SUPABASE_"));
    hits.push({ kind: "supabaseSetting", name: m[1], general: before === "" || FRAMEWORK_PREFIXES.includes(before) });
  }
  return hits;
}

const isRequestPath = (path) => REQUEST_PATHS.some((p) => path.startsWith(p));
// A path is under a declared route when it is that route, or goes on with a deeper segment, a query,
// a fragment or a placeholder. A longer name (/api/health-records under /api/health) is another route.
const under = (path, route) => path === route || (path.startsWith(route) && "/?#&$".includes(path[route.length]));
const routePath = (route) => {
  const at = String(route).indexOf("/");
  return at === -1 ? "" : String(route).slice(at).split(/[\s?#]/)[0];
};
// A declaration with a field of the wrong kind is reported by validate(); nothing here may throw on it.
const arr = (v) => (Array.isArray(v) ? v : []);
const isEntry = (e) => e !== null && typeof e === "object";

/** What the declaration allows, as sets the judge can ask. */
export function declared(doc) {
  const own = isEntry(doc.own) ? doc.own : {};
  const lower = (list) => new Set(arr(list).map((s) => String(s).toLowerCase()));
  const serves = arr(doc.serves).filter(isEntry);
  const calls = arr(doc.calls).filter(isEntry);
  const settings = new Set();
  for (const e of [...serves, ...calls]) {
    for (const n of [e.secretSetting, e.hostSetting, ...arr(e.settings)]) if (n) settings.add(n);
  }
  for (const n of arr(doc.notSettings)) if (n?.name) settings.add(n.name);
  for (const n of arr(own.settings)) settings.add(n);
  const passHosts = lower(doc.links);
  for (const o of arr(doc.otherHosts)) if (o?.host) passHosts.add(String(o.host).toLowerCase());
  const returns = [];
  for (const e of serves) for (const r of arr(e.returnsTo)) returns.push(String(r).toLowerCase());
  for (const e of calls) if (e.host) passHosts.add(String(e.host).toLowerCase());
  for (const e of serves) for (const h of arr(e.callers)) passHosts.add(String(h).toLowerCase());
  const supabase = new Set();
  for (const e of calls) {
    if (e.supabaseProject) supabase.add(e.supabaseProject);
    const m = /^([a-z0-9]{20})\.supabase\./.exec(String(e.host ?? ""));
    if (m) supabase.add(m[1]);
  }
  return {
    ownHosts: lower(own.hosts),
    ownSupabase: new Set(arr(own.supabaseProjects)),
    ownPrefixes: new Set(arr(own.settingPrefixes)),
    settings,
    passHosts,
    returns,
    supabase,
    calls: calls.map((e) => ({ host: String(e.host ?? "").toLowerCase(), path: routePath(e.route) })),
  };
}

/** null when the hit is this repository's own or declared; otherwise what is wrong and how to fix it. */
export function judge(hit, d) {
  if (hit.kind === "host") {
    if (d.ownHosts.has(hit.host)) return null;
    if (isRequestPath(hit.path)) {
      const ok = d.calls.some((c) => c.host === hit.host && c.path && under(hit.path, c.path));
      if (ok) return null;
      const address = `${hit.host}${hit.path}`.toLowerCase();
      if (d.returns.some((r) => under(address, r))) return null;
      return {
        what: `a request path on the sibling host ${hit.host} (${hit.path}) that no entry declares`,
        fix:
          `add a "calls" entry to crossings.json with host "${hit.host}" and that route; if this repository ` +
          `sends the browser back there, add the address to that "serves" entry's "returnsTo"; or remove the call`,
      };
    }
    if (d.passHosts.has(hit.host)) return null;
    return {
      what: `the sibling host ${hit.host}, which crossings.json does not declare`,
      fix:
        `if pages only link to it, add "${hit.host}" to "links"; if code calls it, add a "calls" entry; if it ` +
        `calls this repository, add it to that "serves" entry's "callers"; if it takes part in no crossing, add ` +
        `it to "otherHosts" with a reason`,
    };
  }
  if (hit.kind === "supabase") {
    if (d.ownSupabase.has(hit.ref) || d.supabase.has(hit.ref)) return null;
    return {
      what: "a Supabase project that is not this repository's own and that no \"calls\" entry declares",
      fix:
        "list it under own.supabaseProjects if it is this repository's own; otherwise add a \"calls\" entry " +
        'with "supabaseProject", or remove the use',
    };
  }
  if (hit.kind === "supabaseSetting") {
    if ((d.ownSupabase.size > 0 && hit.general) || d.settings.has(hit.name)) return null;
    return {
      what:
        d.ownSupabase.size > 0
          ? `the name ${hit.name}, which holds a Supabase address or key under a prefix that is not a framework's`
          : `the name ${hit.name}, which holds a Supabase address or key, in a repository that declares no ` +
            `Supabase project of its own`,
      fix:
        `list it as the "hostSetting" or "secretSetting", or in the "settings", of the "calls" entry it serves; ` +
        `under "notSettings" with a reason if it is not a setting; under own.settings if it holds this ` +
        `repository's own project; or list this repository's own project under own.supabaseProjects`,
    };
  }
  if (d.ownPrefixes.has(hit.prefix) || d.settings.has(hit.name)) return null;
  return {
    what: `the name ${hit.name}, which carries another service's prefix and is declared nowhere`,
    fix:
      `list it in the "settings" or "secretSetting" of the entry it belongs to, or under "notSettings" with a ` +
      `reason if it is not a setting`,
  };
}

/** Problems in the declaration itself. An empty list means the file is well formed. */
export function validate(doc) {
  const errors = [];
  const say = (where, msg) => errors.push(`${where}: ${msg}`);
  const text = (v) => typeof v === "string" && v.trim().length > 0;
  const list = (v) => Array.isArray(v);
  if (doc === null || typeof doc !== "object" || list(doc)) return ["crossings.json: not an object"];
  if (doc.schemaVersion !== 1) say("schemaVersion", "must be 1");
  if (!text(doc.repository) || !/^csnp\/[A-Za-z0-9._-]+$/.test(doc.repository)) say("repository", 'must be "csnp/<name>"');
  const own = doc.own;
  if (own === null || typeof own !== "object") say("own", "is missing");
  else {
    for (const k of ["hosts", "supabaseProjects", "settingPrefixes"]) {
      if (!list(own[k]) || !own[k].every(text)) say(`own.${k}`, "must be a list of names (it may be empty)");
    }
    if (own.settings !== undefined && (!list(own.settings) || !own.settings.every((n) => text(n) && NAME.test(n)))) {
      say("own.settings", "must be a list of setting NAMES");
    }
  }
  for (const k of ["serves", "calls"]) if (!list(doc[k])) say(k, "must be a list (it may be empty)");
  if (doc.links !== undefined && (!list(doc.links) || !doc.links.every(text))) say("links", "must be a list of hosts");
  for (const k of ["notSettings", "otherHosts"]) {
    if (doc[k] !== undefined && !list(doc[k])) say(k, "must be a list");
  }
  for (const n of arr(doc.notSettings)) {
    if (!text(n?.name) || !text(n?.why)) say("notSettings", "each item needs a name and a why");
  }
  for (const o of arr(doc.otherHosts)) {
    if (!text(o?.host) || !text(o?.why)) say("otherHosts", "each item needs a host and a why");
  }
  if (doc.gaps !== undefined && (!list(doc.gaps) || !doc.gaps.every(text))) say("gaps", "must be a list of sentences");
  const seen = new Set();
  for (const side of ["serves", "calls"]) {
    (list(doc[side]) ? doc[side] : []).forEach((e, i) => {
      const where = `${side}[${i}]${text(e?.id) ? ` ${e.id}` : ""}`;
      if (e === null || typeof e !== "object") return say(where, "not an object");
      if (!text(e.id) || !ID.test(e.id)) say(where, 'id must look like "<owner>.<name>.v<N>"');
      else if (seen.has(`${side}:${e.id}`)) say(where, "the id is used twice");
      else seen.add(`${side}:${e.id}`);
      for (const k of ["route", "purpose", "consentOrNotice", "receiverKeeps"]) {
        if (!text(e[k])) say(where, `${k} is missing`);
      }
      if (!Number.isInteger(e.version) || e.version < 1) say(where, "version must be a whole number, 1 or more");
      if (!CLASSES.includes(e.class)) say(where, `class must be one of ${CLASSES.join(", ")}`);
      if (!list(e.readers) || e.readers.length === 0 || !e.readers.every(text)) say(where, "readers must name at least one reader");
      if (typeof e.ownerLogsEveryCall !== "boolean") say(where, "ownerLogsEveryCall must be true or false");
      if (!("secretSetting" in e)) say(where, "secretSetting is missing (the setting's name, or null)");
      else if (e.secretSetting === null) {
        if (e.class !== "publicData" && !text(e.secretNote)) say(where, "secretSetting is null: say why in secretNote");
      } else if (!text(e.secretSetting) || !NAME.test(e.secretSetting)) {
        say(where, "secretSetting must be the NAME of a setting (capitals, digits, underscores), never a value");
      }
      for (const n of [e.hostSetting, ...(list(e.settings) ? e.settings : [])]) {
        if (n !== undefined && (!text(n) || !NAME.test(n))) {
          say(where, "hostSetting and settings hold NAMES of settings, never values");
        }
      }
      if (e.settings !== undefined && !list(e.settings)) say(where, "settings must be a list");
      if (e.gaps !== undefined && (!list(e.gaps) || !e.gaps.every(text))) say(where, "gaps must be a list of sentences");
      if (e.class === "aggregate") {
        if (!Number.isInteger(e.floor) || e.floor < 1) say(where, "an aggregate needs a floor (a whole number, 1 or more)");
        if (!text(e.method)) say(where, "an aggregate needs a method");
        if (!text(e.asOf)) say(where, "an aggregate needs asOf");
      }
      if (side === "calls" && !text(e.host) && !text(e.hostSetting)) {
        say(where, "a call needs host, or hostSetting (the name of the setting that holds the sibling's address)");
      }
      if (side === "serves" && e.callers !== undefined && (!list(e.callers) || !e.callers.every(text))) {
        say(where, "callers must be a list of hosts");
      }
      if (e.returnsTo !== undefined) {
        const ok = side === "serves" && list(e.returnsTo) && e.returnsTo.every((r) => text(r) && r.includes("/"));
        if (!ok) say(where, 'returnsTo belongs on a "serves" entry and lists "host/path" addresses');
      }
    });
  }
  return errors;
}

const extOf = (file) => {
  const base = file.slice(file.lastIndexOf("/") + 1);
  const dot = base.lastIndexOf(".");
  return dot === -1 ? "" : base.slice(dot).toLowerCase();
};
// Source files are read even when they hold a NUL byte (a test of how code treats one, for example),
// so a NUL byte cannot hide a file from the check. Any other file with a NUL byte in its first 8000
// bytes is taken as not text.
const SOURCE_EXTENSIONS = [
  ".ts", ".tsx", ".mts", ".cts", ".js", ".jsx", ".mjs", ".cjs", ".json", ".yml", ".yaml", ".toml", ".sql",
  ".sh", ".py", ".astro", ".html", ".css", ".txt", ".vue", ".svelte", ".go", ".rb", ".xml", ".csv",
];
export const isText = (file, buf) => SOURCE_EXTENSIONS.includes(extOf(file)) || !buf.subarray(0, 8000).includes(0);

const skipped = (file) => {
  const base = file.slice(file.lastIndexOf("/") + 1);
  const ext = extOf(file);
  return (
    file === SELF_PATH ||
    file === DECLARATION ||
    SKIPPED.folders.some((f) => file.startsWith(f)) ||
    SKIPPED.files.includes(base) ||
    SKIPPED.extensions.includes(ext)
  );
};

function scan(root) {
  const out = execFileSync("git", LS_FILES_ARGS, { cwd: root, maxBuffer: 256 * 1024 * 1024 });
  const files = out.toString("utf8").split("\0").filter(Boolean);
  const found = [];
  const unread = []; // listed, not skipped by name, and still not read
  let read = 0;
  for (const file of files) {
    if (skipped(file)) continue;
    let buf;
    try {
      const at = resolve(root, file);
      // A link is not followed: its target is read under its own name when it is tracked, and a
      // link could point at a file the pathspec leaves out.
      if (lstatSync(at).isSymbolicLink()) {
        unread.push(`${file} (a link)`);
        continue;
      }
      buf = readFileSync(at);
    } catch {
      continue; // listed and gone (a deleted file not yet staged)
    }
    if (buf.length > MAX_BYTES) {
      unread.push(`${file} (over ${MAX_BYTES} bytes)`);
      continue;
    }
    if (!isText(file, buf)) {
      unread.push(`${file} (not text)`);
      continue;
    }
    read += 1;
    buf.toString("utf8").split("\n").forEach((line, i) => {
      for (const hit of hitsInLine(line)) found.push({ ...hit, file, line: i + 1 });
    });
  }
  return { found, read, listed: files.length, unread };
}

const label = (h) => (h.kind === "host" ? `${h.host}${h.path}` : h.kind === "supabase" ? "a Supabase project" : h.name);
const groupKey = (h) => {
  if (h.kind === "host") return `${h.host}${isRequestPath(h.path) ? h.path : ""}`;
  return h.kind === "supabase" ? h.ref : h.name;
};

function selfTest() {
  const doc = {
    schemaVersion: 1,
    repository: "csnp/example",
    own: { hosts: ["portal.csnp.org"], supabaseProjects: ["aaaaaaaaaaaaaaaaaaaa"], settingPrefixes: ["PORTAL"] },
    serves: [
      {
        id: "example.signIn.v1", route: "GET /auth/v1/authorize", version: 1, class: "ownData", purpose: "p",
        consentOrNotice: "c", readers: ["r"], receiverKeeps: "k", secretSetting: null, secretNote: "n",
        ownerLogsEveryCall: true, callers: ["studio.csnp.org"], returnsTo: ["studio.csnp.org/auth/callback"],
      },
    ],
    otherHosts: [{ host: "cybersecuritynp.org", why: "a mail domain" }],
    calls: [
      {
        id: "cyberscore.exampleCounts.v1", route: "POST /api/internal/example-counts", version: 1,
        class: "aggregate", purpose: "p", consentOrNotice: "c", readers: ["r"], receiverKeeps: "k",
        secretSetting: "CYBERSCORE_EXAMPLE_SECRET", ownerLogsEveryCall: true, floor: 10, method: "m",
        asOf: "measuredAt", host: "www.cyberscore.org",
      },
    ],
    links: ["csnp.org"],
  };
  const badIn = (line, declaration) => hitsInLine(line).filter((h) => judge(h, declared(declaration)) !== null).length;
  const bad = (line) => badIn(line, doc);
  const noProject = { ...doc, own: { ...doc.own, supabaseProjects: [] } };
  const declaredSetting = { ...noProject, calls: [{ ...doc.calls[0], hostSetting: "PUBLIC_SUPABASE_URL" }] };
  const known = new Set([sha256("abcdefghijklmnopqrst")]);
  const ownSetting = { ...doc, own: { ...doc.own, settings: ["LOCAL_SUPABASE_URL"] } };
  const withCall = (change) => validate({ ...doc, calls: [{ ...doc.calls[0], ...change }] }).length;
  const cases = [
    ["a declared call passes", bad('fetch("https://www.cyberscore.org/api/internal/example-counts")'), 0],
    ["an undeclared route on a declared host fails", bad('fetch("https://www.cyberscore.org/api/internal/other")'), 1],
    ["a longer route name on a declared host fails", bad('fetch("https://www.cyberscore.org/api/internal/example-counts-all")'), 1],
    ["a declared route with a query passes", bad('fetch("https://www.cyberscore.org/api/internal/example-counts?since=1")'), 0],
    ["a declared route with a deeper segment passes", bad('fetch("https://www.cyberscore.org/api/internal/example-counts/2026")'), 0],
    ["an undeclared sibling host fails", bad('const u = "https://sibling.csnp.org/case/1";'), 1],
    ["a linked host passes", bad('<a href="https://csnp.org/about">'), 0],
    ["a request path on a linked host fails", bad('fetch("https://csnp.org/api/subscribe")'), 1],
    ["this repository's own host passes", bad('"https://portal.csnp.org/api/x"'), 0],
    ["an email address is not a host", bad("mailto:info@csnp.org and someone@cybersecuritynp.org"), 0],
    ["a longer name is not a CSNP host", bad("https://notcsnp.org/api/x and https://sibling.csnp.org.example.com/"), 0],
    ["a host at the end of a sentence is still a host", bad("See sibling.csnp.org."), 1],
    ["a sibling's deployment name needs declaring", bad('"destination": "https://sibling-app.vercel.app/api/unsubscribe"'), 1],
    ["a general Supabase setting passes where the repository has its own project", bad("env.PUBLIC_SUPABASE_URL"), 0],
    ["a Supabase setting under another prefix fails even there", bad("env.SECOND_SUPABASE_SERVICE_ROLE_KEY"), 1],
    ["a setting listed under own.settings passes", badIn("env.LOCAL_SUPABASE_URL", ownSetting), 0],
    ["a general Supabase setting fails where it has none", badIn("env.PUBLIC_SUPABASE_URL", noProject), 1],
    ["a declared general Supabase setting passes where it has none", badIn("env.PUBLIC_SUPABASE_URL", declaredSetting), 0],
    ["a wildcard host needs declaring", bad("connect-src https://*.cyberscore.org"), 1],
    ["a wildcard is counted once", hitsInLine("connect-src https://*.cyberscore.org").length, 1],
    ["a suffix in an allowed-origin test needs declaring", bad("origin.endsWith('.cyberscore.org')"), 1],
    ["a cookie on a parent domain needs declaring", bad("Set-Cookie: sid=1; Domain=.csnp.org; Path=/"), 1],
    ["a declared suffix passes", badIn("origin.endsWith('.csnp.org')", { ...doc, otherHosts: [{ host: "*.csnp.org", why: "w" }] }), 0],
    ["a full host is not also counted as a suffix", hitsInLine('"https://sibling.csnp.org"').length, 1],
    ["a host listed in otherHosts passes", bad("where domain = 'cybersecuritynp.org'"), 0],
    ["a request path on a host in otherHosts fails", bad('fetch("https://cybersecuritynp.org/api/x")'), 1],
    ["a caller's host passes", bad('"https://studio.csnp.org"'), 0],
    ["a declared return address passes", bad('"https://studio.csnp.org/auth/callback"'), 0],
    ["another request path on a caller's host fails", bad('"https://studio.csnp.org/auth/other"'), 1],
    ["a longer return address fails", bad('"https://studio.csnp.org/auth/callback-other"'), 1],
    ["a return address with a query passes", bad('"https://studio.csnp.org/auth/callback?code=1"'), 0],
    ["this repository's own Supabase project passes", bad("https://aaaaaaaaaaaaaaaaaaaa.supabase.co/rest/v1/"), 0],
    ["another Supabase project fails", bad("https://bbbbbbbbbbbbbbbbbbbb.supabase.co/rest/v1/"), 1],
    ["another project's reference in a command fails", bad("supabase link --project-ref bbbbbbbbbbbbbbbbbbbb"), 1],
    ["a bare reference of a known project is found", hitsInLine("const ref = 'abcdefghijklmnopqrst';", known).length, 1],
    ["a bare run of 20 letters that is no known project is not", hitsInLine("const word = 'abcdefghijklmnopqrsu';", known).length, 0],
    ["the list of known projects holds five hashes", CSNP_PROJECT_HASHES.size, 5],
    ["a declared sibling setting passes", bad("process.env.CYBERSCORE_EXAMPLE_SECRET"), 0],
    ["an undeclared sibling setting fails", bad('Deno.env.get("CYPRES_EXAMPLE_KEY")'), 1],
    ["this repository's own prefix passes", bad("process.env.PORTAL_EXAMPLE_NAME"), 0],
    ["the example declaration is well formed", validate(doc).length, 0],
    ["an aggregate without a floor is refused", withCall({ floor: undefined }), 1],
    ["a missing purpose is refused", withCall({ purpose: "" }), 1],
    ["a secret value in place of a name is refused", withCall({ secretSetting: "whsec_abc123" }), 1],
    ["a call with no host is refused", withCall({ host: undefined }), 1],
    ["returnsTo on a call is refused", withCall({ returnsTo: ["a.csnp.org/auth/x"] }), 1],
    ["an otherHosts item with no reason is refused", validate({ ...doc, otherHosts: [{ host: "x.csnp.org" }] }).length, 1],
    ["a declaration with fields of the wrong kind is reported, not thrown", (() => {
      const broken = { schemaVersion: 1, repository: "csnp/example", own: "x", serves: 5, calls: "y", links: 7, otherHosts: 3, notSettings: {} };
      try {
        declared(broken);
        return validate(broken).length > 0 ? 1 : 0;
      } catch {
        return -1;
      }
    })(), 1],
    ["this script's own file is skipped by its path", skipped(SELF_PATH) ? 1 : 0, 1],
    ["a file of the same name in another folder is read", skipped("src/crossings/check.mjs") ? 1 : 0, 0],
    ["a source file with a NUL byte is still read", isText("test/x.test.ts", Buffer.from([97, 0, 98])) ? 1 : 0, 1],
    ["a file of another kind with a NUL byte is not", isText("assets/picture", Buffer.from([97, 0, 98])) ? 1 : 0, 0],
    ["the declaration at the root is skipped", skipped("crossings.json") ? 1 : 0, 1],
    ["a file named crossings.json in another folder is read", skipped("src/crossings.json") ? 1 : 0, 0],
    ["a lock file is skipped in any folder", skipped("web/package-lock.json") ? 1 : 0, 1],
    ["a planning folder is skipped at the top and read deeper down", (skipped("docs/x.ts") ? 1 : 0) + (skipped("src/docs/x.ts") ? 1 : 0), 1],
    ["names that start or end with .env are excluded where files are listed", LS_FILES_ARGS.filter((a) => /^:\(exclude,glob\)(\*\*\/)?(\.env\*|\*\.env)$/.test(a)).length, 4],
  ];
  let failed = 0;
  for (const [name, got, want] of cases) {
    const ok = got === want;
    if (!ok) failed += 1;
    console.log(`${ok ? "PASS" : "FAIL"}  ${name}${ok ? "" : ` (got ${got}, expected ${want})`}`);
  }
  console.log(`self-test: ${cases.length - failed} of ${cases.length} passed`);
  return failed === 0 ? 0 : 1;
}

function main(argv) {
  if (argv.includes("--self-test")) return selfTest();
  const at = argv.indexOf("--root");
  const root = at !== -1 && argv[at + 1] ? resolve(argv[at + 1]) : HOME;
  const discover = argv.includes("--discover");
  const path = resolve(root, "crossings.json");
  let doc = null;
  const problems = [];
  if (!existsSync(path)) problems.push("crossings.json is missing at the repository root");
  else {
    try {
      doc = JSON.parse(readFileSync(path, "utf8"));
      problems.push(...validate(doc));
    } catch (e) {
      problems.push(`crossings.json does not parse: ${e.message}`);
    }
  }
  const empty = { own: {}, serves: [], calls: [], links: [], otherHosts: [] };
  const d = declared(doc && typeof doc === "object" ? doc : empty);
  const { found, read, listed, unread } = scan(root);

  console.log(`crossings check${doc?.repository ? ` for ${doc.repository}` : ""}`);
  console.log(`  read ${read} of ${listed} tracked files`);
  console.log(`  not read by name: ${SKIPPED.folders.join(", ")}; ${DECLARATION} at the root; ${SKIPPED.files.join(", ")};`);
  console.log(`            this script (${SELF_PATH}); files ending ${SKIPPED.extensions.join(" ")}`);
  const shown = unread.slice(0, 10).join(", ");
  const more = unread.length > 10 ? `, and ${unread.length - 10} more` : "";
  console.log(`  not read for size, content or being a link: ${unread.length}${unread.length ? ` (${shown}${more})` : ""}`);
  console.log("  files whose name starts or ends with .env are left out where files are listed, so none of them is opened");

  if (discover) {
    const groups = new Map();
    for (const h of found) {
      const key = `${h.kind}|${groupKey(h)}`;
      const g = groups.get(key) ?? { hit: h, count: 0, where: [], verdict: judge(h, d) };
      g.count += 1;
      if (g.where.length < 3) g.where.push(`${h.file}:${h.line}`);
      groups.set(key, g);
    }
    const rows = [...groups.entries()].sort((a, b) => a[0].localeCompare(b[0]));
    for (const [key, g] of rows) {
      const state = g.verdict === null ? "declared or own" : "NOT DECLARED";
      console.log(`  ${state.padEnd(15)}  ${String(g.count).padStart(4)}  ${key.replace("|", "  ")}  ${g.where.join(" ")}`);
    }
    console.log(`  ${rows.length} distinct hits`);
    return 0;
  }

  const failures = [];
  const reported = new Set();
  for (const h of found) {
    const verdict = judge(h, d);
    const key = `${h.file}:${h.line}:${label(h)}`;
    if (!verdict || reported.has(key)) continue;
    reported.add(key);
    failures.push({ h, verdict });
  }
  for (const p of problems) console.log(`  FAIL  ${p}`);
  for (const { h, verdict } of failures) {
    console.log(`  FAIL  ${h.file}:${h.line}  ${label(h)}`);
    console.log(`        WHAT: ${verdict.what}.`);
    console.log(`        FIX:  ${verdict.fix}.`);
  }
  if (problems.length === 0 && failures.length === 0) {
    const n = doc.serves.length + doc.calls.length;
    const other = (doc.otherHosts ?? []).length;
    const links = (doc.links ?? []).length;
    console.log(`  declared: ${doc.serves.length} served, ${doc.calls.length} called (${n} crossings), ${links} linked hosts, ${other} other hosts`);
    console.log("  PASS: every sibling host, deployment name, Supabase project and setting name found is declared.");
    return 0;
  }
  console.log(`  ${problems.length} problem(s) in crossings.json, ${failures.length} undeclared hit(s).`);
  console.log(`  The fields are described at the top of ${SELF_PATH}.`);
  return 1;
}

if (process.argv[1] && resolve(process.argv[1]) === SELF) {
  process.exit(main(process.argv.slice(2)));
}

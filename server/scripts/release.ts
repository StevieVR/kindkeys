// Copies a folder of web pages for release, without the code's comments: node scripts/release.ts [from] [to].
// Used for the website (public -> dist) and ReThink for Computers' pages. vendor/ and licenses/ are copied as they
// are, keeping their copyright notices.
import { cpSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";

const KEEP = new Set(["vendor", "licenses"]);
const BEFORE_REGEX = new Set(["return", "typeof", "case", "do", "else", "in", "of", "new", "delete", "void", "throw", "yield", "await", "instanceof"]);

/** JavaScript without its comments. Strings, template literals and regular expressions are left alone. */
export function stripJs(src: string): string {
  let out = "";
  let i = 0;
  let last = ""; // the last thing that wasn't a space or a comment, to tell a regular expression from a division
  const braces: number[] = []; // for each open template literal ${, how deep its braces are
  let depth = 0;
  const word = /[A-Za-z0-9_$]/;
  while (i < src.length) {
    const c = src[i];
    const n = src[i + 1];
    if (c === "/" && n === "/") {
      while (i < src.length && src[i] !== "\n") i++;
      continue;
    }
    if (c === "/" && n === "*") {
      const end = src.indexOf("*/", i + 2);
      const body = src.slice(i, end < 0 ? src.length : end + 2);
      i = end < 0 ? src.length : end + 2;
      if (body.includes("\n") && !out.endsWith("\n")) out += "\n";
      else if (!/\s$/.test(out)) out += " ";
      continue;
    }
    if (c === '"' || c === "'") {
      let j = i + 1;
      while (j < src.length && src[j] !== c && src[j] !== "\n") j += src[j] === "\\" ? 2 : 1;
      out += src.slice(i, j + 1);
      i = j + 1;
      last = c;
      continue;
    }
    if (c === "`" || (c === "}" && braces.length && braces[braces.length - 1] === depth)) {
      if (c === "}") braces.pop();
      let j = i + 1;
      while (j < src.length && src[j] !== "`" && !(src[j] === "$" && src[j + 1] === "{")) j += src[j] === "\\" ? 2 : 1;
      if (src[j] === "$") {
        braces.push(depth);
        out += src.slice(i, j + 2);
        i = j + 2;
        last = "{";
      } else {
        out += src.slice(i, j + 1);
        i = j + 1;
        last = "`";
      }
      continue;
    }
    if (c === "/") {
      const prev = last;
      const regex = prev === "" || /[(,=:[!&|?{};+\-*%<>~^]/.test(prev) || prev === "}" || BEFORE_REGEX.has(prev);
      if (regex) {
        let j = i + 1;
        let cls = false;
        while (j < src.length && src[j] !== "\n") {
          if (src[j] === "\\") { j += 2; continue; }
          if (src[j] === "[") cls = true;
          else if (src[j] === "]") cls = false;
          else if (src[j] === "/" && !cls) break;
          j++;
        }
        j++;
        while (j < src.length && word.test(src[j])) j++;
        out += src.slice(i, j);
        i = j;
        last = "/re";
        continue;
      }
    }
    if (word.test(c)) {
      let j = i;
      while (j < src.length && word.test(src[j])) j++;
      last = src.slice(i, j);
      out += last;
      i = j;
      continue;
    }
    if (c === "{") depth++;
    if (c === "}") depth--;
    if (!/\s/.test(c)) last = c;
    out += c;
    i++;
  }
  return tidy(out);
}

/** CSS without its comments. */
export function stripCss(src: string): string {
  let out = "";
  let i = 0;
  while (i < src.length) {
    const c = src[i];
    if (c === "/" && src[i + 1] === "*") {
      const end = src.indexOf("*/", i + 2);
      i = end < 0 ? src.length : end + 2;
      continue;
    }
    if (c === '"' || c === "'") {
      let j = i + 1;
      while (j < src.length && src[j] !== c && src[j] !== "\n") j += src[j] === "\\" ? 2 : 1;
      out += src.slice(i, j + 1);
      i = j + 1;
      continue;
    }
    out += c;
    i++;
  }
  return tidy(out);
}

/** HTML without its comments, and its inline scripts and styles without theirs. */
export function stripHtml(src: string): string {
  return tidy(src
    .replace(/<!--(?!\[if)[\s\S]*?-->/g, "")
    .replace(/(<script(?![^>]*\bsrc=)[^>]*>)([\s\S]*?)(<\/script>)/gi, (_, a, body, b) => a + stripJs(body) + b)
    .replace(/(<style[^>]*>)([\s\S]*?)(<\/style>)/gi, (_, a, body, b) => a + stripCss(body) + b));
}

/** No trailing spaces, and no runs of blank lines left where comments were. */
function tidy(s: string): string {
  return s.replace(/[ \t]+$/gm, "").replace(/\n{3,}/g, "\n\n").replace(/^\n+/, "");
}

function copy(from: string, to: string) {
  mkdirSync(to, { recursive: true });
  for (const name of readdirSync(from)) {
    const a = join(from, name);
    const b = join(to, name);
    if (statSync(a).isDirectory()) {
      if (KEEP.has(name)) cpSync(a, b, { recursive: true });
      else copy(a, b);
    } else if (/\.(m?js)$/.test(name)) writeFileSync(b, stripJs(readFileSync(a, "utf8")));
    else if (name.endsWith(".css")) writeFileSync(b, stripCss(readFileSync(a, "utf8")));
    else if (name.endsWith(".html")) writeFileSync(b, stripHtml(readFileSync(a, "utf8")));
    else cpSync(a, b);
  }
}

if (import.meta.main ?? process.argv[1]?.endsWith("release.ts")) {
  const here = resolve(import.meta.dirname, "..");
  const from = resolve(process.argv[2] ?? join(here, "public"));
  const to = resolve(process.argv[3] ?? join(here, "dist"));
  if (from === to) throw new Error("The release folder must be a different one");
  rmSync(to, { recursive: true, force: true });
  copy(from, to);
  console.log(`Copied ${from} to ${to}, without comments.`);
}

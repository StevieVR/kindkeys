// ReThink for Computers' installers, served by the website itself. Cloudflare Pages takes files of up to 25 MiB, and
// the installers are bigger, so each is kept in pieces of 20 MiB; /download/<platform> (pages/functions/download)
// sends the pieces one after another as the one file.
//
//   node scripts/downloads.ts split <folder>   the installers in <folder> (a computer.yml build's files, downloaded):
//                                              cut into pieces in downloads/ (not in git), listed in pages/downloads.json
//   node scripts/downloads.ts stage [dist]     before a deploy: copies the listed pieces into dist/dl/, checking each
//                                              one, and stops the deploy if any is missing
import { createHash } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";

const here = resolve(import.meta.dirname, "..");
const PIECES = join(here, "downloads");
const LIST = join(here, "pages", "downloads.json");
const PIECE = 20 * 1024 * 1024;

/** Which installer is which, by the end of its name (as Tauri names them). */
const KINDS: [key: string, ending: RegExp][] = [
  ["windows-x64", /_x64-setup\.exe$/],
  ["windows-arm64", /_arm64-setup\.exe$/],
  ["mac-apple-silicon", /_aarch64\.dmg$/],
  ["mac-intel", /_x64\.dmg$/],
  ["linux-x64-deb", /_amd64\.deb$/],
  ["linux-x64-appimage", /_amd64\.AppImage$/],
  ["linux-arm64-deb", /_arm64\.deb$/],
  ["linux-arm64-appimage", /_aarch64\.AppImage$/],
];

type Item = { name: string; size: number; sha256: string; pieces: { path: string; size: number }[] };

function files(dir: string): string[] {
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n);
    return statSync(p).isDirectory() ? files(p) : [p];
  });
}

function split(folder: string) {
  const all = files(resolve(folder));
  const list: Record<string, Item> = {};
  for (const [key, ending] of KINDS) {
    const found = all.filter((p) => ending.test(basename(p)));
    if (found.length !== 1) throw new Error(`${key}: expected one installer ending ${ending}, found ${found.length}`);
    const data = readFileSync(found[0]);
    const sha256 = createHash("sha256").update(data).digest("hex");
    const dir = sha256.slice(0, 16);
    mkdirSync(join(PIECES, dir), { recursive: true });
    const pieces = [];
    for (let i = 0, at = 0; at < data.length; i++, at += PIECE) {
      const piece = data.subarray(at, at + PIECE);
      writeFileSync(join(PIECES, dir, `${i}.bin`), piece);
      pieces.push({ path: `${dir}/${i}.bin`, size: piece.length });
    }
    list[key] = { name: basename(found[0]), size: data.length, sha256, pieces };
    console.log(`${key}: ${basename(found[0])}, ${(data.length / 1048576).toFixed(1)} MiB in ${pieces.length} pieces`);
  }
  writeFileSync(LIST, JSON.stringify({ files: list }, null, 2) + "\n");
  console.log(`Listed in ${LIST}`);
}

function stage(dist: string) {
  const { files: list } = JSON.parse(readFileSync(LIST, "utf8")) as { files: Record<string, Item> };
  let n = 0;
  for (const [key, item] of Object.entries(list)) {
    for (const p of item.pieces) {
      const from = join(PIECES, p.path);
      if (!existsSync(from) || statSync(from).size !== p.size) {
        throw new Error(`${key}: piece ${p.path} is missing from ${PIECES}. Run "node scripts/downloads.ts split <folder>" with the installers first.`);
      }
      const to = join(dist, "dl", p.path);
      mkdirSync(join(to, ".."), { recursive: true });
      copyFileSync(from, to);
      n++;
    }
  }
  console.log(`Copied ${n} installer pieces to ${join(dist, "dl")}.`);
}

const [command, arg] = process.argv.slice(2);
if (command === "split" && arg) split(arg);
else if (command === "stage") stage(resolve(arg ?? join(here, "dist")));
else {
  console.error("node scripts/downloads.ts split <folder> | stage [dist]");
  process.exit(1);
}

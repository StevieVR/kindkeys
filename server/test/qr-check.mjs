// Draws QR codes with the website's encoder (public/qr.js) for a real QR reader to check (see
// .github/workflows/server.yml): node test/qr-check.mjs <folder> writes N.pbm and N.txt for each.
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { runInNewContext } from "node:vm";

const QR = runInNewContext(readFileSync(new URL("../public/qr.js", import.meta.url), "utf8") + "\nQR", { TextEncoder });
const out = process.argv[2];
mkdirSync(out, { recursive: true });

const texts = [
  "A",
  "rethink://link?server=http%3A%2F%2F192.168.1.20%3A8787&code=123456&secret=Zk3pQ9xV2mT7wR1s",
  "rethink://link?server=https%3A%2F%2Frethink.example-family.workers.dev&code=905113&secret=Q2xhdWRlIHdhcyBoZXJlIQ",
  "Kinder messages, and a family that's looking out for each other. ".repeat(4),
  "ReThink ✓ — ünïcödé bytes",
  "x".repeat(600),
];
texts.forEach((t, i) => {
  const { size, dark } = QR.encode(t);
  const scale = 6, q = 4, n = (size + 2 * q) * scale;
  const rows = [];
  for (let py = 0; py < n; py++) {
    const y = Math.floor(py / scale) - q;
    let line = "";
    for (let px = 0; px < n; px++) {
      const x = Math.floor(px / scale) - q;
      line += x >= 0 && y >= 0 && x < size && y < size && dark[y][x] ? "1" : "0";
    }
    rows.push(line);
  }
  writeFileSync(`${out}/${i}.pbm`, `P1\n${n} ${n}\n${rows.join("\n")}\n`);
  writeFileSync(`${out}/${i}.txt`, t);
  console.log(`${i}: version ${(size - 17) / 4}, ${t.length} characters`);
});

// Draws QR codes with the website's encoder (public/qr.js) for a real QR reader to check (see
// .github/workflows/server.yml): node test/qr-check.mjs <folder> writes N.pbm and N.txt for each, and
// vectors.json, the same codes for the Android app's test (android/app/src/test/resources/qr_vectors.json).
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
  "rethink://link?server=http%3A%2F%2F127.0.0.1%3A8787&code=659307&secret=7Hq2LmN9pRt4VwXy3ZbC5dFg",
  "14 characters!", // the most version 1 holds at level M
  "15 characters!!",
  "0123456789".repeat(100),
  "Q".repeat(2331), // the most a QR code holds at level M
];
const vectors = [];
texts.forEach((t, i) => {
  const { size, dark } = QR.encode(t);
  const scale = 6, q = 4, px = (size + 2 * q) * scale;
  const lines = [];
  for (let py = 0; py < px; py++) {
    const y = Math.floor(py / scale) - q;
    let line = "";
    for (let pxX = 0; pxX < px; pxX++) {
      const x = Math.floor(pxX / scale) - q;
      line += x >= 0 && y >= 0 && x < size && y < size && dark[y][x] ? "1" : "0";
    }
    lines.push(line);
  }
  writeFileSync(`${out}/${i}.pbm`, `P1\n${px} ${px}\n${lines.join("\n")}\n`);
  writeFileSync(`${out}/${i}.txt`, t);
  vectors.push({ text: t, size, rows: dark.map((r) => r.map((d) => (d ? "1" : "0")).join("")) });
  console.log(`${i}: version ${(size - 17) / 4}, ${t.length} characters`);
});
writeFileSync(`${out}/vectors.json`, JSON.stringify(vectors, null, 1) + "\n");
